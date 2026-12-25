import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import MagicTrackCore
import os

/// Screen geometry in AX/Quartz top-left global coordinates.
public struct WindowScreenGeometry: Equatable, Sendable {
    public let fullFrame: CGRect
    public let visibleFrame: CGRect

    public init(fullFrame: CGRect, visibleFrame: CGRect) {
        self.fullFrame = fullFrame
        self.visibleFrame = visibleFrame
    }
}

/// Pure window placement math in AX/Quartz top-left global coordinates.
public enum WindowFrameCalculator: Sendable {
    /// Converts a Cocoa screen rectangle (origin bottom-left of primary screen, y up)
    /// into AX/Quartz global coordinates (origin top-left of primary screen, y down).
    public static func cocoaToAX(_ rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(
            x: rect.origin.x,
            y: primaryScreenHeight - (rect.origin.y + rect.size.height),
            width: rect.size.width,
            height: rect.size.height
        )
    }

    /// Converts an AX/Quartz global rectangle (origin top-left of primary screen, y down)
    /// back into Cocoa screen coordinates (origin bottom-left of primary screen, y up).
    public static func axToCocoa(_ rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(
            x: rect.origin.x,
            y: primaryScreenHeight - (rect.origin.y + rect.size.height),
            width: rect.size.width,
            height: rect.size.height
        )
    }

    /// Computes the target AX frame for `action`, or `nil` if no valid target exists
    /// (for example `moveToNextScreen` when only one display is attached).
    public static func targetFrame(
        for action: WindowAction,
        currentFrame: CGRect,
        screens: [WindowScreenGeometry]
    ) -> CGRect? {
        guard !screens.isEmpty else { return nil }
        guard let currentIndex = screenIndex(for: currentFrame, in: screens) else { return nil }
        let currentVisible = screens[currentIndex].visibleFrame

        switch action {
        case .snapLeft:
            let leftWidth = floor(currentVisible.width / 2.0)
            return CGRect(
                x: currentVisible.minX,
                y: currentVisible.minY,
                width: max(1, leftWidth),
                height: max(1, currentVisible.height)
            )

        case .snapRight:
            let leftWidth = floor(currentVisible.width / 2.0)
            let rightWidth = currentVisible.width - leftWidth
            return CGRect(
                x: currentVisible.minX + leftWidth,
                y: currentVisible.minY,
                width: max(1, rightWidth),
                height: max(1, currentVisible.height)
            )

        case .maximize:
            return currentVisible

        case .center:
            let width = min(currentFrame.width, currentVisible.width)
            let height = min(currentFrame.height, currentVisible.height)
            let x = currentVisible.minX + floor((currentVisible.width - width) / 2.0)
            let y = currentVisible.minY + floor((currentVisible.height - height) / 2.0)
            return CGRect(x: x, y: y, width: max(1, width), height: max(1, height))

        case .moveToNextScreen:
            guard screens.count > 1 else { return nil }
            let nextIndex = (currentIndex + 1) % screens.count
            let nextVisible = screens[nextIndex].visibleFrame

            let targetWidth = min(currentFrame.width, nextVisible.width)
            let targetHeight = min(currentFrame.height, nextVisible.height)

            // Preserve relative offset within visible frame, clamped inside the destination screen.
            let relX: CGFloat = currentVisible.width > 0
                ? (currentFrame.minX - currentVisible.minX) / currentVisible.width
                : 0
            let relY: CGFloat = currentVisible.height > 0
                ? (currentFrame.minY - currentVisible.minY) / currentVisible.height
                : 0

            let rawX = nextVisible.minX + floor(relX * nextVisible.width)
            let rawY = nextVisible.minY + floor(relY * nextVisible.height)
            let maxX = nextVisible.maxX - targetWidth
            let maxY = nextVisible.maxY - targetHeight

            let clampedX = min(max(rawX, nextVisible.minX), max(nextVisible.minX, maxX))
            let clampedY = min(max(rawY, nextVisible.minY), max(nextVisible.minY, maxY))
            return CGRect(
                x: clampedX,
                y: clampedY,
                width: max(1, targetWidth),
                height: max(1, targetHeight)
            )
        }
    }

