import Foundation

// MARK: - Validation errors

/// Thrown by `MagicTrackConfig.validate()` and the nested `validate()` methods.
/// `field` strings are dotted paths such as `"zones.leftEdgeWidth"` or `"topButtons[2].label"`.
public enum ConfigValidationError: Error, Equatable, Sendable, CustomStringConvertible {
    case unsupportedSchemaVersion(Int)
    case nonFiniteValue(field: String)
    case outOfRange(field: String, value: String)
    case invalidButtonCount(Int)
    case overlappingGeometry(String)
    case invalidBundleId(String)
    case invalidShortcutName(String)
    case emptyModifierCombination
    case invalidLabel(field: String)
    case duplicateIdentifier(field: String, value: String)
    case invalidPresetId(String)
    case invalidGesture(name: String, reason: String)
    case tooManyItems(field: String, count: Int, max: Int)

    public var description: String {
        switch self {
        case .unsupportedSchemaVersion(let v):
            return "Unsupported config schemaVersion \(v) (expected \(MagicTrackConfig.currentSchemaVersion))"
        case .nonFiniteValue(let field):
            return "\(field) must be a finite number"
        case .outOfRange(let field, let value):
            return "\(field) is out of range (\(value))"
        case .invalidButtonCount(let n):
            return "buttonCount must be 5 or 6 (got \(n))"
        case .overlappingGeometry(let reason):
            return "Zone geometry overlaps: \(reason)"
        case .invalidBundleId(let id):
            return "Invalid bundle id '\(id)'"
        case .invalidShortcutName:
            return "Invalid shortcut name"
        case .emptyModifierCombination:
            return "Activation modifier combination must not be empty while MagicTrack is enabled"
        case .invalidLabel(let field):
            return "\(field) is not a valid label"
        case .duplicateIdentifier(let field, let value):
            return "Duplicate \(field) '\(value)'"
        case .invalidPresetId(let id):
            return "Invalid preset gesture id '\(id)'"
        case .invalidGesture(let name, let reason):
            return "Invalid gesture '\(name)': \(reason)"
        case .tooManyItems(let field, let count, let max):
            return "\(field) has \(count) items (max \(max))"
        }
    }
}

// MARK: - Validation helpers (internal)

enum Check {
    static func range(_ value: Double, _ range: ClosedRange<Double>, _ field: String) throws {
        guard value.isFinite else { throw ConfigValidationError.nonFiniteValue(field: field) }
        guard range.contains(value) else {
            throw ConfigValidationError.outOfRange(field: field, value: "\(value) not in \(range.lowerBound)...\(range.upperBound)")
        }
    }

    static func range(_ value: Int, _ range: ClosedRange<Int>, _ field: String) throws {
        guard range.contains(value) else {
            throw ConfigValidationError.outOfRange(field: field, value: "\(value) not in \(range.lowerBound)...\(range.upperBound)")
        }
    }

    /// Non-empty after trimming, within `maxLength` characters, and free of control characters.
    static func isValidLabel(_ value: String, maxLength: Int, allowEmpty: Bool = false) -> Bool {
        if value.isEmpty { return allowEmpty }
        guard value.count <= maxLength else { return false }
        if !allowEmpty, value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
        return !value.unicodeScalars.contains { $0.properties.generalCategory == .control }
    }
}

// MARK: - Activation

public enum ModifierKey: String, Codable, CaseIterable, Hashable, Sendable {
    case option
    case command
    case control
    case shift
    case fn

    public var symbol: String {
        switch self {
        case .option: return "⌥"
        case .command: return "⌘"
        case .control: return "⌃"
        case .shift: return "⇧"
        case .fn: return "fn"
        }
    }
}

/// A set of modifier keys. Encodes as a JSON array of key names in canonical order,
/// e.g. `["option","command"]`. Duplicates in input are collapsed.
public struct ModifierCombination: Hashable, Sendable, ExpressibleByArrayLiteral {
    public var keys: Set<ModifierKey>

    public init(_ keys: Set<ModifierKey>) {
        self.keys = keys
    }

    public init(arrayLiteral elements: ModifierKey...) {
        self.keys = Set(elements)
    }

    public static let none: ModifierCombination = []
    public static let defaultActivation: ModifierCombination = [.option]

    public var isEmpty: Bool { keys.isEmpty }

    public func contains(_ key: ModifierKey) -> Bool { keys.contains(key) }

