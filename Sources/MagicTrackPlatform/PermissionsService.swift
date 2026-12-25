import ApplicationServices
import CoreGraphics
import Foundation
import MagicTrackCore

/// Checks and requests macOS Accessibility and Post-Event permissions.
public final class PermissionsService: PermissionsChecking, @unchecked Sendable {
    private let checkAccessibility: @Sendable () -> Bool
    private let promptAccessibility: @Sendable () -> Void
    private let checkPostEvent: @Sendable () -> Bool
    private let promptPostEvent: @Sendable () -> Bool

    public convenience init() {
        self.init(
            checkAccessibility: { AXIsProcessTrusted() },
            promptAccessibility: {
                let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
                _ = AXIsProcessTrustedWithOptions(options)
            },
            checkPostEvent: { CGPreflightPostEventAccess() },
            promptPostEvent: { CGRequestPostEventAccess() }
        )
    }

    public init(
        checkAccessibility: @escaping @Sendable () -> Bool,
        promptAccessibility: @escaping @Sendable () -> Void,
        checkPostEvent: @escaping @Sendable () -> Bool,
        promptPostEvent: @escaping @Sendable () -> Bool
    ) {
        self.checkAccessibility = checkAccessibility
        self.promptAccessibility = promptAccessibility
        self.checkPostEvent = checkPostEvent
        self.promptPostEvent = promptPostEvent
    }

    public var accessibilityTrusted: Bool {
        checkAccessibility()
    }

    public var postEventAccessGranted: Bool {
        checkPostEvent()
    }

    public func requestAccessibilityPermission() {
        promptAccessibility()
    }

    @discardableResult
    public func requestPostEventAccess() -> Bool {
        promptPostEvent()
    }
}
