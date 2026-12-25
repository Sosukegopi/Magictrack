import Dispatch
import Foundation

// Seams between MagicTrackCore and MagicTrackPlatform.
//
// Conventions:
// - Every adapter protocol is `Sendable`: adapters are created once at launch and shared
//   between the serial engine queue and the main thread. Implementations are typically
//   `final class ...: P, @unchecked Sendable` guarding mutable state with a lock.
// - `isSupported` reports whether the capability works on this Mac (missing private
//   symbols, no hardware, no permission). Callers must check it and fail gracefully;
//   adapters must never crash when unsupported, only return `false` / `nil`.
// - Levels and values are normalized to 0...1. `adjust*(delta:)` returns the new level
//   (or `nil` if it could not be read / changed).
// - `HUDPresenting` is the only `@MainActor` protocol (it drives on-screen UI).
// - No method may perform networking, shell, or AppleScript execution.

// MARK: - Infrastructure

/// File I/O used by `ConfigStore`. Permissions are POSIX mode bits (e.g. `0o700`, `0o600`).
public protocol FileSystemProviding: Sendable {
    /// Directory holding MagicTrack's files, normally `~/Library/Application Support/MagicTrack`.
    var directoryURL: URL { get }
    func fileExists(at url: URL) -> Bool
    /// Size in bytes. Throws if the file is missing or unreadable.
    func fileSize(at url: URL) throws -> UInt64
    func readData(at url: URL) throws -> Data
    /// Writes atomically (temp file + rename) and applies `permissions` to the final file.
    func writeAtomicData(_ data: Data, to url: URL, permissions: Int) throws
    /// Creates the directory (and intermediates) if needed and applies `permissions` to it.
    func createDirectoryWithPermissions(at url: URL, permissions: Int) throws
    func setPermissions(_ permissions: Int, at url: URL) throws
    func moveItem(at source: URL, to destination: URL) throws
}

/// Monotonic time source in seconds. Only differences are meaningful.
public protocol ClockProviding: Sendable {
    func now() -> Double
}

/// Default monotonic clock (system uptime; does not advance while asleep).
public struct SystemClock: ClockProviding {
    public init() {}

    public func now() -> Double {
        Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
    }
}

// MARK: - Input

/// Raw trackpad contact frames (MultitouchSupport bridge).
/// The handler is invoked off the main thread; implementations must do minimal work in the
/// device callback and deliver frames on a serial queue.
public protocol MultitouchProviding: Sendable {
    var isSupported: Bool { get }
    var isRunning: Bool { get }
    /// Starts delivering frames. Returns `false` if unsupported or no device could be started.
    @discardableResult
    func start(handler: @escaping @Sendable (TouchFrame) -> Void) -> Bool
    func stop()
}

/// Reads currently held modifiers by polling (never via a keyboard event tap).
public protocol ModifierMonitoring: Sendable {
    func currentModifiers() -> ModifierCombination
}

/// Pointer-event suppression (mouse/scroll/gesture `CGEventTap`). Must fail open.
public protocol PointerSuppressing: Sendable {
    var isSupported: Bool { get }
    /// Whether the tap is installed and allowed to suppress (Settings toggle).
    var isEnabled: Bool { get }
    func setEnabled(_ enabled: Bool)
    /// While `true` (and enabled), pointer events are swallowed. Callers set it on
    /// `interactionBegan` and clear it on `interactionEnded`.
    func setSuppressing(_ suppressing: Bool)
}

// MARK: - Output adapters

public protocol BrightnessControlling: Sendable {
    var isSupported: Bool { get }
    var externalDDCSupported: Bool { get }
    func currentBrightness() -> Double?
    @discardableResult
    func setBrightness(_ value: Double) -> Bool
    @discardableResult
    func adjustBrightness(delta: Double) -> Double?
}

/// DDC/CI brightness for external displays.
public protocol DDCControlling: Sendable {
    var isSupported: Bool { get }
    func connectedDisplayCount() -> Int
    /// Adjusts all controllable external displays; returns the new level of the first one.
    @discardableResult
    func adjustExternalBrightness(delta: Double) -> Double?
}

public protocol VolumeControlling: Sendable {
    var isSupported: Bool { get }
    func currentVolume() -> Double?
    @discardableResult
    func setVolume(_ value: Double) -> Bool
    @discardableResult
    func adjustVolume(delta: Double) -> Double?
    @discardableResult
    func toggleMute() -> Bool
}

public protocol KeyboardBacklightControlling: Sendable {
    var isSupported: Bool { get }
    func currentLevel() -> Double?
    @discardableResult
    func adjustLevel(delta: Double) -> Double?
}

public protocol MediaKeySending: Sendable {
    var isSupported: Bool { get }
    @discardableResult
    func send(_ key: MediaKeyAction) -> Bool
}

public protocol AppLaunching: Sendable {
    var isSupported: Bool { get }
    /// Implementations must re-validate with `ActionKind.isValidBundleId` before launching.
    @discardableResult
    func launchOrFocus(bundleId: String) -> Bool
}

/// Shortcuts.app via `/usr/bin/shortcuts` with an argv array (never a shell).
public protocol ShortcutsRunning: Sendable {
    var isSupported: Bool { get }
    func listShortcuts() -> [String]
    /// Implementations must re-validate with `ActionKind.isValidShortcutName` and require the
    /// name to appear in `listShortcuts()` before running.
    @discardableResult
    func runShortcut(named name: String) -> Bool
}

public protocol WindowManaging: Sendable {
    var isSupported: Bool { get }
    @discardableResult
    func perform(_ action: WindowAction) -> Bool
}

public protocol SystemActionPerforming: Sendable {
    var isSupported: Bool { get }
    @discardableResult
    func perform(_ action: SystemAction) -> Bool
}

public protocol PermissionsChecking: Sendable {
    var accessibilityTrusted: Bool { get }
    var postEventAccessGranted: Bool { get }
    /// Shows the system Accessibility prompt.
    func requestAccessibilityPermission()
    /// `CGRequestPostEventAccess`; returns the resulting grant state.
    @discardableResult
    func requestPostEventAccess() -> Bool
}

/// MagicTrack's own small feedback panel. Main-actor only.
@MainActor
public protocol HUDPresenting: AnyObject {
    /// `value` is 0...1. `symbolName` is an SF Symbol name.
    func showSlider(title: String, symbolName: String, value: Double)
    func showToast(title: String, subtitle: String?)
    func hide()
}

/// Maps an `ActionKind` to the adapters above. Returns `true` if the action was performed.
/// Implementations must re-validate the action and apply rate limiting.
public protocol ActionDispatching: Sendable {
    @discardableResult
    func dispatch(_ action: ActionKind) -> Bool
}

/// Diagnostics-only recorder producing `TouchFrame` JSON fixtures. Off by default and only
/// started by an explicit user action; never record silently.
public protocol TouchFrameRecording: Sendable {
    var isRecording: Bool { get }
    func startRecording(to url: URL) throws
    func record(frame: TouchFrame)
    func stopRecording() throws
}