    /// Keys in canonical order (`ModifierKey.allCases` order).
    public var orderedKeys: [ModifierKey] { ModifierKey.allCases.filter { keys.contains($0) } }

    /// Activation semantics: the held modifiers must match this combination **exactly**.
    /// An empty required combination never activates.
    /// (Exact match avoids hijacking the trackpad during other shortcuts such as ⌥⌘-drag.)
    public func isSatisfied(by held: ModifierCombination) -> Bool {
        !keys.isEmpty && held.keys == keys
    }

    /// e.g. "⌃⌥⌘"
    public var displayString: String { orderedKeys.map(\.symbol).joined() }
}

extension ModifierCombination: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.keys = Set(try container.decode([ModifierKey].self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(orderedKeys)
    }
}

public struct ActivationConfig: Codable, Equatable, Sendable {
    /// Modifiers that must be held (exactly) for any zone to react.
    public var modifiers: ModifierCombination

    public init(modifiers: ModifierCombination = .defaultActivation) {
        self.modifiers = modifiers
    }
}

// MARK: - Zone geometry

/// Normalized (0...1) zone sizes. See `Point2D` for the coordinate convention.
public struct ZoneGeometryConfig: Codable, Equatable, Sendable {
    public static let edgeWidthRange: ClosedRange<Double> = 0.02...0.6
    public static let rowHeightRange: ClosedRange<Double> = 0.02...0.6
    public static let allowedButtonCounts: ClosedRange<Int> = 5...6
    /// `left + right` and `top + bottom` must each be strictly less than this.
    public static let maxCombinedFraction = 0.8

    public var leftEdgeWidth: Double
    public var rightEdgeWidth: Double
    public var topRowHeight: Double
    public var bottomCornerHeight: Double
    public var buttonCount: Int

    public init(
        leftEdgeWidth: Double = 0.12,
        rightEdgeWidth: Double = 0.12,
        topRowHeight: Double = 0.18,
        bottomCornerHeight: Double = 0.18,
        buttonCount: Int = 6
    ) {
        self.leftEdgeWidth = leftEdgeWidth
        self.rightEdgeWidth = rightEdgeWidth
        self.topRowHeight = topRowHeight
        self.bottomCornerHeight = bottomCornerHeight
        self.buttonCount = buttonCount
    }

    public func validate() throws {
        try Check.range(leftEdgeWidth, Self.edgeWidthRange, "zones.leftEdgeWidth")
        try Check.range(rightEdgeWidth, Self.edgeWidthRange, "zones.rightEdgeWidth")
        try Check.range(topRowHeight, Self.rowHeightRange, "zones.topRowHeight")
        try Check.range(bottomCornerHeight, Self.rowHeightRange, "zones.bottomCornerHeight")
        guard Self.allowedButtonCounts.contains(buttonCount) else {
            throw ConfigValidationError.invalidButtonCount(buttonCount)
        }
        guard leftEdgeWidth + rightEdgeWidth < Self.maxCombinedFraction else {
            throw ConfigValidationError.overlappingGeometry("leftEdgeWidth + rightEdgeWidth must be < \(Self.maxCombinedFraction)")
        }
        guard topRowHeight + bottomCornerHeight < Self.maxCombinedFraction else {
            throw ConfigValidationError.overlappingGeometry("topRowHeight + bottomCornerHeight must be < \(Self.maxCombinedFraction)")
        }
    }
}

// MARK: - Sliders

public struct SliderConfig: Codable, Equatable, Sendable {
    public static let stepRange: ClosedRange<Double> = 0.01...0.25
    public static let sensitivityRange: ClosedRange<Double> = 0.1...5.0

    /// Discrete increment (0...1 scale) used for key-event fallbacks and value quantization.
    public var brightnessStep: Double
    /// Multiplier from normalized finger travel to brightness change (1.0 = full strip ≈ full range).
    public var brightnessSensitivity: Double
    public var volumeStep: Double
    public var volumeSensitivity: Double
    /// Multiplier for two-finger slides (keyboard backlight and media scrub).
    public var twoFingerSensitivity: Double

    /// Left edge, 1 finger: display brightness.
    public var brightnessEnabled: Bool
    /// Right edge, 1 finger: system volume.
    public var volumeEnabled: Bool
    /// Left edge, 2 fingers: keyboard backlight (best effort; hidden if unsupported).
    public var keyboardBacklightEnabled: Bool
    /// Right edge, 2 fingers: media scrub (rewind / fast-forward key events).
    public var mediaScrubEnabled: Bool
    /// Also adjust external displays over DDC/CI when sliding brightness.
    public var externalDisplayBrightnessEnabled: Bool
    /// Show MagicTrack's own slider HUD.
    public var showHUD: Bool

