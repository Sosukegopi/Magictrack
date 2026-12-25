import Foundation
import MagicTrackCore
import MagicTrackTestKit

// Tests for the Phase A core value types: ActionKind, Config, TouchFrame, EngineEvent, SystemClock.

private func encodeJSON<T: Encodable>(_ value: T) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return try encoder.encode(value)
}

private func decodeJSON<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
    try JSONDecoder().decode(type, from: Data(json.utf8))
}

private func roundTrip<T: Codable & Equatable>(_ value: T) throws {
    let data = try encodeJSON(value)
    let decoded = try JSONDecoder().decode(T.self, from: data)
    try expectEqual(decoded, value)
}

private func jsonObject(_ data: Data) throws -> [String: Any] {
    guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        try fail("Expected a JSON object")
    }
    return object
}

private func expectInvalid(
    _ expected: ConfigValidationError,
    file: String = #filePath,
    line: UInt = #line,
    _ mutate: (inout MagicTrackConfig) -> Void
) throws {
    var config = MagicTrackConfig.defaultConfig()
    mutate(&config)
    do {
        try config.validate()
    } catch let error as ConfigValidationError {
        try expectEqual(error, expected, file: file, line: line)
        return
    }
    try fail("Expected validation error \(expected)", file: file, line: line)
}

private func expectRejected(
    file: String = #filePath,
    line: UInt = #line,
    _ mutate: (inout MagicTrackConfig) -> Void
) throws {
    var config = MagicTrackConfig.defaultConfig()
    mutate(&config)
    try expectThrows(ConfigValidationError.self, file: file, line: line) { try config.validate() }
}

private func square(_ offset: Double = 0) -> [Point2D] {
    [
        Point2D(x: 0.2 + offset, y: 0.2), Point2D(x: 0.8, y: 0.2),
        Point2D(x: 0.8, y: 0.8), Point2D(x: 0.2, y: 0.8),
    ]
}

private func validGesture(id: UUID = UUID(), samples: Int = 3, points: [Point2D]? = nil) -> CustomGestureConfig {
    let stroke = points ?? square()
    return CustomGestureConfig(
        id: id,
        name: "Square",
        samples: Array(repeating: stroke, count: samples),
        action: .mediaKey(.next)
    )
}

public enum CoreTypesTests {
    public static func suites() -> [TestSuite] {
        [actionKindSuite(), configDefaultsSuite(), configValidationSuite(), configCodableSuite(), touchSuite()]
    }

    // MARK: ActionKind

    static let allSampleActions: [ActionKind] = {
        var actions: [ActionKind] = [.none, .launchApp(bundleId: "com.apple.Safari"), .runShortcut(name: "Focus On 🌙")]
        actions += MediaKeyAction.allCases.map(ActionKind.mediaKey)
        actions += WindowAction.allCases.map(ActionKind.windowAction)
        actions += SystemAction.allCases.map(ActionKind.systemAction)
        return actions
    }()

