import Foundation

// MARK: - Payload enums

/// Media keys MagicTrack can synthesize. Raw values are the stable JSON encoding.
public enum MediaKeyAction: String, Codable, CaseIterable, Hashable, Sendable {
    case playPause
    case next
    case previous
    case mute
    case volumeUp
    case volumeDown
    case rewind
    case fastForward

    public var displayName: String {
        switch self {
        case .playPause: return "Play / Pause"
        case .next: return "Next Track"
        case .previous: return "Previous Track"
        case .mute: return "Mute"
        case .volumeUp: return "Volume Up"
        case .volumeDown: return "Volume Down"
        case .rewind: return "Rewind"
        case .fastForward: return "Fast Forward"
        }
    }
}

/// Window actions performed on the focused window (AXUIElement in the platform layer).
public enum WindowAction: String, Codable, CaseIterable, Hashable, Sendable {
    case snapLeft
    case snapRight
    case maximize
    case center
    case moveToNextScreen

    public var displayName: String {
        switch self {
        case .snapLeft: return "Snap Left"
        case .snapRight: return "Snap Right"
        case .maximize: return "Maximize"
        case .center: return "Center"
        case .moveToNextScreen: return "Move to Next Screen"
        }
    }
}

/// Built-in system actions. Do Not Disturb is intentionally absent: users bind a Shortcut instead.
public enum SystemAction: String, Codable, CaseIterable, Hashable, Sendable {
    case lockScreen
    case screenshotArea
    case screenshotFull
    case screenshotWindow
    case missionControl
    case appExpose
    case showDesktop
    case spotlight

    public var displayName: String {
        switch self {
        case .lockScreen: return "Lock Screen"
        case .screenshotArea: return "Screenshot (Area)"
        case .screenshotFull: return "Screenshot (Full Screen)"
        case .screenshotWindow: return "Screenshot (Window)"
        case .missionControl: return "Mission Control"
        case .appExpose: return "App Exposé"
        case .showDesktop: return "Show Desktop"
        case .spotlight: return "Spotlight"
        }
    }
}

// MARK: - ActionKind

/// The closed set of actions MagicTrack can perform.
///
/// Security: there is deliberately no shell, AppleScript, or arbitrary-command case.
/// Adding one is a product decision that the spec explicitly rejects.
///
/// JSON encoding (discriminated by `kind`):
/// ```
/// {"kind":"none"}
/// {"kind":"mediaKey","key":"playPause"}
/// {"kind":"launchApp","bundleId":"com.apple.Safari"}
/// {"kind":"runShortcut","name":"Focus On"}
/// {"kind":"windowAction","action":"snapLeft"}
/// {"kind":"systemAction","action":"lockScreen"}
/// ```
/// Decoding is strict: unknown `kind` values, unknown payload values, invalid bundle ids
/// and invalid shortcut names all throw `DecodingError.dataCorrupted`.
public enum ActionKind: Hashable, Sendable {
    case none
    case mediaKey(MediaKeyAction)
    case launchApp(bundleId: String)
    case runShortcut(name: String)
    case windowAction(WindowAction)
    case systemAction(SystemAction)

    /// Discriminator values used in JSON.
    public enum Kind: String, CaseIterable, Sendable {
        case none
        case mediaKey
        case launchApp
        case runShortcut
        case windowAction
        case systemAction
    }

    public var kind: Kind {
        switch self {
        case .none: return .none
        case .mediaKey: return .mediaKey
        case .launchApp: return .launchApp
        case .runShortcut: return .runShortcut
        case .windowAction: return .windowAction
        case .systemAction: return .systemAction
        }
    }

    /// Short human-readable description for UI lists and toasts.
    public var displayName: String {
        switch self {
        case .none: return "None"
        case .mediaKey(let key): return key.displayName
        case .launchApp(let bundleId): return "Open \(bundleId)"
        case .runShortcut(let name): return "Shortcut: \(name)"
        case .windowAction(let action): return action.displayName
        case .systemAction(let action): return action.displayName
        }
    }