    public init(
        brightnessStep: Double = 0.0625,
        brightnessSensitivity: Double = 1.0,
        volumeStep: Double = 0.0625,
        volumeSensitivity: Double = 1.0,
        twoFingerSensitivity: Double = 1.0,
        brightnessEnabled: Bool = true,
        volumeEnabled: Bool = true,
        keyboardBacklightEnabled: Bool = true,
        mediaScrubEnabled: Bool = true,
        externalDisplayBrightnessEnabled: Bool = true,
        showHUD: Bool = true
    ) {
        self.brightnessStep = brightnessStep
        self.brightnessSensitivity = brightnessSensitivity
        self.volumeStep = volumeStep
        self.volumeSensitivity = volumeSensitivity
        self.twoFingerSensitivity = twoFingerSensitivity
        self.brightnessEnabled = brightnessEnabled
        self.volumeEnabled = volumeEnabled
        self.keyboardBacklightEnabled = keyboardBacklightEnabled
        self.mediaScrubEnabled = mediaScrubEnabled
        self.externalDisplayBrightnessEnabled = externalDisplayBrightnessEnabled
        self.showHUD = showHUD
    }

    public func validate() throws {
        try Check.range(brightnessStep, Self.stepRange, "sliders.brightnessStep")
        try Check.range(brightnessSensitivity, Self.sensitivityRange, "sliders.brightnessSensitivity")
        try Check.range(volumeStep, Self.stepRange, "sliders.volumeStep")
        try Check.range(volumeSensitivity, Self.sensitivityRange, "sliders.volumeSensitivity")
        try Check.range(twoFingerSensitivity, Self.sensitivityRange, "sliders.twoFingerSensitivity")
    }
}

// MARK: - Top buttons

public struct TopButtonConfig: Codable, Equatable, Sendable, Identifiable {
    public static let idRange: ClosedRange<Int> = 0...5
    public static let maxLabelLength = 32

    /// Button index, 0 = leftmost. Buttons with `id >= zones.buttonCount` are kept but inactive.
    public var id: Int
    public var label: String
    public var primaryAction: ActionKind
    public var forcePressAction: ActionKind

    public init(id: Int, label: String, primaryAction: ActionKind, forcePressAction: ActionKind = .none) {
        self.id = id
        self.label = label
        self.primaryAction = primaryAction
        self.forcePressAction = forcePressAction
    }

    public func validate() throws {
        try Check.range(id, Self.idRange, "topButtons.id")
        guard Check.isValidLabel(label, maxLength: Self.maxLabelLength, allowEmpty: true) else {
            throw ConfigValidationError.invalidLabel(field: "topButtons[\(id)].label")
        }
        try primaryAction.validate()
        try forcePressAction.validate()
    }
}

// MARK: - Corners

public struct CornerConfig: Codable, Equatable, Sendable {
    public var topLeft: ActionKind
    public var topRight: ActionKind
    public var bottomLeft: ActionKind
    public var bottomRight: ActionKind

    public init(
        topLeft: ActionKind = .windowAction(.snapLeft),
        topRight: ActionKind = .windowAction(.snapRight),
        bottomLeft: ActionKind = .windowAction(.center),
        bottomRight: ActionKind = .windowAction(.maximize)
    ) {
        self.topLeft = topLeft
        self.topRight = topRight
        self.bottomLeft = bottomLeft
        self.bottomRight = bottomRight
    }

    public subscript(position: CornerPosition) -> ActionKind {
        get {
            switch position {
            case .topLeft: return topLeft
            case .topRight: return topRight
            case .bottomLeft: return bottomLeft
            case .bottomRight: return bottomRight
            }
        }
        set {
            switch position {
            case .topLeft: topLeft = newValue
            case .topRight: topRight = newValue
            case .bottomLeft: bottomLeft = newValue
            case .bottomRight: bottomRight = newValue
            }
        }
    }

    public func validate() throws {
        for position in CornerPosition.allCases {
            try self[position].validate()
        }
    }
}

// MARK: - Gestures