    static func actionKindSuite() -> TestSuite {
        TestSuite("ActionKind", cases: [
            TestCase("roundTripsEveryCase") {
                for action in allSampleActions { try roundTrip(action) }
            },
            TestCase("encodesDiscriminatedShape") {
                try expectEqual(String(decoding: try encodeJSON(ActionKind.none), as: UTF8.self), #"{"kind":"none"}"#)
                try expectEqual(String(decoding: try encodeJSON(ActionKind.mediaKey(.playPause)), as: UTF8.self), #"{"key":"playPause","kind":"mediaKey"}"#)
                try expectEqual(String(decoding: try encodeJSON(ActionKind.launchApp(bundleId: "com.a.b")), as: UTF8.self), #"{"bundleId":"com.a.b","kind":"launchApp"}"#)
                try expectEqual(String(decoding: try encodeJSON(ActionKind.runShortcut(name: "X")), as: UTF8.self), #"{"kind":"runShortcut","name":"X"}"#)
                try expectEqual(String(decoding: try encodeJSON(ActionKind.windowAction(.center)), as: UTF8.self), #"{"action":"center","kind":"windowAction"}"#)
                try expectEqual(String(decoding: try encodeJSON(ActionKind.systemAction(.lockScreen)), as: UTF8.self), #"{"action":"lockScreen","kind":"systemAction"}"#)
            },
            TestCase("decodesHandWrittenJSON") {
                try expectEqual(try decodeJSON(ActionKind.self, #"{"kind":"systemAction","action":"spotlight"}"#), .systemAction(.spotlight))
                try expectEqual(try decodeJSON(ActionKind.self, #"{"kind":"none","extra":1}"#), ActionKind.none)
            },
            TestCase("rejectsUnknownKind") {
                for kind in ["shell", "appleScript", "command", "NONE", ""] {
                    try expectThrows(DecodingError.self) {
                        _ = try decodeJSON(ActionKind.self, #"{"kind":"\#(kind)","command":"rm -rf /"}"#)
                    }
                }
            },
            TestCase("unknownKindErrorIsDataCorruptedWithMessage") {
                do {
                    _ = try decodeJSON(ActionKind.self, #"{"kind":"shell"}"#)
                    try fail("should throw")
                } catch DecodingError.dataCorrupted(let context) {
                    try expect(context.debugDescription.contains("Unknown action kind 'shell'"), context.debugDescription)
                }
            },
            TestCase("rejectsMissingKindOrPayload") {
                try expectThrows(DecodingError.self) { _ = try decodeJSON(ActionKind.self, #"{}"#) }
                try expectThrows(DecodingError.self) { _ = try decodeJSON(ActionKind.self, #"{"kind":"mediaKey"}"#) }
                try expectThrows(DecodingError.self) { _ = try decodeJSON(ActionKind.self, #"{"kind":"launchApp"}"#) }
                try expectThrows(DecodingError.self) { _ = try decodeJSON(ActionKind.self, #"{"kind":7}"#) }
            },
            TestCase("rejectsUnknownPayloadValues") {
                try expectThrows(DecodingError.self) { _ = try decodeJSON(ActionKind.self, #"{"kind":"mediaKey","key":"eject"}"#) }
                try expectThrows(DecodingError.self) { _ = try decodeJSON(ActionKind.self, #"{"kind":"windowAction","action":"minimize"}"#) }
                try expectThrows(DecodingError.self) { _ = try decodeJSON(ActionKind.self, #"{"kind":"systemAction","action":"doNotDisturb"}"#) }
            },
            TestCase("rejectsInvalidPayloadStringsOnDecode") {
                try expectThrows(DecodingError.self) { _ = try decodeJSON(ActionKind.self, #"{"kind":"launchApp","bundleId":"Safari"}"#) }
                try expectThrows(DecodingError.self) { _ = try decodeJSON(ActionKind.self, #"{"kind":"launchApp","bundleId":"com.apple.Safari; rm"}"#) }
                try expectThrows(DecodingError.self) { _ = try decodeJSON(ActionKind.self, #"{"kind":"runShortcut","name":""}"#) }
                try expectThrows(DecodingError.self) { _ = try decodeJSON(ActionKind.self, #"{"kind":"runShortcut","name":"a\u0000b"}"#) }
                try expectThrows(DecodingError.self) { _ = try decodeJSON(ActionKind.self, #"{"kind":"runShortcut","name":"--help"}"#) }
            },
            TestCase("bundleIdValidator") {
                let valid = ["com.apple.Safari", "a.b", "com.my-app.X1", "1.2.3", String(repeating: "a", count: 253) + ".b"]
                for id in valid { try expect(ActionKind.isValidBundleId(id), "expected valid: \(id)") }
                let invalid = [
                    "", "com", ".com", "com.", "com..apple", "com.apple/Safari", "com.apple Safari",
                    "com.äpple.x", "com_apple.x", "com.apple.Safari\n", "com.apple\u{0}.x", "../../etc",
                    String(repeating: "a", count: 254) + ".b",
                ]
                for id in invalid { try expect(!ActionKind.isValidBundleId(id), "expected invalid: \(id.debugDescription)") }
            },
            TestCase("bundleIdMaxLengthBoundary") {
                let exact = String(repeating: "a", count: 253) + ".b"
                try expectEqual(exact.utf8.count, 255)
                try expect(ActionKind.isValidBundleId(exact))
            },
            TestCase("shortcutNameValidator") {
                let valid = ["Focus On", "🌙 Do Not Disturb", "a", "Name-with-dash", "👨‍👩‍👧 family", String(repeating: "x", count: 256)]
                for name in valid { try expect(ActionKind.isValidShortcutName(name), "expected valid: \(name)") }
                let invalid = ["", "   ", "\n", String(repeating: "x", count: 257), "a\u{0}b", "a\nb", "tab\there", "del\u{7F}", "-flag", "--", "esc\u{1B}"]
                for name in invalid { try expect(!ActionKind.isValidShortcutName(name), "expected invalid: \(name.debugDescription)") }
            },
            TestCase("validateThrowsSpecificErrors") {
                try ActionKind.none.validate()
                try ActionKind.launchApp(bundleId: "com.apple.mail").validate()
                try expectThrows(ConfigValidationError.self) { try ActionKind.launchApp(bundleId: "bad").validate() }
                do {
                    try ActionKind.launchApp(bundleId: "bad").validate()
                } catch let error as ConfigValidationError {
                    try expectEqual(error, .invalidBundleId("bad"))
                }
                do {
                    try ActionKind.runShortcut(name: "").validate()
                } catch let error as ConfigValidationError {
                    try expectEqual(error, .invalidShortcutName(""))
                }
                try expect(!ActionKind.runShortcut(name: "x\u{0}").isValid)
                try expect(ActionKind.systemAction(.lockScreen).isValid)
            },
            TestCase("kindsAndDisplayNames") {
                try expectEqual(ActionKind.Kind.allCases.count, 6)
                for action in allSampleActions {
                    try expect(!action.displayName.isEmpty)
                    try expectEqual(ActionKind.Kind(rawValue: action.kind.rawValue), action.kind)
                }
                try expectEqual(MediaKeyAction.allCases.count, 8)
                try expectEqual(WindowAction.allCases.count, 5)
                try expectEqual(SystemAction.allCases.count, 8)
            },
        ])
    }

    // MARK: Config defaults

    static func configDefaultsSuite() -> TestSuite {
        TestSuite("ConfigDefaults", cases: [
            TestCase("defaultConfigValidates") {
                try MagicTrackConfig.defaultConfig().validate()
            },
            TestCase("defaultValuesMatchSpec") {
                let c = MagicTrackConfig.defaultConfig()
                try expectEqual(c.schemaVersion, 1)
                try expectEqual(MagicTrackConfig.currentSchemaVersion, 1)
                try expectEqual(c.general.enabled, true)
                try expectEqual(c.general.launchAtLogin, false)
                try expectEqual(c.activation.modifiers, [.option])
                try expectApproxEqual(c.zones.leftEdgeWidth, 0.12)
                try expectApproxEqual(c.zones.rightEdgeWidth, 0.12)
                try expectApproxEqual(c.zones.topRowHeight, 0.18)
                try expectApproxEqual(c.zones.bottomCornerHeight, 0.18)
                try expectEqual(c.zones.buttonCount, 6)
                try expectApproxEqual(c.gestures.scoreThreshold, 0.72)
                try expectEqual(c.gestures.enabled, true)
                try expectEqual(c.gestures.showToast, true)
                try expectEqual(c.gestures.customGestures, [])
                try expectApproxEqual(c.engine.forcePressPressureThreshold, 0.75)
                try expectApproxEqual(c.engine.tapMaxDuration, 0.28)
                try expectApproxEqual(c.engine.tapMaxMovement, 0.04)
                try expectEqual(c.engine.actionCooldownMs, 150)
                try expectEqual(c.engine.maxActionsPerSecond, 10)
                try expectEqual(c.engine.suppressPointerDuringZone, true)
                try expectEqual(c.sliders.showHUD, true)
                try expectEqual(c.sliders.brightnessEnabled, true)
                try expectEqual(c.sliders.volumeEnabled, true)
            },
            TestCase("defaultButtonsCoverAllSixIds") {
                let c = MagicTrackConfig.defaultConfig()
                try expectEqual(c.topButtons.map(\.id), [0, 1, 2, 3, 4, 5])
                try expectEqual(c.topButton(at: 0)?.primaryAction, .mediaKey(.playPause))
                try expectNil(c.topButton(at: 6))
                for button in c.topButtons { try expect(!button.label.isEmpty) }
            },
            TestCase("defaultPresetBindingsCoverBuiltIns") {
                let bindings = PresetGestureBinding.defaultBindings()
                try expectEqual(bindings.map(\.presetId), PresetGestureBinding.builtInPresetIds)
                try expectEqual(PresetGestureBinding.builtInPresetIds.count, 12)
                for binding in bindings {
                    try expect(PresetGestureBinding.isValidPresetId(binding.presetId))
                    try expectEqual(binding.enabled, binding.action != .none)
                }
            },
            TestCase("cornerSubscript") {
                var corners = CornerConfig()
                try expectEqual(corners[.topLeft], .windowAction(.snapLeft))
                corners[.bottomRight] = .mediaKey(.mute)
                try expectEqual(corners.bottomRight, .mediaKey(.mute))
                for position in CornerPosition.allCases {
                    corners[position] = .systemAction(.spotlight)
                    try expectEqual(corners[position], .systemAction(.spotlight))
                }
            },
            TestCase("modifierCombination") {
                let combo: ModifierCombination = [.command, .option, .option]
                try expectEqual(combo.keys.count, 2)
                try expectEqual(combo.orderedKeys, [.option, .command])
                try expectEqual(combo.displayString, "⌥⌘")
                try expect(combo.isSatisfied(by: [.option, .command]))
                try expect(!combo.isSatisfied(by: [.option]))
                try expect(!combo.isSatisfied(by: [.option, .command, .shift]))
                try expect(!ModifierCombination.none.isSatisfied(by: .none))
                try expect(ModifierCombination.defaultActivation.isSatisfied(by: [.option]))
                try expect(ModifierCombination.none.isEmpty)
                try expect(combo.contains(.command))
            },
        ])
    }

    // MARK: Config validation

    static func configValidationSuite() -> TestSuite {
        TestSuite("ConfigValidation", cases: [
            TestCase("schemaVersion") {
                try expectInvalid(.unsupportedSchemaVersion(2)) { $0.schemaVersion = 2 }
                try expectInvalid(.unsupportedSchemaVersion(0)) { $0.schemaVersion = 0 }
            },
            TestCase("emptyModifiersRejectedOnlyWhenEnabled") {
                try expectInvalid(.emptyModifierCombination) { $0.activation.modifiers = [] }
                var config = MagicTrackConfig.defaultConfig()
                config.general.enabled = false
                config.activation.modifiers = []
                try config.validate()
            },
            TestCase("buttonCount") {
                try expectInvalid(.invalidButtonCount(4)) { $0.zones.buttonCount = 4 }
                try expectInvalid(.invalidButtonCount(7)) { $0.zones.buttonCount = 7 }
                var config = MagicTrackConfig.defaultConfig()
                config.zones.buttonCount = 5
                try config.validate()
            },
            TestCase("geometryOverlap") {
                try expectRejected { $0.zones.leftEdgeWidth = 0.4; $0.zones.rightEdgeWidth = 0.4 }
                try expectRejected { $0.zones.topRowHeight = 0.5; $0.zones.bottomCornerHeight = 0.3 }
                var ok = MagicTrackConfig.defaultConfig()
                ok.zones.leftEdgeWidth = 0.39
                ok.zones.rightEdgeWidth = 0.4
                try ok.validate()
            },
            TestCase("geometryBounds") {
                try expectRejected { $0.zones.leftEdgeWidth = 0 }
                try expectRejected { $0.zones.leftEdgeWidth = -0.1 }
                try expectRejected { $0.zones.rightEdgeWidth = 0.7 }
                try expectRejected { $0.zones.topRowHeight = 1.0 }
                try expectRejected { $0.zones.bottomCornerHeight = 0.001 }
            },
            TestCase("rejectsNaNAndInfinity") {
                try expectInvalid(.nonFiniteValue(field: "zones.leftEdgeWidth")) { $0.zones.leftEdgeWidth = .nan }
                try expectInvalid(.nonFiniteValue(field: "gestures.scoreThreshold")) { $0.gestures.scoreThreshold = .infinity }
                try expectInvalid(.nonFiniteValue(field: "engine.tapMaxDuration")) { $0.engine.tapMaxDuration = -.infinity }
                try expectInvalid(.nonFiniteValue(field: "sliders.volumeSensitivity")) { $0.sliders.volumeSensitivity = .nan }
                try expectInvalid(.nonFiniteValue(field: "engine.forcePressPressureThreshold")) { $0.engine.forcePressPressureThreshold = .nan }
            },
            TestCase("numericRanges") {
                try expectRejected { $0.gestures.scoreThreshold = 0.09 }
                try expectRejected { $0.gestures.scoreThreshold = 1.01 }
                try expectRejected { $0.engine.forcePressPressureThreshold = 0.05 }
                try expectRejected { $0.engine.forcePressPressureThreshold = 1.5 }
                try expectRejected { $0.engine.actionCooldownMs = -1 }
                try expectRejected { $0.engine.actionCooldownMs = 5001 }
                try expectRejected { $0.engine.maxActionsPerSecond = 0 }
                try expectRejected { $0.engine.maxActionsPerSecond = 61 }
                try expectRejected { $0.engine.tapMaxDuration = 0 }
                try expectRejected { $0.engine.tapMaxMovement = 0 }
                try expectRejected { $0.sliders.brightnessStep = 0 }
                try expectRejected { $0.sliders.volumeStep = 0.5 }
                try expectRejected { $0.sliders.brightnessSensitivity = 10 }
                try expectRejected { $0.sliders.twoFingerSensitivity = 0 }
            },
            TestCase("numericBoundsInclusive") {
                var c = MagicTrackConfig.defaultConfig()
                c.gestures.scoreThreshold = 0.1
                c.engine.forcePressPressureThreshold = 1.0
                c.engine.actionCooldownMs = 0
                c.engine.maxActionsPerSecond = 60
                try c.validate()
                c.gestures.scoreThreshold = 1.0
                c.engine.forcePressPressureThreshold = 0.1
                c.engine.actionCooldownMs = 5000
                c.engine.maxActionsPerSecond = 1
                try c.validate()
            },
            TestCase("invalidActionsAnywhere") {
                try expectInvalid(.invalidBundleId("nope")) { $0.topButtons[0].primaryAction = .launchApp(bundleId: "nope") }
                try expectInvalid(.invalidShortcutName("")) { $0.topButtons[3].forcePressAction = .runShortcut(name: "") }
                try expectInvalid(.invalidBundleId("x y")) { $0.corners.bottomLeft = .launchApp(bundleId: "x y") }
                try expectInvalid(.invalidShortcutName("-x")) { $0.gestures.presetBindings[0].action = .runShortcut(name: "-x") }
                try expectInvalid(.invalidBundleId("..")) {
                    var gesture = validGesture()
                    gesture.action = .launchApp(bundleId: "..")
                    $0.gestures.customGestures = [gesture]
                }
            },
            TestCase("topButtons") {
                try expectInvalid(.duplicateIdentifier(field: "topButtons.id", value: "1")) { $0.topButtons[0].id = 1 }
                try expectRejected { $0.topButtons[0].id = 6 }
                try expectRejected { $0.topButtons[0].id = -1 }
                try expectRejected { $0.topButtons.append(TopButtonConfig(id: 0, label: "x", primaryAction: .none)) }
                try expectInvalid(.invalidLabel(field: "topButtons[0].label")) { $0.topButtons[0].label = "bad\nlabel" }
                try expectRejected { $0.topButtons[0].label = String(repeating: "x", count: 33) }
                var c = MagicTrackConfig.defaultConfig()
                c.topButtons[0].label = ""
                c.topButtons.removeLast()
                try c.validate()
            },
            TestCase("customGestures") {
                var c = MagicTrackConfig.defaultConfig()
                c.gestures.customGestures = [validGesture()]
                try c.validate()
                try expectRejected { $0.gestures.customGestures = [validGesture(samples: 2)] }
                try expectRejected { $0.gestures.customGestures = [validGesture(samples: 17)] }
                try expectRejected { $0.gestures.customGestures = [validGesture(points: [Point2D(x: 0.5, y: 0.5)])] }
                try expectRejected { $0.gestures.customGestures = [validGesture(points: Array(repeating: .zero, count: 513))] }
                try expectRejected { $0.gestures.customGestures = [validGesture(points: [.zero, Point2D(x: .nan, y: 0)])] }
                try expectRejected { $0.gestures.customGestures = [validGesture(points: [.zero, Point2D(x: 2, y: 0)])] }
                try expectRejected {
                    var g = validGesture()
                    g.name = "  "
                    $0.gestures.customGestures = [g]
                }
                try expectRejected {
                    var g = validGesture()
                    g.name = "a\u{0}"
                    $0.gestures.customGestures = [g]
                }
                let id = UUID()
                try expectInvalid(.duplicateIdentifier(field: "gestures.customGestures.id", value: id.uuidString)) {
                    $0.gestures.customGestures = [validGesture(id: id), validGesture(id: id)]
                }
            },
            TestCase("customGestureLimits") {
                try expectInvalid(.tooManyItems(field: "gestures.customGestures", count: 33, max: 32)) {
                    $0.gestures.customGestures = (0..<33).map { _ in validGesture() }
                }
                // 3 gestures * 16 samples * 512 points = 24_576 > 16_384
                let big = Array(repeating: Point2D(x: 0.5, y: 0.5), count: 512)
                try expectInvalid(.tooManyItems(field: "gestures.customGestures.points", count: 24_576, max: 16_384)) {
                    $0.gestures.customGestures = (0..<3).map { _ in validGesture(samples: 16, points: big) }
                }
            },
            TestCase("presetBindings") {
                try expectInvalid(.duplicateIdentifier(field: "gestures.presetBindings.presetId", value: "circle")) {
                    $0.gestures.presetBindings.append(PresetGestureBinding(presetId: "circle", action: .none))
                }
                try expectInvalid(.invalidPresetId("bad id")) {
                    $0.gestures.presetBindings = [PresetGestureBinding(presetId: "bad id", action: .none)]
                }
                try expectRejected { $0.gestures.presetBindings = [PresetGestureBinding(presetId: "", action: .none)] }
                var c = MagicTrackConfig.defaultConfig()
                c.gestures.presetBindings = [PresetGestureBinding(presetId: "future_preset-2", action: .mediaKey(.next))]
                try c.validate()
            },
            TestCase("errorDescriptionsNonEmpty") {
                let errors: [ConfigValidationError] = [
                    .unsupportedSchemaVersion(9), .nonFiniteValue(field: "f"), .outOfRange(field: "f", value: "1"),
                    .invalidButtonCount(3), .overlappingGeometry("x"), .invalidBundleId("x"), .invalidShortcutName("x"),
                    .emptyModifierCombination, .invalidLabel(field: "f"), .duplicateIdentifier(field: "f", value: "v"),
                    .invalidPresetId("p"), .invalidGesture(name: "n", reason: "r"), .tooManyItems(field: "f", count: 2, max: 1),
                ]
                for error in errors { try expect(!error.description.isEmpty) }
            },
        ])
    }

    // MARK: Config Codable

    static func configCodableSuite() -> TestSuite {
        TestSuite("ConfigCodable", cases: [
            TestCase("defaultRoundTrip") {
                try roundTrip(MagicTrackConfig.defaultConfig())
            },
            TestCase("customizedRoundTrip") {
                var c = MagicTrackConfig.defaultConfig()
                c.activation.modifiers = [.control, .shift, .fn]
                c.zones.buttonCount = 5
                c.corners.topLeft = .launchApp(bundleId: "com.apple.Terminal")
                c.topButtons[2].forcePressAction = .runShortcut(name: "Do Not Disturb")
                c.gestures.customGestures = [validGesture()]
                c.engine.actionCooldownMs = 0
                try c.validate()
                try roundTrip(c)
            },
            TestCase("topLevelKeys") {
                let object = try jsonObject(try encodeJSON(MagicTrackConfig.defaultConfig()))
                try expectEqual(
                    Set(object.keys),
                    ["schemaVersion", "general", "activation", "zones", "sliders", "topButtons", "corners", "gestures", "engine"]
                )
                try expectEqual(object["schemaVersion"] as? Int, 1)
            },
            TestCase("modifierCombinationEncodesCanonicalArray") {
                let data = try encodeJSON(ActivationConfig(modifiers: [.fn, .command, .option]))
                try expectEqual(String(decoding: data, as: UTF8.self), #"{"modifiers":["option","command","fn"]}"#)
                let decoded = try decodeJSON(ModifierCombination.self, #"["shift","shift","control"]"#)
                try expectEqual(decoded, [.shift, .control])
                try expectThrows(DecodingError.self) { _ = try decodeJSON(ModifierCombination.self, #"["hyper"]"#) }
            },
            TestCase("unknownNestedActionKindRejected") {
                let data = try encodeJSON(MagicTrackConfig.defaultConfig())
                var json = String(decoding: data, as: UTF8.self)
                json = json.replacingOccurrences(of: #""kind":"mediaKey""#, with: #""kind":"shell""#)
                try expectThrows(DecodingError.self) { _ = try decodeJSON(MagicTrackConfig.self, json) }
            },
            TestCase("missingKeyRejected") {
                let data = try encodeJSON(MagicTrackConfig.defaultConfig())
                var object = try jsonObject(data)
                object.removeValue(forKey: "engine")
                let stripped = try JSONSerialization.data(withJSONObject: object)
                try expectThrows(DecodingError.self) { _ = try JSONDecoder().decode(MagicTrackConfig.self, from: stripped) }
            },
            TestCase("nonConformingFloatsRejectedByDecoder") {
                try expectThrows(DecodingError.self) { _ = try decodeJSON(Point2D.self, #"{"x":"NaN","y":0}"#) }
                try expectThrows(Error.self) { _ = try decodeJSON(Point2D.self, #"{"x":NaN,"y":0}"#) }
            },
            TestCase("decodedOutOfRangeCaughtByValidate") {
                var object = try jsonObject(try encodeJSON(MagicTrackConfig.defaultConfig()))
                var engine = object["engine"] as? [String: Any] ?? [:]
                engine["maxActionsPerSecond"] = 1000
                object["engine"] = engine
                let data = try JSONSerialization.data(withJSONObject: object)
                let decoded = try JSONDecoder().decode(MagicTrackConfig.self, from: data)
                try expectThrows(ConfigValidationError.self) { try decoded.validate() }
            },
        ])
    }

    // MARK: Touch / events

    static func touchSuite() -> TestSuite {
        TestSuite("TouchTypes", cases: [
            TestCase("touchStateMapping") {
                let expected: [TouchState] = [.notTouching, .starting, .hovering, .making, .touching, .breaking, .lingering, .outOfRange]
                for (raw, state) in expected.enumerated() {
                    try expectEqual(TouchState(multitouchState: raw), state)
                }
                try expectNil(TouchState(multitouchState: 8))
                try expectNil(TouchState(multitouchState: -1))
                try expectEqual(TouchState.allCases.filter(\.isInContact), [.making, .touching])
            },
            TestCase("frameRoundTripAndContacts") {
                let frame = TouchFrame(timestamp: 12.5, deviceId: 0xDEAD_BEEF_0000_0001, touches: [
                    Touch(id: 1, position: Point2D(x: 0.1, y: 0.9), velocity: Point2D(x: 0.5, y: -0.5), pressure: 0.3, size: 1.2, state: .touching),
                    Touch(id: 2, position: Point2D(x: 0.5, y: 0.5), state: .hovering),
                    Touch(id: 3, position: Point2D(x: 0.7, y: 0.2), state: .making),
                ])
                try roundTrip(frame)
                try expectEqual(frame.contacts.map(\.id), [1, 3])
                let object = try jsonObject(try encodeJSON(frame))
                try expectEqual(Set(object.keys), ["timestamp", "deviceId", "touches"])
            },
            TestCase("touchDefaults") {
                let touch = Touch(id: 7, position: Point2D(x: 0.2, y: 0.3))
                try expectEqual(touch.velocity, .zero)
                try expectEqual(touch.pressure, 0)
                try expectEqual(touch.state, .touching)
            },
            TestCase("point2DMath") {
                let a = Point2D(x: 0, y: 0)
                let b = Point2D(x: 3, y: 4)
                try expectApproxEqual(a.distance(to: b), 5)
                try expectEqual(a + b, b)
                try expectEqual(b - b, .zero)
                try expect(!Point2D(x: .nan, y: 0).isFinite)
                try expect(b.isFinite)
            },
            TestCase("zoneAndEventEquality") {
                let zones: Set<ZoneID> = [.leftEdge, .rightEdge, .topButton(0), .topButton(5), .corner(.topLeft), .corner(.bottomRight), .center]
                try expectEqual(zones.count, 7)
                try expectEqual(EngineEvent.buttonTap(index: 2), .buttonTap(index: 2))
                try expectNotEqual(EngineEvent.buttonTap(index: 2), .buttonForcePress(index: 2))
                try expectNotEqual(EngineEvent.sliderDelta(edge: .left, delta: 0.1), .twoFingerSlide(edge: .left, delta: 0.1))
                try expectEqual(EngineEvent.strokeCompleted([.zero]), .strokeCompleted([.zero]))
                try expectEqual(EngineEvent.interactionBegan(.corner(.topRight)), .interactionBegan(.corner(.topRight)))
                try expectEqual(CornerPosition.allCases.count, 4)
                try expectEqual(EdgeSide.allCases.count, 2)
            },
            TestCase("systemClockMonotonic") {
                let clock: any ClockProviding = SystemClock()
                let t1 = clock.now()
                let t2 = clock.now()
                try expect(t1 > 0)
                try expect(t2 >= t1)
            },
        ])
    }
}
