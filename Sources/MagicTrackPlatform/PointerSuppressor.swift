import ApplicationServices
import CoreGraphics
import Foundation
import MagicTrackCore
import os

// MARK: - Policy (pure, unit-testable)

/// Pure decision logic and event mask for pointer suppression.
///
/// Security invariant: the event mask includes ONLY mouse, scroll, and trackpad gesture
/// events. Keyboard events are strictly excluded from the mask and never swallowed.
public enum PointerSuppressionPolicy {
    /// Raw value for macOS trackpad gesture events (`NSEvent.EventType.gesture`).
    public static let gestureEventRawValue: UInt32 = 29
    /// Raw value for macOS magnify / gesture-family events (`NSEvent.EventType.magnify`).
    public static let magnifyGestureEventRawValue: UInt32 = 30

    /// Standard mouse and scroll event raw values (excluding gesture family).
    public static let basePointerEventTypeRawValues: Set<UInt32> = [
        CGEventType.leftMouseDown.rawValue,
        CGEventType.leftMouseUp.rawValue,
        CGEventType.rightMouseDown.rawValue,
        CGEventType.rightMouseUp.rawValue,
        CGEventType.mouseMoved.rawValue,
        CGEventType.leftMouseDragged.rawValue,
        CGEventType.rightMouseDragged.rawValue,
        CGEventType.scrollWheel.rawValue,
        CGEventType.otherMouseDown.rawValue,
        CGEventType.otherMouseUp.rawValue,
        CGEventType.otherMouseDragged.rawValue,
    ]

    /// Complete set of event raw values intercepted by `PointerSuppressor`.
    public static let allowedEventTypeRawValues: Set<UInt32> = basePointerEventTypeRawValues.union([
        gestureEventRawValue,
        magnifyGestureEventRawValue,
    ])

    /// Event mask for `CGEvent.tapCreate`, containing pointer, scroll, and gesture bits only.
    public static let eventMask: CGEventMask = makeMask(for: allowedEventTypeRawValues)

    /// Fallback event mask containing pointer and scroll bits only (if gesture bits are unsupported).
    public static let basePointerEventMask: CGEventMask = makeMask(for: basePointerEventTypeRawValues)

    private static func makeMask(for rawValues: Set<UInt32>) -> CGEventMask {
        rawValues.reduce(0) { mask, rawValue in
            guard rawValue < 64 else { return mask }
            return mask | (CGEventMask(1) << CGEventMask(rawValue))
        }
    }

    /// Returns `true` if and only if an incoming event should be swallowed.
    ///
    /// Fail-open guarantees:
    /// - Returns `false` if disabled, not actively suppressing, or tap is inactive.
    /// - Returns `false` for tap-disabled control notifications.
    /// - Returns `false` for any event type outside `allowedEventTypeRawValues`.
    public static func shouldSwallow(
        eventTypeRawValue: UInt32,
        isEnabled: Bool,
        isSuppressing: Bool,
        isTapActive: Bool = true
    ) -> Bool {
        guard isEnabled, isSuppressing, isTapActive else {
            return false
        }
        if isTapDisabledNotification(eventTypeRawValue) {
            return false
        }
        return allowedEventTypeRawValues.contains(eventTypeRawValue)
    }

    /// Returns `true` when the system disabled the tap due to timeout or user input
    /// and suppression is still enabled so the tap should be re-enabled while passing
    /// the current event through unmodified.
    public static func shouldReenableTap(eventTypeRawValue: UInt32, isEnabled: Bool) -> Bool {
        isEnabled && isTapDisabledNotification(eventTypeRawValue)
    }

    public static func isTapDisabledNotification(_ eventTypeRawValue: UInt32) -> Bool {
        eventTypeRawValue == CGEventType.tapDisabledByTimeout.rawValue
            || eventTypeRawValue == CGEventType.tapDisabledByUserInput.rawValue
    }
}

// MARK: - Tap callback action & injectable backend

/// Action taken by the event tap callback for a single incoming event.
public enum PointerTapDecision: Equatable, Sendable {
    case passThrough
    case swallow
    case reenableAndPassThrough
}