    /// Finds the screen containing the window center, or with the largest overlap area.
    public static func screenIndex(for windowFrame: CGRect, in screens: [WindowScreenGeometry]) -> Int? {
        guard !screens.isEmpty else { return nil }
        let center = CGPoint(x: windowFrame.midX, y: windowFrame.midY)
        if let containing = screens.firstIndex(where: { $0.fullFrame.contains(center) }) {
            return containing
        }
        var bestIndex = 0
        var bestArea: CGFloat = -1
        for (index, screen) in screens.enumerated() {
            let intersection = windowFrame.intersection(screen.fullFrame)
            let area = intersection.isNull ? 0 : intersection.width * intersection.height
            if area > bestArea {
                bestArea = area
                bestIndex = index
            }
        }
        return bestIndex
    }
}

/// Abstraction over AXUIElement focused-window access for deterministic unit testing.
public protocol FocusedWindowBackend: Sendable {
    var isAccessibilityTrusted: Bool { get }
    func currentScreens() -> [WindowScreenGeometry]
    func focusedWindowFrame() -> CGRect?
    func setFocusedWindowFrame(_ frame: CGRect) -> Bool
}

/// Manages the frontmost application's focused window using Accessibility (`AXUIElement`).
public final class WindowManager: WindowManaging, @unchecked Sendable {
    private static let logger = Logger(subsystem: "io.magictrack.MagicTrack", category: "WindowManager")

    private let backend: FocusedWindowBackend

    public convenience init() {
        self.init(backend: LiveAXWindowBackend())
    }

    public init(backend: FocusedWindowBackend) {
        self.backend = backend
    }

    public var isSupported: Bool {
        backend.isAccessibilityTrusted
    }

    @discardableResult
    public func perform(_ action: WindowAction) -> Bool {
        guard backend.isAccessibilityTrusted else {
            Self.logger.info("Window action skipped: Accessibility permission not granted")
            return false
        }
        let screens = backend.currentScreens()
        guard !screens.isEmpty else { return false }
        guard let currentFrame = backend.focusedWindowFrame() else {
            Self.logger.debug("No resizable focused window found")
            return false
        }
        guard let target = WindowFrameCalculator.targetFrame(
            for: action,
            currentFrame: currentFrame,
            screens: screens
        ) else {
            return false
        }
        return backend.setFocusedWindowFrame(target)
    }
}

private final class LiveAXWindowBackend: FocusedWindowBackend, @unchecked Sendable {
    var isAccessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    /// Executes an AppKit UI query on the main thread without deadlocking if already on main.
    private static func onMainSync<T: Sendable>(_ work: @MainActor @Sendable () -> T) -> T {
        if Thread.isMainThread {
            return MainActor.assumeIsolated(work)
        }
        return DispatchQueue.main.sync {
            MainActor.assumeIsolated(work)
        }
    }

    func currentScreens() -> [WindowScreenGeometry] {
        Self.onMainSync {
            let screens = NSScreen.screens
            guard let primary = screens.first else { return [] }
            let primaryHeight = primary.frame.height
            return screens.map { screen in
                WindowScreenGeometry(
                    fullFrame: WindowFrameCalculator.cocoaToAX(screen.frame, primaryScreenHeight: primaryHeight),
                    visibleFrame: WindowFrameCalculator.cocoaToAX(screen.visibleFrame, primaryScreenHeight: primaryHeight)
                )
            }
        }
    }

    func focusedWindowFrame() -> CGRect? {
        guard let pid = frontmostAppPID() else { return nil }

        // If MagicTrack itself is frontmost, read NSWindow directly on the main thread instead of
        // invoking AXUIElement in-process from a background thread (which traps in AppKit).
        if pid == ProcessInfo.processInfo.processIdentifier {
            return Self.onMainSync {
                guard let primaryHeight = NSScreen.screens.first?.frame.height,
                      let window = NSApp?.keyWindow ?? NSApp?.mainWindow
                else {
                    return nil
                }
                return WindowFrameCalculator.cocoaToAX(window.frame, primaryScreenHeight: primaryHeight)
            }
        }

        guard let window = focusedWindowElement(for: pid) else { return nil }
        guard let position = copyPointAttribute(kAXPositionAttribute as CFString, from: window),
              let size = copySizeAttribute(kAXSizeAttribute as CFString, from: window)
        else {
            return nil
        }
        return CGRect(origin: position, size: size)
    }