/// A user-recorded gesture. `samples` are strokes in normalized trackpad coordinates.
/// Recorders should resample each stroke (e.g. to 64 points) before storing to keep the config small.
public struct CustomGestureConfig: Codable, Equatable, Sendable, Identifiable {
    public static let sampleCountRange: ClosedRange<Int> = 3...16
    public static let pointsPerSampleRange: ClosedRange<Int> = 2...512
    /// Stored coordinates must lie in this range on both axes (normalized, with slack for edge overshoot).
    public static let coordinateRange: ClosedRange<Double> = -0.25...1.25
    public static let maxNameLength = 64

    public var id: UUID
    public var name: String
    public var samples: [[Point2D]]
    public var action: ActionKind
    public var enabled: Bool

    public init(id: UUID = UUID(), name: String, samples: [[Point2D]], action: ActionKind, enabled: Bool = true) {
        self.id = id
        self.name = name
        self.samples = samples
        self.action = action
        self.enabled = enabled
    }

    public var totalPointCount: Int { samples.reduce(0) { $0 + $1.count } }

    public func validate() throws {
        guard Check.isValidLabel(name, maxLength: Self.maxNameLength) else {
            throw ConfigValidationError.invalidLabel(field: "gestures.customGestures.name")
        }
        guard Self.sampleCountRange.contains(samples.count) else {
            throw ConfigValidationError.invalidGesture(
                name: name,
                reason: "needs \(Self.sampleCountRange.lowerBound)...\(Self.sampleCountRange.upperBound) samples (got \(samples.count))"
            )
        }
        for sample in samples {
            guard Self.pointsPerSampleRange.contains(sample.count) else {
                throw ConfigValidationError.invalidGesture(
                    name: name,
                    reason: "each sample needs \(Self.pointsPerSampleRange.lowerBound)...\(Self.pointsPerSampleRange.upperBound) points (got \(sample.count))"
                )
            }
            for point in sample {
                guard point.isFinite,
                      Self.coordinateRange.contains(point.x),
                      Self.coordinateRange.contains(point.y)
                else {
                    throw ConfigValidationError.invalidGesture(name: name, reason: "point out of range or not finite")
                }
            }
        }
        try action.validate()
    }
}

/// Binds a built-in preset gesture (by id) to an action.
public struct PresetGestureBinding: Codable, Equatable, Sendable {
    /// Canonical preset ids. `PresetGestures` must generate templates with exactly these ids.
    public static let builtInPresetIds: [String] = [
        "circle", "check", "x", "triangle",
        "arrowLeft", "arrowRight", "arrowUp", "arrowDown",
        "z", "s", "m", "l",
    ]
    public static let maxPresetIdLength = 64

    public var presetId: String
    public var action: ActionKind
    public var enabled: Bool

    public init(presetId: String, action: ActionKind, enabled: Bool = true) {
        self.presetId = presetId
        self.action = action
        self.enabled = enabled
    }

    /// 1...64 ASCII letters, digits, `_` or `-`. Unknown-but-well-formed ids are tolerated
    /// (and simply never match) so configs survive preset-set changes.
    public static func isValidPresetId(_ value: String) -> Bool {
        guard !value.isEmpty, value.utf8.count <= maxPresetIdLength else { return false }
        return value.unicodeScalars.allSatisfy { s in
            guard s.isASCII else { return false }
            let v = s.value
            return (v >= 0x30 && v <= 0x39) || (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A) || v == 0x5F || v == 0x2D
        }
    }

    public func validate() throws {
        guard Self.isValidPresetId(presetId) else {
            throw ConfigValidationError.invalidPresetId(presetId)
        }
        try action.validate()
    }

    public static func defaultBindings() -> [PresetGestureBinding] {
        let actions: [String: ActionKind] = [
            "circle": .systemAction(.spotlight),
            "check": .mediaKey(.playPause),
            "triangle": .systemAction(.screenshotArea),
            "arrowLeft": .windowAction(.snapLeft),
            "arrowRight": .windowAction(.snapRight),
            "arrowUp": .windowAction(.maximize),
            "arrowDown": .systemAction(.showDesktop),
            "m": .mediaKey(.mute),
        ]
        return builtInPresetIds.map { id in
            let action = actions[id] ?? ActionKind.none
            return PresetGestureBinding(presetId: id, action: action, enabled: action != .none)
        }
    }
}

public struct GestureRecognitionConfig: Codable, Equatable, Sendable {
    public static let scoreThresholdRange: ClosedRange<Double> = 0.1...1.0
    public static let maxCustomGestures = 32
    public static let maxPresetBindings = 64
    /// Cap on points across all custom gestures (keeps config.json well under the 1 MB limit).
    public static let maxTotalCustomPoints = 16_384