/// Handle representing an active installed tap, abstracted for deterministic testing.
public protocol PointerTapHandle: AnyObject, Sendable {
    func reenable()
    func invalidate()
}

/// Factory creating an OS event tap (or fake tap in unit tests).
public protocol PointerTapBackend: Sendable {
    func createTap(
        mask: CGEventMask,
        fallbackMask: CGEventMask,
        handler: @escaping @Sendable (UInt32) -> PointerTapDecision
    ) -> (any PointerTapHandle)?
}

// MARK: - Live CoreGraphics tap backend

private struct UncheckedSendableBox<Value>: @unchecked Sendable {
    let value: Value
}

private final class LiveTapBox: @unchecked Sendable {
    let handler: @Sendable (UInt32) -> PointerTapDecision
    let lock = OSAllocatedUnfairLock<UncheckedSendableBox<CFMachPort>?>(initialState: nil)

    init(handler: @escaping @Sendable (UInt32) -> PointerTapDecision) {
        self.handler = handler
    }

    func setPort(_ port: CFMachPort?) {
        let boxed = port.map(UncheckedSendableBox.init)
        lock.withLock { $0 = boxed }
    }

    func reenablePort() {
        let boxed = lock.withLock { $0 }
        if let port = boxed?.value {
            CGEvent.tapEnable(tap: port, enable: true)
        }
    }
}

private final class LivePointerTapHandle: PointerTapHandle, @unchecked Sendable {
    private struct HandleState: @unchecked Sendable {
        var port: CFMachPort?
        var source: CFRunLoopSource?
        var runLoop: CFRunLoop?
        var invalidated: Bool = false
    }

    private struct HandleSnapshot: @unchecked Sendable {
        let port: CFMachPort?
        let source: CFRunLoopSource?
        let runLoop: CFRunLoop?
    }

    private let state: OSAllocatedUnfairLock<HandleState>
    private let stoppedSemaphore: DispatchSemaphore

    init(
        port: CFMachPort,
        source: CFRunLoopSource,
        runLoop: CFRunLoop,
        stoppedSemaphore: DispatchSemaphore
    ) {
        self.state = OSAllocatedUnfairLock(
            initialState: HandleState(port: port, source: source, runLoop: runLoop, invalidated: false)
        )
        self.stoppedSemaphore = stoppedSemaphore
    }

    func reenable() {
        let boxed = state.withLock { s -> UncheckedSendableBox<CFMachPort>? in
            guard !s.invalidated, let port = s.port else { return nil }
            return UncheckedSendableBox(value: port)
        }
        if let port = boxed?.value {
            CGEvent.tapEnable(tap: port, enable: true)
        }
    }

    func invalidate() {
        let snapshot = state.withLock { s -> HandleSnapshot in
            guard !s.invalidated else { return HandleSnapshot(port: nil, source: nil, runLoop: nil) }
            s.invalidated = true
            let result = HandleSnapshot(port: s.port, source: s.source, runLoop: s.runLoop)
            s.port = nil
            s.source = nil
            s.runLoop = nil
            return result
        }

        if let port = snapshot.port {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
        if let source = snapshot.source {
            CFRunLoopSourceInvalidate(source)
        }
        if let runLoop = snapshot.runLoop {
            CFRunLoopStop(runLoop)
            CFRunLoopWakeUp(runLoop)
            _ = stoppedSemaphore.wait(timeout: .now() + .seconds(2))
        }
    }

    deinit {
        invalidate()
    }
}

/// Live `CGEvent.tapCreate` backend running on a dedicated high-priority run-loop thread.
public final class LivePointerTapBackend: PointerTapBackend, Sendable {
    private let logger = Logger(subsystem: "io.magictrack.MagicTrack", category: "PointerSuppressor")

    public init() {}