    func setFocusedWindowFrame(_ frame: CGRect) -> Bool {
        guard let pid = frontmostAppPID() else { return false }

        // If MagicTrack itself is frontmost, resize its NSWindow asynchronously on the main thread.
        // Calling AXUIElementSetAttributeValue on our own PID from a worker queue triggers
        // AppKit's "Must only be used from the main thread" SIGTRAP in NSWMWindowCoordinator.
        if pid == ProcessInfo.processInfo.processIdentifier {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let primaryHeight = NSScreen.screens.first?.frame.height,
                          let window = NSApp?.keyWindow ?? NSApp?.mainWindow
                    else {
                        return
                    }
                    let cocoaFrame = WindowFrameCalculator.axToCocoa(frame, primaryScreenHeight: primaryHeight)
                    window.setFrame(cocoaFrame, display: true, animate: false)
                }
            }
            return true
        }

        guard let window = focusedWindowElement(for: pid) else { return false }

        var positionSettable = DarwinBoolean(false)
        var sizeSettable = DarwinBoolean(false)
        let posCheck = AXUIElementIsAttributeSettable(window, kAXPositionAttribute as CFString, &positionSettable)
        let sizeCheck = AXUIElementIsAttributeSettable(window, kAXSizeAttribute as CFString, &sizeSettable)

        guard posCheck == .success, positionSettable.boolValue else {
            return false
        }

        // Apply size -> position -> size so cross-display moves are not clipped by the source display bounds.
        if sizeCheck == .success, sizeSettable.boolValue {
            _ = setSize(frame.size, on: window)
        }
        let moved = setPosition(frame.origin, on: window)
        if sizeCheck == .success, sizeSettable.boolValue {
            let resized = setSize(frame.size, on: window)
            return moved && resized
        }
        return moved
    }

    private func frontmostAppPID() -> pid_t? {
        Self.onMainSync {
            NSWorkspace.shared.frontmostApplication?.processIdentifier
        }
    }

    private func focusedWindowElement(for pid: pid_t) -> AXUIElement? {
        let appElement = AXUIElementCreateApplication(pid)
        var windowRef: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &windowRef)
        guard status == .success, let windowRef, CFGetTypeID(windowRef) == AXUIElementGetTypeID() else {
            return nil
        }
        return (windowRef as! AXUIElement)
    }

    private func copyPointAttribute(_ attribute: CFString, from element: AXUIElement) -> CGPoint? {
        var valueRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &valueRef) == .success,
              let valueRef,
              CFGetTypeID(valueRef) == AXValueGetTypeID()
        else {
            return nil
        }
        let axValue = valueRef as! AXValue
        var point = CGPoint.zero
        guard AXValueGetValue(axValue, .cgPoint, &point) else { return nil }
        return point
    }

    private func copySizeAttribute(_ attribute: CFString, from element: AXUIElement) -> CGSize? {
        var valueRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &valueRef) == .success,
              let valueRef,
              CFGetTypeID(valueRef) == AXValueGetTypeID()
        else {
            return nil
        }
        let axValue = valueRef as! AXValue
        var size = CGSize.zero
        guard AXValueGetValue(axValue, .cgSize, &size) else { return nil }
        return size
    }

    private func setPosition(_ point: CGPoint, on element: AXUIElement) -> Bool {
        var mutable = point
        guard let axValue = AXValueCreate(.cgPoint, &mutable) else { return false }
        return AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, axValue) == .success
    }

    private func setSize(_ size: CGSize, on element: AXUIElement) -> Bool {
        var mutable = size
        guard let axValue = AXValueCreate(.cgSize, &mutable) else { return false }
        return AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, axValue) == .success
    }
}