    // MARK: Validation

    public static let maxBundleIdLength = 255
    public static let maxShortcutNameLength = 256

    /// Equivalent to `^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$` with a max length of 255.
    public static func isValidBundleId(_ value: String) -> Bool {
        guard !value.isEmpty, value.utf8.count <= maxBundleIdLength else { return false }
        let components = value.split(separator: ".", omittingEmptySubsequences: false)
        guard components.count >= 2 else { return false }
        for component in components {
            guard !component.isEmpty else { return false }
            for scalar in component.unicodeScalars {
                guard scalar.isASCII else { return false }
                let v = scalar.value
                let isDigit = v >= 0x30 && v <= 0x39
                let isUpper = v >= 0x41 && v <= 0x5A
                let isLower = v >= 0x61 && v <= 0x7A
                let isHyphen = v == 0x2D
                guard isDigit || isUpper || isLower || isHyphen else { return false }
            }
        }
        return true
    }

    /// Non-empty (ignoring whitespace), at most 256 characters, no control characters
    /// (Unicode category Cc, which includes NUL, CR, LF, TAB, DEL), and not starting with `-`
    /// so it can never be mistaken for a command-line option when passed in argv.
    public static func isValidShortcutName(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= maxShortcutNameLength else { return false }
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        guard !value.hasPrefix("-") else { return false }
        for scalar in value.unicodeScalars where scalar.properties.generalCategory == .control {
            return false
        }
        return true
    }

    /// Throws `ConfigValidationError` if the payload is invalid.
    public func validate() throws {
        switch self {
        case .launchApp(let bundleId):
            guard Self.isValidBundleId(bundleId) else {
                throw ConfigValidationError.invalidBundleId(bundleId)
            }
        case .runShortcut(let name):
            guard Self.isValidShortcutName(name) else {
                throw ConfigValidationError.invalidShortcutName(name)
            }
        case .none, .mediaKey, .windowAction, .systemAction:
            break
        }
    }

    public var isValid: Bool { (try? validate()) != nil }
}

// MARK: - Codable

extension ActionKind: Codable {
    private enum CodingKeys: String, CodingKey {
        case kind
        case key
        case bundleId
        case name
        case action
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawKind = try container.decode(String.self, forKey: .kind)
        guard let kind = Kind(rawValue: rawKind) else {
            throw DecodingError.dataCorruptedError(
                forKey: .kind,
                in: container,
                debugDescription: "Unknown action kind '\(rawKind)'. Allowed: \(Kind.allCases.map(\.rawValue).joined(separator: ", "))"
            )
        }
        switch kind {
        case .none:
            self = .none
        case .mediaKey:
            self = .mediaKey(try container.decode(MediaKeyAction.self, forKey: .key))
        case .launchApp:
            let bundleId = try container.decode(String.self, forKey: .bundleId)
            guard Self.isValidBundleId(bundleId) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .bundleId,
                    in: container,
                    debugDescription: "Invalid bundle id"
                )
            }
            self = .launchApp(bundleId: bundleId)
        case .runShortcut:
            let name = try container.decode(String.self, forKey: .name)
            guard Self.isValidShortcutName(name) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .name,
                    in: container,
                    debugDescription: "Invalid shortcut name"
                )
            }
            self = .runShortcut(name: name)
        case .windowAction:
            self = .windowAction(try container.decode(WindowAction.self, forKey: .action))
        case .systemAction:
            self = .systemAction(try container.decode(SystemAction.self, forKey: .action))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind.rawValue, forKey: .kind)
        switch self {
        case .none:
            break
        case .mediaKey(let key):
            try container.encode(key, forKey: .key)
        case .launchApp(let bundleId):
            try container.encode(bundleId, forKey: .bundleId)
        case .runShortcut(let name):
            try container.encode(name, forKey: .name)
        case .windowAction(let action):
            try container.encode(action, forKey: .action)
        case .systemAction(let action):
            try container.encode(action, forKey: .action)
        }
    }
}