    public func createTap(
        mask: CGEventMask,
        fallbackMask: CGEventMask,
        handler: @escaping @Sendable (UInt32) -> PointerTapDecision
    ) -> (any PointerTapHandle)? {
        let box = LiveTapBox(handler: handler)
        let retainedBox = Unmanaged.passRetained(box)

        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else {
                return Unmanaged.passUnretained(event)
            }
            let context = Unmanaged<LiveTapBox>.fromOpaque(userInfo).takeUnretainedValue()
            let decision = context.handler(type.rawValue)
            switch decision {
            case .swallow:
                return nil
            case .passThrough:
                return Unmanaged.passUnretained(event)
            case .reenableAndPassThrough:
                context.reenablePort()
                return Unmanaged.passUnretained(event)
            }
        }

        let createdPort = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: retainedBox.toOpaque()
        ) ?? CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: fallbackMask,
            callback: callback,
            userInfo: retainedBox.toOpaque()
        )

        guard let port = createdPort else {
            retainedBox.release()
            logger.warning("Event tap creation failed; failing open with pass-through")
            return nil
        }

        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
            CFMachPortInvalidate(port)
            retainedBox.release()
            logger.warning("Event tap run-loop source creation failed; failing open")
            return nil
        }

        box.setPort(port)

        let startedSemaphore = DispatchSemaphore(value: 0)
        let stoppedSemaphore = DispatchSemaphore(value: 0)
        let runLoopHolder = OSAllocatedUnfairLock<UncheckedSendableBox<CFRunLoop>?>(initialState: nil)

        // Wrap non-Sendable CF types for handoff to the dedicated tap thread.
        let threadBridge = TapThreadBridge(port: port, source: source, retainedBox: retainedBox)

        let thread = Thread {
            let rl = CFRunLoopGetCurrent()
            CFRunLoopAddSource(rl, threadBridge.source, .commonModes)
            CGEvent.tapEnable(tap: threadBridge.port, enable: true)
            let boxedRL = rl.map(UncheckedSendableBox.init)
            runLoopHolder.withLock { $0 = boxedRL }
            startedSemaphore.signal()

            CFRunLoopRun()

            CGEvent.tapEnable(tap: threadBridge.port, enable: false)
            CFRunLoopRemoveSource(rl, threadBridge.source, .commonModes)
            CFRunLoopSourceInvalidate(threadBridge.source)
            CFMachPortInvalidate(threadBridge.port)
            box.setPort(nil)
            threadBridge.retainedBox.release()
            stoppedSemaphore.signal()
        }
        thread.name = "io.magictrack.MagicTrack.PointerSuppressorTap"
        thread.qualityOfService = .userInteractive
        thread.start()

        let waitResult = startedSemaphore.wait(timeout: .now() + .seconds(2))
        guard waitResult == .success, let runLoop = runLoopHolder.withLock({ $0 })?.value else {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
            logger.warning("Event tap thread failed to start in time; failing open")
            return nil
        }

        return LivePointerTapHandle(
            port: port,
            source: source,
            runLoop: runLoop,
            stoppedSemaphore: stoppedSemaphore
        )
    }
}

private final class TapThreadBridge: @unchecked Sendable {
    let port: CFMachPort
    let source: CFRunLoopSource
    let retainedBox: Unmanaged<LiveTapBox>

    init(port: CFMachPort, source: CFRunLoopSource, retainedBox: Unmanaged<LiveTapBox>) {
        self.port = port
        self.source = source
        self.retainedBox = retainedBox
    }
}

// MARK: - PointerSuppressor

/// Fail-open pointer event suppressor conforming to `PointerSuppressing`.
///
/// Swallows mouse/scroll/gesture events ONLY when:
/// 1. `isEnabled == true` (Settings toggle enabled and tap installed)
/// 2. `isSuppressing == true` (active modifier + active zone interaction)
/// 3. The tap is active and the event type is in `PointerSuppressionPolicy.allowedEventTypeRawValues`.
///
/// Never installs a keyboard tap, never logs coordinates or touch data, and fails open on
/// any missing permission, tap creation error, timeout, or teardown.
public final class PointerSuppressor: PointerSuppressing, Sendable {
    private struct State: Sendable {
        var desiredEnabled: Bool = false
        var isSuppressing: Bool = false
        var tapHandle: (any PointerTapHandle)?
        var lastTapCreationFailed: Bool = false

