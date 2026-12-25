import CoreGraphics
import Foundation
import MagicTrackCore

/// Polls currently held modifier keys via `CGEventSource.flagsState(.combinedSessionState)`.
///
/// Security guarantee: never installs a keyboard event tap.
public final class ModifierMonitor: ModifierMonitoring, @unchecked Sendable {
    private let flagsProvider: @Sendable () -> CGEventFlags

    public init(
        flagsProvider: @escaping @Sendable () -> CGEventFlags = {
            CGEventSource.flagsState(.combinedSessionState)
        }
    ) {
        self.flagsProvider = flagsProvider
    }

    public func currentModifiers() -> ModifierCombination {
        Self.combination(from: flagsProvider())
    }

    /// Converts CoreGraphics modifier flags into a `ModifierCombination`.
    public static func combination(from flags: CGEventFlags) -> ModifierCombination {
        var keys = Set<ModifierKey>()
        if flags.contains(.maskAlternate) {
            keys.insert(.option)
        }
        if flags.contains(.maskCommand) {
            keys.insert(.command)
        }
        if flags.contains(.maskControl) {
            keys.insert(.control)
        }
        if flags.contains(.maskShift) {
            keys.insert(.shift)
        }
        if flags.contains(.maskSecondaryFn) {
            keys.insert(.fn)
        }
        return ModifierCombination(keys)
    }
}
