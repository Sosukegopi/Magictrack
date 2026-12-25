import Foundation
import MagicTrackCore
import os

/// Validates, rate-limits, and routes `ActionKind` values to the appropriate platform adapters.
public final class ActionDispatcher: ActionDispatching, @unchecked Sendable {
    private static let logger = Logger(subsystem: "io.magictrack.MagicTrack", category: "ActionDispatcher")

    private let mediaKeySender: MediaKeySending
    private let appLauncher: AppLaunching
    private let shortcutsRunner: ShortcutsRunning
    private let windowManager: WindowManaging
    private let systemActions: SystemActionPerforming
    private let rateLimiter: (@Sendable (ActionKind) -> Bool)?

    public convenience init(
        rateLimiter: (@Sendable (ActionKind) -> Bool)? = nil
    ) {
        self.init(
            mediaKeySender: MediaKeySender(),
            appLauncher: AppLauncher(),
            shortcutsRunner: ShortcutsRunner(),
            windowManager: WindowManager(),
            systemActions: SystemActions(),
            rateLimiter: rateLimiter
        )
    }

    public init(
        mediaKeySender: MediaKeySending,
        appLauncher: AppLaunching,
        shortcutsRunner: ShortcutsRunning,
        windowManager: WindowManaging,
        systemActions: SystemActionPerforming,
        rateLimiter: (@Sendable (ActionKind) -> Bool)? = nil
    ) {
        self.mediaKeySender = mediaKeySender
        self.appLauncher = appLauncher
        self.shortcutsRunner = shortcutsRunner
        self.windowManager = windowManager
        self.systemActions = systemActions
        self.rateLimiter = rateLimiter
    }

    @discardableResult
    public func dispatch(_ action: ActionKind) -> Bool {
        if case .none = action {
            return false
        }

        do {
            try action.validate()
        } catch {
            Self.logger.warning("Rejected invalid action prior to dispatch: \(error.localizedDescription, privacy: .private)")
            return false
        }

        if let rateLimiter, !rateLimiter(action) {
            Self.logger.debug("Dropped rate-limited action \(action.kind.rawValue, privacy: .private)")
            return false
        }

        switch action {
        case .none:
            return false
        case .mediaKey(let key):
            return mediaKeySender.send(key)
        case .launchApp(let bundleId):
            return appLauncher.launchOrFocus(bundleId: bundleId)
        case .runShortcut(let name):
            return shortcutsRunner.runShortcut(named: name)
        case .windowAction(let windowAction):
            return windowManager.perform(windowAction)
        case .systemAction(let systemAction):
            return systemActions.perform(systemAction)
        }
    }
}