    public var enabled: Bool
    /// Matches scoring below this do nothing.
    public var scoreThreshold: Double
    /// Show a small toast with the recognized gesture name.
    public var showToast: Bool
    public var presetBindings: [PresetGestureBinding]
    public var customGestures: [CustomGestureConfig]

    public init(
        enabled: Bool = true,
        scoreThreshold: Double = 0.72,
        showToast: Bool = true,
        presetBindings: [PresetGestureBinding] = PresetGestureBinding.defaultBindings(),
        customGestures: [CustomGestureConfig] = []
    ) {
        self.enabled = enabled
        self.scoreThreshold = scoreThreshold
        self.showToast = showToast
        self.presetBindings = presetBindings
        self.customGestures = customGestures
    }

    public func validate() throws {
        try Check.range(scoreThreshold, Self.scoreThresholdRange, "gestures.scoreThreshold")

        guard presetBindings.count <= Self.maxPresetBindings else {
            throw ConfigValidationError.tooManyItems(field: "gestures.presetBindings", count: presetBindings.count, max: Self.maxPresetBindings)
        }
        var presetIds = Set<String>()
        for binding in presetBindings {
            try binding.validate()
            guard presetIds.insert(binding.presetId).inserted else {
                throw ConfigValidationError.duplicateIdentifier(field: "gestures.presetBindings.presetId", value: binding.presetId)
            }
        }

        guard customGestures.count <= Self.maxCustomGestures else {
            throw ConfigValidationError.tooManyItems(field: "gestures.customGestures", count: customGestures.count, max: Self.maxCustomGestures)
        }
        var gestureIds = Set<UUID>()
        var totalPoints = 0
        for gesture in customGestures {
            try gesture.validate()
            guard gestureIds.insert(gesture.id).inserted else {
                throw ConfigValidationError.duplicateIdentifier(field: "gestures.customGestures.id", value: gesture.id.uuidString)
            }
            totalPoints += gesture.totalPointCount
        }
        guard totalPoints <= Self.maxTotalCustomPoints else {
            throw ConfigValidationError.tooManyItems(field: "gestures.customGestures.points", count: totalPoints, max: Self.maxTotalCustomPoints)
        }
    }
}

// MARK: - Engine tuning

public struct EngineTuningConfig: Codable, Equatable, Sendable {
    public static let forcePressPressureThresholdRange: ClosedRange<Double> = 0.1...1.0
    public static let tapMaxDurationRange: ClosedRange<Double> = 0.05...2.0
    public static let tapMaxMovementRange: ClosedRange<Double> = 0.001...0.5
    public static let actionCooldownMsRange: ClosedRange<Int> = 0...5000
    public static let maxActionsPerSecondRange: ClosedRange<Int> = 1...60

    /// Normalized `Touch.pressure` at or above which a top-button press counts as a force press.
    public var forcePressPressureThreshold: Double
    /// Seconds; longer contacts are not taps.
    public var tapMaxDuration: Double
    /// Normalized distance; contacts that travel further are not taps.
    public var tapMaxMovement: Double
    /// Debounce: minimum gap between two dispatches of the same trigger.
    public var actionCooldownMs: Int
    /// Global rate limit across all dispatched actions.
    public var maxActionsPerSecond: Int
    /// Swallow pointer events while the modifier is held and a zone interaction is active.
    public var suppressPointerDuringZone: Bool

    public init(
        forcePressPressureThreshold: Double = 0.75,
        tapMaxDuration: Double = 0.28,
        tapMaxMovement: Double = 0.04,
        actionCooldownMs: Int = 150,
        maxActionsPerSecond: Int = 10,
        suppressPointerDuringZone: Bool = true
    ) {
        self.forcePressPressureThreshold = forcePressPressureThreshold
        self.tapMaxDuration = tapMaxDuration
        self.tapMaxMovement = tapMaxMovement
        self.actionCooldownMs = actionCooldownMs
        self.maxActionsPerSecond = maxActionsPerSecond
        self.suppressPointerDuringZone = suppressPointerDuringZone
    }