        var isTapActive: Bool { tapHandle != nil }
        var isEnabled: Bool { desiredEnabled && tapHandle != nil }
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let accessibilityTrustedProvider: @Sendable () -> Bool
    private let tapBackend: any PointerTapBackend
    private let logger = Logger(subsystem: "io.magictrack.MagicTrack", category: "PointerSuppressor")

    public init(
        accessibilityTrustedProvider: @escaping @Sendable () -> Bool = { AXIsProcessTrusted() },
        tapBackend: any PointerTapBackend = LivePointerTapBackend()
    ) {
        self.accessibilityTrustedProvider = accessibilityTrustedProvider
        self.tapBackend = tapBackend
    }

    deinit {
        teardownTap()
    }

    public var isSupported: Bool {
        guard accessibilityTrustedProvider() else {
            return false
        }
        return state.withLock { s in
            s.isTapActive || !s.lastTapCreationFailed
        }
    }

    public var isEnabled: Bool {
        state.withLock { $0.isEnabled }
    }

    public var isSuppressing: Bool {
        state.withLock { $0.isSuppressing }
    }

    public func setEnabled(_ enabled: Bool) {
        if !enabled {
            teardownTap()
            return
        }

        // Check if already installed.
        let alreadyActive = state.withLock { s -> Bool in
            s.desiredEnabled = true
            return s.isTapActive
        }
        if alreadyActive {
            return
        }

        guard accessibilityTrustedProvider() else {
            state.withLock { s in
                s.desiredEnabled = false
                s.lastTapCreationFailed = true
            }
            logger.info("Pointer suppression unavailable: Accessibility trust not granted (failing open)")
            return
        }

        let createdHandle = tapBackend.createTap(
            mask: PointerSuppressionPolicy.eventMask,
            fallbackMask: PointerSuppressionPolicy.basePointerEventMask
        ) { [weak self] rawEventType in
            guard let self else {
                return .passThrough
            }
            return self.handleIncomingEvent(rawType: rawEventType)
        }

        guard let handle = createdHandle else {
            state.withLock { s in
                s.desiredEnabled = false
                s.lastTapCreationFailed = true
            }
            logger.warning("Pointer suppression tap could not be installed (failing open)")
            return
        }

        // Store handle if still desired; otherwise immediately invalidate it.
        let shouldInvalidateNewHandle = state.withLock { s -> Bool in
            guard s.desiredEnabled else {
                return true
            }
            if s.tapHandle != nil {
                return true
            }
            s.tapHandle = handle
            s.lastTapCreationFailed = false
            return false
        }

        if shouldInvalidateNewHandle {
            handle.invalidate()
        } else {
            logger.info("Pointer suppression tap installed")
        }
    }

    public func setSuppressing(_ suppressing: Bool) {
        state.withLock { s in
            s.isSuppressing = suppressing
        }
    }

    /// Evaluates a single raw event type against the current locked state.
    /// Exposed for unit testing callback decisions without requiring live OS events.
    public func handleIncomingEvent(rawType: UInt32) -> PointerTapDecision {
        let snapshot = state.withLock { s in
            (isEnabled: s.isEnabled, isSuppressing: s.isSuppressing, isTapActive: s.isTapActive)
        }

        if PointerSuppressionPolicy.shouldReenableTap(
            eventTypeRawValue: rawType,
            isEnabled: snapshot.isEnabled
        ) {
            return .reenableAndPassThrough
        }

        let swallow = PointerSuppressionPolicy.shouldSwallow(
            eventTypeRawValue: rawType,
            isEnabled: snapshot.isEnabled,
            isSuppressing: snapshot.isSuppressing,
            isTapActive: snapshot.isTapActive
        )
        return swallow ? .swallow : .passThrough
    }

    private func teardownTap() {
        let handleToInvalidate = state.withLock { s -> (any PointerTapHandle)? in
            s.desiredEnabled = false
            s.isSuppressing = false
            let existing = s.tapHandle
            s.tapHandle = nil
            return existing
        }

        if let handleToInvalidate {
            handleToInvalidate.invalidate()
            logger.info("Pointer suppression tap disabled and removed")
        }
    }
}
