import AppKit
import CoreGraphics
import Foundation
import MagicTrackCore
import os

/// Abstraction over macOS system-action primitives for deterministic unit testing.
public protocol SystemActionsBackend: Sendable {
    func lockScreenImmediate() -> Bool
    func sendDockNotification(_ notification: String) -> Bool
    func openApplication(at url: URL) -> Bool
    func postKeyCombo(keyCode: CGKeyCode, flags: CGEventFlags) -> Bool
    func postDelayedKey(keyCode: CGKeyCode, flags: CGEventFlags, delaySeconds: TimeInterval)
}

/// Performs built-in macOS system actions without external tools or scripting bridges.
public final class SystemActions: SystemActionPerforming, @unchecked Sendable {
    private static let logger = Logger(subsystem: "io.magictrack.MagicTrack", category: "SystemActions")

    // Carbon virtual key codes (hardware-independent ANSI layout constants).
    public static let keyCodeQ: CGKeyCode = 12
    public static let keyCode3: CGKeyCode = 20
    public static let keyCode4: CGKeyCode = 21
    public static let keyCodeSpace: CGKeyCode = 49
    public static let keyCodeF3: CGKeyCode = 99
    public static let keyCodeDownArrow: CGKeyCode = 125

    public static let missionControlAppURL = URL(fileURLWithPath: "/System/Applications/Mission Control.app")
    public static let dockMissionControlNotification = "com.apple.expose.awake"
    public static let dockAppExposeNotification = "com.apple.expose.front.awake"
    public static let dockShowDesktopNotification = "com.apple.showdesktop.awake"

    private let backend: SystemActionsBackend

    public convenience init() {
        self.init(backend: LiveSystemActionsBackend())
    }

    public init(backend: SystemActionsBackend) {
        self.backend = backend
    }

    public var isSupported: Bool {
        true
    }

    @discardableResult
    public func perform(_ action: SystemAction) -> Bool {
        switch action {
        case .lockScreen:
            if backend.lockScreenImmediate() {
                return true
            }
            return backend.postKeyCombo(keyCode: Self.keyCodeQ, flags: [.maskControl, .maskCommand])

        case .screenshotArea:
            return backend.postKeyCombo(keyCode: Self.keyCode4, flags: [.maskCommand, .maskShift])

        case .screenshotFull:
            return backend.postKeyCombo(keyCode: Self.keyCode3, flags: [.maskCommand, .maskShift])

        case .screenshotWindow:
            guard backend.postKeyCombo(keyCode: Self.keyCode4, flags: [.maskCommand, .maskShift]) else {
                return false
            }
            backend.postDelayedKey(keyCode: Self.keyCodeSpace, flags: [], delaySeconds: 0.12)
            return true

        case .missionControl:
            if backend.openApplication(at: Self.missionControlAppURL) {
                return true
            }
            return backend.sendDockNotification(Self.dockMissionControlNotification)

        case .appExpose:
            if backend.sendDockNotification(Self.dockAppExposeNotification) {
                return true
            }
            return backend.postKeyCombo(keyCode: Self.keyCodeDownArrow, flags: [.maskControl])

        case .showDesktop:
            if backend.sendDockNotification(Self.dockShowDesktopNotification) {
                return true
            }
            return backend.postKeyCombo(keyCode: Self.keyCodeF3, flags: [.maskCommand])

        case .spotlight:
            return backend.postKeyCombo(keyCode: Self.keyCodeSpace, flags: [.maskCommand])
        }
    }
}

private final class LiveSystemActionsBackend: SystemActionsBackend, @unchecked Sendable {
    private typealias LockScreenFn = @convention(c) () -> Void
    private typealias CoreDockSendNotificationFn = @convention(c) (CFString, UnsafeMutableRawPointer?) -> Void

    private static let logger = Logger(subsystem: "io.magictrack.MagicTrack", category: "LiveSystemActionsBackend")

    private let loginHandle: UnsafeMutableRawPointer?
    private let lockScreenFn: LockScreenFn?
    private let appServicesHandle: UnsafeMutableRawPointer?
    private let dockNotificationFn: CoreDockSendNotificationFn?

    init() {
        let loginDl = dlopen("/System/Library/PrivateFrameworks/login.framework/login", RTLD_LAZY)
        self.loginHandle = loginDl
        if let loginDl, let sym = dlsym(loginDl, "SACLockScreenImmediate") {
            self.lockScreenFn = unsafeBitCast(sym, to: LockScreenFn.self)
        } else {
            self.lockScreenFn = nil
        }

        let appServicesDl = dlopen(
            "/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices",
            RTLD_LAZY
        )
        self.appServicesHandle = appServicesDl
        if let appServicesDl, let sym = dlsym(appServicesDl, "CoreDockSendNotification") {
            self.dockNotificationFn = unsafeBitCast(sym, to: CoreDockSendNotificationFn.self)
        } else {
            self.dockNotificationFn = nil
        }
    }

    deinit {
        if let loginHandle {
            dlclose(loginHandle)
        }
        if let appServicesHandle {
            dlclose(appServicesHandle)
        }
    }

    func lockScreenImmediate() -> Bool {
        guard let lockScreenFn else { return false }
        lockScreenFn()
        return true
    }

    func sendDockNotification(_ notification: String) -> Bool {
        guard let dockNotificationFn else { return false }
        dockNotificationFn(notification as CFString, nil)
        return true
    }

    func openApplication(at url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return false
        }
        DispatchQueue.main.async {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
                if let error {
                    Self.logger.debug("Failed to open system app: \(error.localizedDescription, privacy: .private)")
                }
            }
        }
        return true
    }

    func postKeyCombo(keyCode: CGKeyCode, flags: CGEventFlags) -> Bool {
        guard let source = CGEventSource(stateID: .hidSystemState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        else {
            return false
        }
        keyDown.flags = flags
        keyUp.flags = flags
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
        return true
    }

    func postDelayedKey(keyCode: CGKeyCode, flags: CGEventFlags, delaySeconds: TimeInterval) {
        DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + delaySeconds) { [weak self] in
            _ = self?.postKeyCombo(keyCode: keyCode, flags: flags)
        }
    }
}
