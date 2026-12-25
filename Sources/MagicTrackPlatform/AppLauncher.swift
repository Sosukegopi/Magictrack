import AppKit
import Foundation
import MagicTrackCore
import os

/// Abstraction over AppKit running-app focus and launch for deterministic unit testing.
public protocol WorkspaceAppBackend: Sendable {
    func focusRunningApp(bundleId: String) -> Bool
    func applicationURL(bundleId: String) -> URL?
    func openApplication(at url: URL) -> Bool
}

/// Launches or focuses macOS applications strictly by validated bundle identifier.
public final class AppLauncher: AppLaunching, @unchecked Sendable {
    private static let logger = Logger(subsystem: "io.magictrack.MagicTrack", category: "AppLauncher")

    private let backend: WorkspaceAppBackend

    public convenience init() {
        self.init(backend: LiveWorkspaceAppBackend())
    }

    public init(backend: WorkspaceAppBackend) {
        self.backend = backend
    }

    public var isSupported: Bool {
        true
    }

    @discardableResult
    public func launchOrFocus(bundleId: String) -> Bool {
        guard ActionKind.isValidBundleId(bundleId) else {
            Self.logger.warning("Rejected invalid bundle identifier \(bundleId, privacy: .private)")
            return false
        }

        if backend.focusRunningApp(bundleId: bundleId) {
            return true
        }

        guard let appURL = backend.applicationURL(bundleId: bundleId) else {
            Self.logger.info("No application found for bundle identifier \(bundleId, privacy: .private)")
            return false
        }

        return backend.openApplication(at: appURL)
    }
}

private final class LiveWorkspaceAppBackend: WorkspaceAppBackend, @unchecked Sendable {
    private static let logger = Logger(subsystem: "io.magictrack.MagicTrack", category: "LiveWorkspaceAppBackend")

    func focusRunningApp(bundleId: String) -> Bool {
        let activateWork: @MainActor () -> Bool = {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
            guard let app = running.first(where: { !$0.isTerminated }) else {
                return false
            }
            app.unhide()
            if #available(macOS 14.0, *) {
                return app.activate()
            } else {
                return app.activate(options: [.activateIgnoringOtherApps])
            }
        }
        if Thread.isMainThread {
            return MainActor.assumeIsolated(activateWork)
        }
        return DispatchQueue.main.sync {
            MainActor.assumeIsolated(activateWork)
        }
    }

    func applicationURL(bundleId: String) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId)
    }

    func openApplication(at url: URL) -> Bool {
        DispatchQueue.main.async {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
                if let error {
                    Self.logger.error("Failed to open application: \(error.localizedDescription, privacy: .private)")
                }
            }
        }
        return true
    }
}