    public func validate() throws {
        try Check.range(forcePressPressureThreshold, Self.forcePressPressureThresholdRange, "engine.forcePressPressureThreshold")
        try Check.range(tapMaxDuration, Self.tapMaxDurationRange, "engine.tapMaxDuration")
        try Check.range(tapMaxMovement, Self.tapMaxMovementRange, "engine.tapMaxMovement")
        try Check.range(actionCooldownMs, Self.actionCooldownMsRange, "engine.actionCooldownMs")
        try Check.range(maxActionsPerSecond, Self.maxActionsPerSecondRange, "engine.maxActionsPerSecond")
    }
}

// MARK: - General

public struct GeneralConfig: Codable, Equatable, Sendable {
    /// Global master switch. When false, MagicTrack changes nothing.
    public var enabled: Bool
    public var launchAtLogin: Bool

    public init(enabled: Bool = true, launchAtLogin: Bool = false) {
        self.enabled = enabled
        self.launchAtLogin = launchAtLogin
    }
}

// MARK: - Root

/// The complete persisted configuration (`config.json`).
///
/// Decoding uses synthesized `Codable`: every key is required (missing keys throw) and
/// unknown action kinds throw. Always call `validate()` after decoding.
public struct MagicTrackConfig: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1
    public static let maxTopButtons = 6

    public var schemaVersion: Int
    public var general: GeneralConfig
    public var activation: ActivationConfig
    public var zones: ZoneGeometryConfig
    public var sliders: SliderConfig
    /// Up to 6 buttons with unique ids 0...5. Missing ids behave as `.none`.
    public var topButtons: [TopButtonConfig]
    public var corners: CornerConfig
    public var gestures: GestureRecognitionConfig
    public var engine: EngineTuningConfig

    public init(
        schemaVersion: Int = MagicTrackConfig.currentSchemaVersion,
        general: GeneralConfig = GeneralConfig(),
        activation: ActivationConfig = ActivationConfig(),
        zones: ZoneGeometryConfig = ZoneGeometryConfig(),
        sliders: SliderConfig = SliderConfig(),
        topButtons: [TopButtonConfig] = MagicTrackConfig.defaultTopButtons(),
        corners: CornerConfig = CornerConfig(),
        gestures: GestureRecognitionConfig = GestureRecognitionConfig(),
        engine: EngineTuningConfig = EngineTuningConfig()
    ) {
        self.schemaVersion = schemaVersion
        self.general = general
        self.activation = activation
        self.zones = zones
        self.sliders = sliders
        self.topButtons = topButtons
        self.corners = corners
        self.gestures = gestures
        self.engine = engine
    }

    public static func defaultConfig() -> MagicTrackConfig {
        MagicTrackConfig()
    }

    public static func defaultTopButtons() -> [TopButtonConfig] {
        [
            TopButtonConfig(id: 0, label: "Play/Pause", primaryAction: .mediaKey(.playPause), forcePressAction: .mediaKey(.next)),
            TopButtonConfig(id: 1, label: "Mute", primaryAction: .mediaKey(.mute)),
            TopButtonConfig(id: 2, label: "Mission Control", primaryAction: .systemAction(.missionControl), forcePressAction: .systemAction(.appExpose)),
            TopButtonConfig(id: 3, label: "Desktop", primaryAction: .systemAction(.showDesktop)),
            TopButtonConfig(id: 4, label: "Screenshot", primaryAction: .systemAction(.screenshotArea), forcePressAction: .systemAction(.screenshotFull)),
            TopButtonConfig(id: 5, label: "Spotlight", primaryAction: .systemAction(.spotlight)),
        ]
    }

    /// The configured button for a top-row index, if any.
    public func topButton(at index: Int) -> TopButtonConfig? {
        topButtons.first { $0.id == index }
    }

    public func validate() throws {
        guard schemaVersion == Self.currentSchemaVersion else {
            throw ConfigValidationError.unsupportedSchemaVersion(schemaVersion)
        }
        if general.enabled, activation.modifiers.isEmpty {
            throw ConfigValidationError.emptyModifierCombination
        }
        try zones.validate()
        try sliders.validate()

        guard topButtons.count <= Self.maxTopButtons else {
            throw ConfigValidationError.tooManyItems(field: "topButtons", count: topButtons.count, max: Self.maxTopButtons)
        }
        var buttonIds = Set<Int>()
        for button in topButtons {
            try button.validate()
            guard buttonIds.insert(button.id).inserted else {
                throw ConfigValidationError.duplicateIdentifier(field: "topButtons.id", value: String(button.id))
            }
        }

        try corners.validate()
        try gestures.validate()
        try engine.validate()
    }
}
