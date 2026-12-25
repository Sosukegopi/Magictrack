import Darwin
import Foundation
import MagicTrackCore
import MagicTrackTestKit

// MARK: - Private Helpers for CoreCoverageTests

private struct DummyForeignError: Error, LocalizedError, Sendable {
    let detail: String
    var errorDescription: String? { detail }
}

/// A `FileSystemProviding` double that intentionally does NOT conform to `SymlinkCheckingFileSystem`,
/// allowing fault injection on `fileSize`, `readData`, and `moveItem` to exercise defensive `ConfigStore` branches.
private final class FaultInjectingFileSystem: FileSystemProviding, @unchecked Sendable {
    let directoryURL: URL
    private let lock = NSLock()

    var existsResult: Bool = true
    var allBackupsExist: Bool = false
    var existingPaths: Set<String> = []
    var reportedSize: UInt64 = 32
    var dataToRead: Data = Data("{}".utf8)
    var fileSizeError: (any Error)?
    var readDataError: (any Error)?
    var moveItemError: (any Error)?
    var writtenData: Data?

    init(directoryURL: URL = URL(fileURLWithPath: "/tmp/magictrack-fault-fs", isDirectory: true)) {
        self.directoryURL = directoryURL
    }

    func fileExists(at url: URL) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if url.lastPathComponent == ConfigStore.configFileName {
            return existsResult
        }
        if allBackupsExist {
            return true
        }
        return existingPaths.contains(url.path)
    }

    func fileSize(at url: URL) throws -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        if let err = fileSizeError { throw err }
        return reportedSize
    }

    func readData(at url: URL) throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        if let err = readDataError { throw err }
        return dataToRead
    }

    func writeAtomicData(_ data: Data, to url: URL, permissions: Int) throws {
        lock.lock()
        defer { lock.unlock() }
        writtenData = data
    }

    func createDirectoryWithPermissions(at url: URL, permissions: Int) throws {}

    func setPermissions(_ permissions: Int, at url: URL) throws {}

    func moveItem(at source: URL, to destination: URL) throws {
        lock.lock()
        defer { lock.unlock() }
        if let err = moveItemError { throw err }
        existsResult = false
        existingPaths.insert(destination.path)
    }
}

// MARK: - CoreCoverageTests

public enum CoreCoverageTests {
    public static func suites() -> [TestSuite] {
        [
            typesAndConfigSuite(),
            presetsAndPointCloudSuite(),
            gestureEngineEdgeSuite(),
            localFileSystemSuite(),
            configStoreEdgeSuite(),
        ]
    }

    // MARK: 1. Core Types, Config, ZoneLayout, Protocols & RateLimiter

    private static func typesAndConfigSuite() -> TestSuite {
        TestSuite("CoreCoverage.TypesAndConfig", cases: [
            TestCase("point2DTouchStateAndTouchFrameHelpers") {
                let a = Point2D(x: 1.5, y: -2.0)
                let b = Point2D(x: 4.5, y: 2.0)
                try expectEqual(a + b, Point2D(x: 6.0, y: 0.0))
                try expectEqual(b - a, Point2D(x: 3.0, y: 4.0))
                try expectApproxEqual(a.distance(to: b), 5.0)
                try expect(a.isFinite)
                try expect(!Point2D(x: .nan, y: 0).isFinite)
                try expect(!Point2D(x: 0, y: .infinity).isFinite)
                try expectEqual(Point2D.zero, Point2D(x: 0, y: 0))

                for raw in 0...7 {
                    let st = try expectNotNil(TouchState(multitouchState: raw))
                    let expectedContact = (raw == 3 || raw == 4)
                    try expectEqual(st.isInContact, expectedContact)
                }
                try expectNil(TouchState(multitouchState: -1))
                try expectNil(TouchState(multitouchState: 8))

                let tMaking = Touch(id: 1, position: Point2D(x: 0.2, y: 0.3), state: .making)
                let tTouching = Touch(id: 2, position: Point2D(x: 0.4, y: 0.5), state: .touching)
                let tHover = Touch(id: 3, position: Point2D(x: 0.6, y: 0.7), state: .hovering)
                let tBreak = Touch(id: 4, position: Point2D(x: 0.8, y: 0.9), state: .breaking)
                let frame = TouchFrame(timestamp: 12.5, deviceId: 99, touches: [tMaking, tTouching, tHover, tBreak])
                try expectEqual(frame.contacts, [tMaking, tTouching])
                try expectEqual(frame.deviceId, 99)
            },

            TestCase("engineEventZoneIdAndSystemClock") {
                let events: Set<EngineEvent> = [
                    .sliderDelta(edge: .left, delta: 0.1),
                    .twoFingerSlide(edge: .right, delta: -0.2),
                    .buttonTap(index: 0),
                    .buttonForcePress(index: 1),
                    .cornerTap(.topLeft),
                    .strokeCompleted([Point2D(x: 0.2, y: 0.2), Point2D(x: 0.5, y: 0.5)]),
                    .interactionBegan(.topButton(0)),
                    .interactionBegan(.corner(.bottomRight)),
                    .interactionBegan(.leftEdge),
                    .interactionBegan(.rightEdge),
                    .interactionBegan(.center),
                    .interactionEnded,
                ]
                try expectEqual(events.count, 12)

                let clock = SystemClock()
                let t0 = clock.now()
                let t1 = clock.now()
                try expect(t0 > 0)
                try expect(t1 >= t0)
            },

            TestCase("modifierSymbolsDisplayStringAndValidationErrors") {
                try expectEqual(ModifierKey.option.symbol, "⌥")
                try expectEqual(ModifierKey.command.symbol, "⌘")
                try expectEqual(ModifierKey.control.symbol, "⌃")
                try expectEqual(ModifierKey.shift.symbol, "⇧")
                try expectEqual(ModifierKey.fn.symbol, "fn")

                let allMods = ModifierCombination([.fn, .shift, .control, .command, .option])
                try expectEqual(allMods.orderedKeys, [.option, .command, .control, .shift, .fn])
                try expectEqual(allMods.displayString, "⌥⌘⌃⇧fn")
                try expect(allMods.contains(.control))
                try expect(!allMods.isEmpty)
                try expect(ModifierCombination.none.isEmpty)
                try expect(!ModifierCombination.none.isSatisfied(by: .none))

                // Exercise non-ASCII preset id scalar check and max preset bindings limit.
                try expect(!PresetGestureBinding.isValidPresetId("café"))
                try expect(!PresetGestureBinding.isValidPresetId(""))
                try expect(PresetGestureBinding.isValidPresetId("custom_preset-09-AZ"))

                let tooManyPresets = (0..<65).map { idx in
                    PresetGestureBinding(presetId: "preset-\(idx)", action: .none, enabled: false)
                }
                let overLimitGestureCfg = GestureRecognitionConfig(presetBindings: tooManyPresets)
                try expectThrows(ConfigValidationError.self) {
                    try overLimitGestureCfg.validate()
                }

                // Exercise all ConfigValidationError descriptions.
                let errors: [ConfigValidationError] = [
                    .unsupportedSchemaVersion(99),
                    .nonFiniteValue(field: "f"),
                    .outOfRange(field: "f", value: "v"),
                    .invalidButtonCount(4),
                    .overlappingGeometry("overlap"),
                    .invalidBundleId("bad"),
                    .invalidShortcutName("-bad"),
                    .emptyModifierCombination,
                    .invalidLabel(field: "lbl"),
                    .duplicateIdentifier(field: "id", value: "dup"),
                    .invalidPresetId("bad!"),
                    .invalidGesture(name: "g", reason: "r"),
                    .tooManyItems(field: "items", count: 70, max: 64),
                ]
                for err in errors {
                    try expect(!err.description.isEmpty)
                }
            },

            TestCase("zoneLayoutOutOfBoundsButtonRectAndNonFiniteGeometry") {
                let layout = ZoneLayout()
                try expectNil(layout.topButtonRect(at: -1))
                try expectNil(layout.topButtonRect(at: 6))
                try expectEqual(layout.rect(for: .topButton(-1)), NormalizedRect(x: 0, y: 0, width: 0, height: 0))
                try expectEqual(layout.rect(for: .topButton(99)), NormalizedRect(x: 0, y: 0, width: 0, height: 0))

                let r = NormalizedRect(x: 0.2, y: 0.3, width: 0.4, height: 0.5)
                try expectApproxEqual(r.minX, 0.2)
                try expectApproxEqual(r.minY, 0.3)
                try expectApproxEqual(r.maxX, 0.6)
                try expectApproxEqual(r.maxY, 0.8)
                try expectApproxEqual(r.midX, 0.4)
                try expectApproxEqual(r.midY, 0.55)
                try expectEqual(r.center, Point2D(x: 0.4, y: 0.55))
                try expect(r.contains(Point2D(x: 0.4, y: 0.55)))
                try expect(!r.contains(Point2D(x: .nan, y: 0.5)))

                let nonFiniteGeo = ZoneGeometryConfig(
                    leftEdgeWidth: .nan,
                    rightEdgeWidth: .infinity,
                    topRowHeight: -.infinity,
                    bottomCornerHeight: .nan,
                    buttonCount: 5
                )
                let nfLayout = ZoneLayout(config: nonFiniteGeo)
                try expectEqual(nfLayout.zone(at: Point2D(x: 0.5, y: 0.5)), .center)
                try expectEqual(nfLayout.zone(at: Point2D(x: .nan, y: 0.5)), .center)
                try expectEqual(nfLayout.allZones().count, 4 + 2 + 5 + 1)
            },
        ])
    }

    // MARK: 2. PresetGestures & PointCloudRecognizer Edge Cases

    private static func presetsAndPointCloudSuite() -> TestSuite {
        TestSuite("CoreCoverage.PresetsAndPointCloud", cases: [
            TestCase("presetGesturesPreviewPointsAndLookup") {
                let all = PresetGestures.allPresets()
                try expectEqual(all.count, 12)
                for preset in all {
                    try expect(!preset.previewPoints.isEmpty)
                    try expectEqual(PresetGestures.preset(id: preset.id), preset)
                }
                let xPreset = try expectNotNil(PresetGestures.preset(id: "x"))
                try expectEqual(xPreset.previewStrokes.count, 2)
                try expectEqual(xPreset.previewPoints.count, 4)
                try expectNil(PresetGestures.preset(id: "does-not-exist"))
                try expect(PresetGestures.allTemplates().count >= 12)
            },

            TestCase("resampleAndNormalizeDegenerateInputs") {
                try expectEqual(PointCloudRecognizer.pathLength([]), 0.0)
                try expectEqual(PointCloudRecognizer.pathLength([Point2D(x: 0.5, y: 0.5)]), 0.0)

                // Single-stroke resample edge cases
                try expectEqual(PointCloudRecognizer.resample([], count: 8), [])
                try expectEqual(PointCloudRecognizer.resample([Point2D(x: .nan, y: 1)], count: 8), [])
                try expectEqual(PointCloudRecognizer.resample([Point2D(x: 0.2, y: 0.3)], count: 0), [])
                try expectEqual(PointCloudRecognizer.resample([Point2D(x: 0.2, y: 0.3)], count: 1), [Point2D(x: 0.2, y: 0.3)])
                try expectEqual(
                    PointCloudRecognizer.resample([Point2D(x: 0.2, y: 0.3)], count: 4),
                    Array(repeating: Point2D(x: 0.2, y: 0.3), count: 4)
                )
                let duplicatePts = [Point2D(x: 0.5, y: 0.5), Point2D(x: 0.5, y: 0.5), Point2D(x: 0.5, y: 0.5)]
                try expectEqual(
                    PointCloudRecognizer.resample(duplicatePts, count: 5),
                    Array(repeating: Point2D(x: 0.5, y: 0.5), count: 5)
                )

                // Multi-stroke resample edge cases
                try expectEqual(PointCloudRecognizer.resample(strokes: [], count: 8), [])
                try expectEqual(PointCloudRecognizer.resample(strokes: [[Point2D(x: 0, y: 0)]], count: 0), [])

                // Multi-stroke zero total length
                let zeroLenStrokes = [
                    [Point2D(x: 0.25, y: 0.75), Point2D(x: 0.25, y: 0.75)],
                    [Point2D(x: 0.60, y: 0.10)],
                ]
                try expectEqual(
                    PointCloudRecognizer.resample(strokes: zeroLenStrokes, count: 6),
                    Array(repeating: Point2D(x: 0.25, y: 0.75), count: 6)
                )

                // Multi-stroke where requested count n < stroke count (assigned > n)
                let threeStrokes = [
                    [Point2D(x: 0.0, y: 0.0), Point2D(x: 1.0, y: 0.0)],
                    [Point2D(x: 0.0, y: 0.5), Point2D(x: 1.0, y: 0.5)],
                    [Point2D(x: 0.0, y: 1.0), Point2D(x: 1.0, y: 1.0)],
                ]
                let truncated = PointCloudRecognizer.resample(strokes: threeStrokes, count: 2)
                try expectEqual(truncated, [Point2D(x: 0.0, y: 0.0), Point2D(x: 0.0, y: 0.5)])

                // Normalize empty & zero-extent clouds
                try expectEqual(PointCloudRecognizer.normalize([]), [])
                let zeroExtentNorm = PointCloudRecognizer.normalize(duplicatePts)
                try expectEqual(zeroExtentNorm, Array(repeating: .zero, count: 3))

                // Score edge cases
                try expectEqual(PointCloudRecognizer.score(fromWeightedDistance: .nan, pointCount: 32), 0.0)
                try expectEqual(PointCloudRecognizer.score(fromWeightedDistance: .infinity, pointCount: 32), 0.0)
                try expectEqual(PointCloudRecognizer.score(fromWeightedDistance: 0.1, pointCount: 0), 0.0)
                try expectApproxEqual(PointCloudRecognizer.score(fromWeightedDistance: 0.0, pointCount: 32), 1.0)
            },

            TestCase("customSampleCountMismatchedTemplatesAndConfigTemplates") {
                // Sample count below 4 clamps to 4.
                let tinyRec = PointCloudRecognizer(sampleCount: 2)
                try expectEqual(tinyRec.sampleCount, 4)

                // Recognizer with sampleCount=16 matching against 32-point preset templates (re-resamples dynamically)
                // and skipping an empty GestureTemplate.
                let rec16 = PointCloudRecognizer(sampleCount: 16)
                let emptyTemplate = GestureTemplate(id: "empty", name: "Empty", strokes: [])
                let checkPreset = try expectNotNil(PresetGestures.preset(id: "check"))
                let checkStroke = checkPreset.previewPoints

                // Only empty template -> target.count != sampleCount -> returns nil
                try expectNil(rec16.recognize(points: checkStroke, templates: [emptyTemplate], scoreThreshold: 0.5))

                // Mixed empty + 32-point preset templates -> matches "check"
                let mixedTemplates = [emptyTemplate] + PresetGestures.allTemplates()
                let match = try expectNotNil(rec16.recognize(points: checkStroke, templates: mixedTemplates, scoreThreshold: 0.65))
                try expectEqual(match.id, "check")

                // templates(from:presets:includeDisabled:) with both default (32) and non-default (16) sampleCount
                let customSample = [Point2D(x: 0.1, y: 0.9), Point2D(x: 0.1, y: 0.1), Point2D(x: 0.9, y: 0.1)]
                let enabledCustom = CustomGestureConfig(
                    name: "MyL",
                    samples: [customSample, customSample, customSample],
                    action: .mediaKey(.playPause),
                    enabled: true
                )
                let disabledCustom = CustomGestureConfig(
                    name: "DisabledZ",
                    samples: [customSample, customSample, customSample],
                    action: .mediaKey(.mute),
                    enabled: false
                )
                let gestureCfg = GestureRecognitionConfig(
                    enabled: true,
                    scoreThreshold: 0.65,
                    showToast: true,
                    presetBindings: [
                        PresetGestureBinding(presetId: "check", action: .mediaKey(.playPause), enabled: true),
                        PresetGestureBinding(presetId: "circle", action: .none, enabled: false),
                        PresetGestureBinding(presetId: "unknownFutureId", action: .mediaKey(.next), enabled: true),
                    ],
                    customGestures: [enabledCustom, disabledCustom]
                )

                let rec32 = PointCloudRecognizer()
                let active32 = rec32.templates(from: gestureCfg, includeDisabled: false)
                // 1 enabled preset ("check") + 3 samples of enabledCustom = 4 templates
                try expectEqual(active32.count, 4)

                let all32 = rec32.templates(from: gestureCfg, includeDisabled: true)
                // 2 known presets ("check" + "circle") + 6 samples across 2 custom gestures = 8 templates
                try expectEqual(all32.count, 8)

                let all16 = rec16.templates(from: gestureCfg, includeDisabled: true)
                try expectEqual(all16.count, 8)
                try expectEqual(all16[0].normalizedPoints.count, 16)

                // Config-driven recognize(points:config:)
                let cfgMatch = try expectNotNil(rec32.recognize(points: checkStroke, config: gestureCfg))
                try expectEqual(cfgMatch.id, "check")

                var disabledCfg = gestureCfg
                disabledCfg.enabled = false
                try expectNil(rec32.recognize(points: checkStroke, config: disabledCfg))
            },
        ])
    }

    // MARK: 3. GestureEngine Uncovered Branches & Transitions

    private static func gestureEngineEdgeSuite() -> TestSuite {
        TestSuite("CoreCoverage.GestureEngine", cases: [
            TestCase("disableConfigMidInteractionAndResetWhileActive") {
                let engine = GestureEngine()
                let opt: ModifierCombination = [.option]
                var cfg = MagicTrackConfig.defaultConfig()

                try expectEqual(engine.isInteractionActive, false)

                let f0 = TouchFrame(timestamp: 1.0, touches: [Touch(id: 1, position: Point2D(x: 0.05, y: 0.5))])
                try expectEqual(engine.handle(frame: f0, modifiers: opt, config: cfg), [.interactionBegan(.leftEdge)])
                try expectEqual(engine.isInteractionActive, true)

                // Disabling config mid-interaction emits .interactionEnded cleanly.
                cfg.general.enabled = false
                let f1 = TouchFrame(timestamp: 1.02, touches: [Touch(id: 1, position: Point2D(x: 0.05, y: 0.6))])
                try expectEqual(engine.handle(frame: f1, modifiers: opt, config: cfg), [.interactionEnded])
                try expectEqual(engine.isInteractionActive, false)
                // Subsequent frame while disabled stays idle and silent.
                try expectEqual(engine.handle(frame: f1, modifiers: opt, config: cfg), [])

                // Re-enable and verify reset() clears active state.
                cfg.general.enabled = true
                try expectEqual(engine.handle(frame: f0, modifiers: opt, config: cfg), [.interactionBegan(.leftEdge)])
                try expectEqual(engine.isInteractionActive, true)
                engine.reset()
                try expectEqual(engine.isInteractionActive, false)
            },

            TestCase("idleEmptyNonFiniteMultiFingerAndDisabledZoneGuards") {
                let engine = GestureEngine()
                let opt: ModifierCombination = [.option]
                var cfg = MagicTrackConfig.defaultConfig()

                // Empty contacts & non-finite contacts while modifier held in .idle
                let emptyFrame = TouchFrame(timestamp: 1.0, touches: [])
                try expectEqual(engine.handle(frame: emptyFrame, modifiers: opt, config: cfg), [])

                let nanFrame = TouchFrame(
                    timestamp: 1.01,
                    touches: [
                        Touch(id: 1, position: Point2D(x: .nan, y: 0.5), state: .touching),
                        Touch(id: 2, position: Point2D(x: 0.5, y: 0.5), state: .hovering),
                    ]
                )
                try expectEqual(engine.handle(frame: nanFrame, modifiers: opt, config: cfg), [])

                // 2 contacts in center -> ignoredUntilLift until empty frame
                let twoCenter = TouchFrame(
                    timestamp: 1.1,
                    touches: [
                        Touch(id: 1, position: Point2D(x: 0.4, y: 0.5)),
                        Touch(id: 2, position: Point2D(x: 0.6, y: 0.5)),
                    ]
                )
                try expectEqual(engine.handle(frame: twoCenter, modifiers: opt, config: cfg), [])
                try expectEqual(engine.isInteractionActive, false)
                // Still ignored while finger stays down
                let oneCenter = TouchFrame(timestamp: 1.15, touches: [Touch(id: 1, position: Point2D(x: 0.45, y: 0.55))])
                try expectEqual(engine.handle(frame: oneCenter, modifiers: opt, config: cfg), [])
                // Lift resets back to idle
                try expectEqual(engine.handle(frame: TouchFrame(timestamp: 1.2, touches: []), modifiers: opt, config: cfg), [])

                // 3 contacts from idle -> ignoredUntilLift
                let threeTouches = TouchFrame(
                    timestamp: 1.3,
                    touches: [
                        Touch(id: 1, position: Point2D(x: 0.05, y: 0.4)),
                        Touch(id: 2, position: Point2D(x: 0.05, y: 0.5)),
                        Touch(id: 3, position: Point2D(x: 0.05, y: 0.6)),
                    ]
                )
                try expectEqual(engine.handle(frame: threeTouches, modifiers: opt, config: cfg), [])
                _ = engine.handle(frame: TouchFrame(timestamp: 1.35, touches: []), modifiers: opt, config: cfg)

                // Disabled right-edge sliders (volume & mediaScrub both false)
                cfg.sliders.volumeEnabled = false
                cfg.sliders.mediaScrubEnabled = false
                let rightTouch = TouchFrame(timestamp: 1.4, touches: [Touch(id: 1, position: Point2D(x: 0.95, y: 0.5))])
                try expectEqual(engine.handle(frame: rightTouch, modifiers: opt, config: cfg), [])
                _ = engine.handle(frame: TouchFrame(timestamp: 1.45, touches: []), modifiers: opt, config: cfg)

                // Disabled center gestures
                cfg.gestures.enabled = false
                let centerTouch = TouchFrame(timestamp: 1.5, touches: [Touch(id: 1, position: Point2D(x: 0.5, y: 0.5))])
                try expectEqual(engine.handle(frame: centerTouch, modifiers: opt, config: cfg), [])
                _ = engine.handle(frame: TouchFrame(timestamp: 1.55, touches: []), modifiers: opt, config: cfg)
            },

            TestCase("edgeSliderModeTransitionsIdSwapsZeroDeltasAndThreeFingerCancel") {
                let engine = GestureEngine()
                let opt: ModifierCombination = [.option]
                var cfg = MagicTrackConfig.defaultConfig()

                // Start 2-finger slide on right edge
                let r2Start = TouchFrame(
                    timestamp: 2.0,
                    touches: [
                        Touch(id: 10, position: Point2D(x: 0.95, y: 0.40)),
                        Touch(id: 11, position: Point2D(x: 0.95, y: 0.50)),
                    ]
                )
                try expectEqual(engine.handle(frame: r2Start, modifiers: opt, config: cfg), [.interactionBegan(.rightEdge)])

                // Zero delta on 2-finger slide emits nothing
                try expectEqual(engine.handle(frame: r2Start, modifiers: opt, config: cfg), [])

                // Positive 2-finger slide delta
                let r2Move = TouchFrame(
                    timestamp: 2.02,
                    touches: [
                        Touch(id: 10, position: Point2D(x: 0.95, y: 0.45)),
                        Touch(id: 11, position: Point2D(x: 0.95, y: 0.55)),
                    ]
                )
                let evs = engine.handle(frame: r2Move, modifiers: opt, config: cfg)
                try expectEqual(evs.count, 1)
                if case .twoFingerSlide(let edge, let delta) = evs[0] {
                    try expectEqual(edge, .right)
                    try expectApproxEqual(delta, 0.05)
                } else {
                    try fail("Expected twoFingerSlide on right edge")
                }

                // 2-finger ID swap updates tracked IDs without delta jump
                let r2Swapped = TouchFrame(
                    timestamp: 2.04,
                    touches: [
                        Touch(id: 10, position: Point2D(x: 0.95, y: 0.70)),
                        Touch(id: 12, position: Point2D(x: 0.95, y: 0.80)),
                    ]
                )
                try expectEqual(engine.handle(frame: r2Swapped, modifiers: opt, config: cfg), [])

                // Drop from 2 fingers to 1 finger smoothly (no jump)
                let r1Drop = TouchFrame(timestamp: 2.06, touches: [Touch(id: 12, position: Point2D(x: 0.95, y: 0.60))])
                try expectEqual(engine.handle(frame: r1Drop, modifiers: opt, config: cfg), [])

                // Zero delta in 1-finger mode emits nothing
                try expectEqual(engine.handle(frame: r1Drop, modifiers: opt, config: cfg), [])

                // 1-finger ID swap updates tracked ID without delta jump
                let r1Swapped = TouchFrame(timestamp: 2.08, touches: [Touch(id: 99, position: Point2D(x: 0.95, y: 0.30))])
                try expectEqual(engine.handle(frame: r1Swapped, modifiers: opt, config: cfg), [])

                // Promote from 1 finger back to 2 fingers smoothly
                let r2Promote = TouchFrame(
                    timestamp: 2.10,
                    touches: [
                        Touch(id: 99, position: Point2D(x: 0.95, y: 0.30)),
                        Touch(id: 100, position: Point2D(x: 0.95, y: 0.40)),
                    ]
                )
                try expectEqual(engine.handle(frame: r2Promote, modifiers: opt, config: cfg), [])

                // 3rd finger cancels edge slider with .interactionEnded
                let r3Cancel = TouchFrame(
                    timestamp: 2.12,
                    touches: [
                        Touch(id: 99, position: Point2D(x: 0.95, y: 0.30)),
                        Touch(id: 100, position: Point2D(x: 0.95, y: 0.40)),
                        Touch(id: 101, position: Point2D(x: 0.95, y: 0.50)),
                    ]
                )
                try expectEqual(engine.handle(frame: r3Cancel, modifiers: opt, config: cfg), [.interactionEnded])
                _ = engine.handle(frame: TouchFrame(timestamp: 2.14, touches: []), modifiers: opt, config: cfg)

                // Left-edge 1-finger slide when brightnessEnabled=false but keyboardBacklightEnabled=true emits no 1-finger delta
                cfg.sliders.brightnessEnabled = false
                cfg.sliders.keyboardBacklightEnabled = true
                let l1 = TouchFrame(timestamp: 2.2, touches: [Touch(id: 1, position: Point2D(x: 0.05, y: 0.4))])
                try expectEqual(engine.handle(frame: l1, modifiers: opt, config: cfg), [.interactionBegan(.leftEdge)])
                let l2 = TouchFrame(timestamp: 2.22, touches: [Touch(id: 1, position: Point2D(x: 0.05, y: 0.6))])
                try expectEqual(engine.handle(frame: l2, modifiers: opt, config: cfg), [])
                try expectEqual(engine.handle(frame: TouchFrame(timestamp: 2.24, touches: []), modifiers: opt, config: cfg), [.interactionEnded])
            },

            TestCase("topButtonInitialForcePressNonFinitePressureMultiFingerAndReplacementLift") {
                let engine = GestureEngine()
                let opt: ModifierCombination = [.option]
                let cfg = MagicTrackConfig.defaultConfig()
                let btnPos = Point2D(x: 0.18, y: 0.92) // topButton(0)

                // 1. Immediate force press on initial contact frame
                let immediateForce = TouchFrame(
                    timestamp: 3.0,
                    touches: [Touch(id: 1, position: btnPos, pressure: 0.95)]
                )
                try expectEqual(
                    engine.handle(frame: immediateForce, modifiers: opt, config: cfg),
                    [.interactionBegan(.topButton(0)), .buttonForcePress(index: 0)]
                )
                // Lift after force press must NOT emit .buttonTap
                try expectEqual(
                    engine.handle(frame: TouchFrame(timestamp: 3.05, touches: []), modifiers: opt, config: cfg),
                    [.interactionEnded]
                )

                // 2. Non-finite (.nan) pressure sanitized to 0, then force-press outside button ignored, then multi-finger cancel
                let nanPress = TouchFrame(
                    timestamp: 3.1,
                    touches: [Touch(id: 2, position: btnPos, pressure: .nan)]
                )
                try expectEqual(engine.handle(frame: nanPress, modifiers: opt, config: cfg), [.interactionBegan(.topButton(0))])
                // Drag into center and press hard -> should NOT fire buttonForcePress
                let driftedHard = TouchFrame(
                    timestamp: 3.12,
                    touches: [Touch(id: 2, position: Point2D(x: 0.5, y: 0.5), pressure: 0.95)]
                )
                try expectEqual(engine.handle(frame: driftedHard, modifiers: opt, config: cfg), [])
                // Second finger lands -> cancels with .interactionEnded
                let twoFingers = TouchFrame(
                    timestamp: 3.14,
                    touches: [
                        Touch(id: 2, position: Point2D(x: 0.5, y: 0.5)),
                        Touch(id: 3, position: Point2D(x: 0.6, y: 0.5)),
                    ]
                )
                try expectEqual(engine.handle(frame: twoFingers, modifiers: opt, config: cfg), [.interactionEnded])
                _ = engine.handle(frame: TouchFrame(timestamp: 3.16, touches: []), modifiers: opt, config: cfg)

                // 3. Tracked touch replaced by another touch ID on lift frame (after timeout so not a quick tap)
                let startBtn = TouchFrame(timestamp: 4.0, touches: [Touch(id: 5, position: btnPos, pressure: 0.1)])
                try expectEqual(engine.handle(frame: startBtn, modifiers: opt, config: cfg), [.interactionBegan(.topButton(0))])
                let replacedOnLift = TouchFrame(timestamp: 4.5, touches: [Touch(id: 6, position: btnPos, pressure: 0.1)])
                try expectEqual(engine.handle(frame: replacedOnLift, modifiers: opt, config: cfg), [.interactionEnded])
                // Now in ignoredUntilLift until touch 6 lifts
                try expectEqual(engine.handle(frame: TouchFrame(timestamp: 4.52, touches: []), modifiers: opt, config: cfg), [])
            },

            TestCase("cornerHoldDriftMultiFingerCancelAndCenterStrokeEdgeBranches") {
                let engine = GestureEngine()
                let opt: ModifierCombination = [.option]
                let cfg = MagicTrackConfig.defaultConfig()
                let topLeftPos = Point2D(x: 0.05, y: 0.95)

                // 1. Multi-frame corner hold within tapMaxMovement -> fires cornerTap
                try expectEqual(
                    engine.handle(frame: TouchFrame(timestamp: 5.0, touches: [Touch(id: 1, position: topLeftPos)]), modifiers: opt, config: cfg),
                    [.interactionBegan(.corner(.topLeft))]
                )
                try expectEqual(
                    engine.handle(
                        frame: TouchFrame(timestamp: 5.05, touches: [Touch(id: 1, position: Point2D(x: 0.06, y: 0.95))]),
                        modifiers: opt,
                        config: cfg
                    ),
                    []
                )
                try expectEqual(
                    engine.handle(frame: TouchFrame(timestamp: 5.10, touches: []), modifiers: opt, config: cfg),
                    [.cornerTap(.topLeft), .interactionEnded]
                )

                // 2. Corner drift exceeding tapMaxMovement -> lifts without cornerTap (with replacement touch on lift)
                _ = engine.handle(frame: TouchFrame(timestamp: 5.2, touches: [Touch(id: 2, position: topLeftPos)]), modifiers: opt, config: cfg)
                _ = engine.handle(
                    frame: TouchFrame(timestamp: 5.25, touches: [Touch(id: 2, position: Point2D(x: 0.30, y: 0.50))]),
                    modifiers: opt,
                    config: cfg
                )
                try expectEqual(
                    engine.handle(frame: TouchFrame(timestamp: 5.30, touches: [Touch(id: 3, position: topLeftPos)]), modifiers: opt, config: cfg),
                    [.interactionEnded]
                )
                _ = engine.handle(frame: TouchFrame(timestamp: 5.32, touches: []), modifiers: opt, config: cfg)

                // 3. Corner 2-finger cancel
                _ = engine.handle(frame: TouchFrame(timestamp: 5.4, touches: [Touch(id: 4, position: topLeftPos)]), modifiers: opt, config: cfg)
                try expectEqual(
                    engine.handle(
                        frame: TouchFrame(
                            timestamp: 5.42,
                            touches: [Touch(id: 4, position: topLeftPos), Touch(id: 5, position: Point2D(x: 0.5, y: 0.5))]
                        ),
                        modifiers: opt,
                        config: cfg
                    ),
                    [.interactionEnded]
                )
                _ = engine.handle(frame: TouchFrame(timestamp: 5.44, touches: []), modifiers: opt, config: cfg)

                // 4. Center stroke: tiny movement rejected + replacement touch on lift, and 2-finger cancel
                let c0 = Point2D(x: 0.50, y: 0.50)
                try expectEqual(
                    engine.handle(frame: TouchFrame(timestamp: 6.0, touches: [Touch(id: 7, position: c0)]), modifiers: opt, config: cfg),
                    [.interactionBegan(.center)]
                )
                // Micro-jitter < 0.002 spacing
                try expectEqual(
                    engine.handle(
                        frame: TouchFrame(timestamp: 6.02, touches: [Touch(id: 7, position: Point2D(x: 0.5005, y: 0.5005))]),
                        modifiers: opt,
                        config: cfg
                    ),
                    []
                )
                // Small move 0.01 (< minStrokeTravel 0.05) then replacement touch lift -> rejected, no strokeCompleted
                _ = engine.handle(
                    frame: TouchFrame(timestamp: 6.04, touches: [Touch(id: 7, position: Point2D(x: 0.51, y: 0.50))]),
                    modifiers: opt,
                    config: cfg
                )
                try expectEqual(
                    engine.handle(frame: TouchFrame(timestamp: 6.06, touches: [Touch(id: 8, position: c0)]), modifiers: opt, config: cfg),
                    [.interactionEnded]
                )
                _ = engine.handle(frame: TouchFrame(timestamp: 6.08, touches: []), modifiers: opt, config: cfg)

                // Center stroke 2-finger cancel
                _ = engine.handle(frame: TouchFrame(timestamp: 6.1, touches: [Touch(id: 9, position: c0)]), modifiers: opt, config: cfg)
                try expectEqual(
                    engine.handle(
                        frame: TouchFrame(
                            timestamp: 6.12,
                            touches: [Touch(id: 9, position: c0), Touch(id: 10, position: Point2D(x: 0.6, y: 0.6))]
                        ),
                        modifiers: opt,
                        config: cfg
                    ),
                    [.interactionEnded]
                )
            },
        ])
    }

    // MARK: 4. Real POSIX LocalFileSystem Tests in /tmp/magictrack-tmp

    private static func makeIsolatedTempDir() throws -> URL {
        let base = URL(fileURLWithPath: "/tmp/magictrack-tmp", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let dir = base.appendingPathComponent("core-fs-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func posixMode(at url: URL) throws -> Int {
        var st = stat()
        guard lstat(url.path, &st) == 0 else {
            throw AssertionFailure("lstat failed at \(url.path)")
        }
        return Int(st.st_mode & 0o777)
    }

    private static func localFileSystemSuite() -> TestSuite {
        TestSuite("CoreCoverage.LocalFileSystemPOSIX", cases: [
            TestCase("defaultConfigDirectoryURLAndErrorDescriptions") {
                let defaultURL = LocalFileSystem.defaultConfigDirectoryURL
                try expectEqual(defaultURL.lastPathComponent, "MagicTrack")
                try expectEqual(defaultURL.deletingLastPathComponent().lastPathComponent, "Application Support")

                let defaultFS = LocalFileSystem()
                try expectEqual(defaultFS.directoryURL, defaultURL)

                let defaultLoadRes = ConfigLoadResult(config: .defaultConfig())
                try expectEqual(defaultLoadRes.recoveredFromCorruption, false)
                try expectNil(defaultLoadRes.backupURL)
                try expectNil(defaultLoadRes.warning)
                try expectEqual(defaultLoadRes.loadedFromDisk, false)

                let errors: [ConfigStoreError] = [
                    .symlinkNotAllowed(path: "/tmp/sym"),
                    .fileTooLarge(bytes: 2_000_000, maxBytes: 1_048_576),
                    .notARegularFile(path: "/tmp/dir"),
                    .notADirectory(path: "/tmp/file"),
                    .permissionVerificationFailed(path: "/tmp/p", expected: 0o600, actual: 0o644),
                    .ioFailed(operation: "open", path: "/tmp/missing", detail: "No such file"),
                ]
                for err in errors {
                    try expect(!err.description.isEmpty)
                }
                try expect(
                    ConfigStoreError.permissionVerificationFailed(path: "/x", expected: 0o700, actual: 0o755)
                        .description.contains("0o700")
                )
            },

            TestCase("directoryCreationAtomicWriteMultiChunkReadPermissionsAndOverwrite") {
                let root = try makeIsolatedTempDir()
                defer { try? FileManager.default.removeItem(at: root) }

                let targetDir = root.appendingPathComponent("nested/MagicTrack", isDirectory: true)
                let fs = LocalFileSystem(directoryURL: targetDir)

                // Create directory with 0o700
                try fs.createDirectoryWithPermissions(at: targetDir, permissions: 0o700)
                try expect(fs.fileExists(at: targetDir))
                try expect(!fs.isSymlink(at: targetDir))
                try expectEqual(try posixMode(at: targetDir), 0o700)

                // Loosen directory to 0o755 and verify createDirectoryWithPermissions re-tightens existing directory to 0o700
                try expectEqual(chmod(targetDir.path, 0o755), 0)
                try fs.createDirectoryWithPermissions(at: targetDir, permissions: 0o700)
                try expectEqual(try posixMode(at: targetDir), 0o700)

                // Write multi-chunk (>65,536 bytes) payload atomically with 0o600
                let fileURL = targetDir.appendingPathComponent("config.json", isDirectory: false)
                let largePayload = Data((0..<150_000).map { UInt8($0 & 0xFF) })
                try fs.writeAtomicData(largePayload, to: fileURL, permissions: 0o600)
                try expect(fs.fileExists(at: fileURL))
                try expectEqual(try posixMode(at: fileURL), 0o600)
                try expectEqual(try fs.fileSize(at: fileURL), 150_000)
                try expectEqual(try fs.readData(at: fileURL), largePayload)

                // Overwrite existing regular file atomically (exercises existing S_IFREG check) and test empty Data()
                let emptyPayload = Data()
                try fs.writeAtomicData(emptyPayload, to: fileURL, permissions: 0o600)
                try expectEqual(try fs.fileSize(at: fileURL), 0)
                try expectEqual(try fs.readData(at: fileURL), emptyPayload)

                // setPermissions changes mode cleanly
                try fs.setPermissions(0o644, at: fileURL)
                try expectEqual(try posixMode(at: fileURL), 0o644)
                try fs.setPermissions(0o600, at: fileURL)
                try expectEqual(try posixMode(at: fileURL), 0o600)

                // moveItem moves regular file and refuses existing destination
                let movedURL = targetDir.appendingPathComponent("config.corrupt-test.json", isDirectory: false)
                try fs.moveItem(at: fileURL, to: movedURL)
                try expect(!fs.fileExists(at: fileURL))
                try expect(fs.fileExists(at: movedURL))

                // Create another file and try moving onto already-existing movedURL
                let secondURL = targetDir.appendingPathComponent("second.json", isDirectory: false)
                try fs.writeAtomicData(Data("hi".utf8), to: secondURL, permissions: 0o600)
                try expectThrows(ConfigStoreError.self) {
                    try fs.moveItem(at: secondURL, to: movedURL)
                }
            },

            TestCase("symlinkRefusalOnFilesDirectoriesAndParentsPlusPosixErrors") {
                let root = try makeIsolatedTempDir()
                defer { try? FileManager.default.removeItem(at: root) }

                let realDir = root.appendingPathComponent("realDir", isDirectory: true)
                let fs = LocalFileSystem(directoryURL: realDir)
                try fs.createDirectoryWithPermissions(at: realDir, permissions: 0o700)

                let realFile = realDir.appendingPathComponent("real.json", isDirectory: false)
                try fs.writeAtomicData(Data("{\"ok\":true}".utf8), to: realFile, permissions: 0o600)

                let fileSymlink = realDir.appendingPathComponent("link.json", isDirectory: false)
                try expectEqual(symlink(realFile.path, fileSymlink.path), 0)
                try expect(fs.isSymlink(at: fileSymlink))

                let dirSymlink = root.appendingPathComponent("linkDir", isDirectory: true)
                try expectEqual(symlink(realDir.path, dirSymlink.path), 0)
                try expect(fs.isSymlink(at: dirSymlink))

                // Missing path checks
                let missingFile = realDir.appendingPathComponent("missing.json", isDirectory: false)
                try expect(!fs.isSymlink(at: missingFile))
                try expect(!fs.fileExists(at: missingFile))
                try expectThrows(ConfigStoreError.self) { _ = try fs.fileSize(at: missingFile) }
                try expectThrows(ConfigStoreError.self) { _ = try fs.readData(at: missingFile) }
                try expectThrows(ConfigStoreError.self) { try fs.setPermissions(0o600, at: missingFile) }
                try expectThrows(ConfigStoreError.self) {
                    try fs.moveItem(at: missingFile, to: realDir.appendingPathComponent("dst.json"))
                }
                // Move to non-existent destination parent directory fails rename
                let noSuchSubdirDst = realDir.appendingPathComponent("no-subdir/dst.json", isDirectory: false)
                try expectThrows(ConfigStoreError.self) {
                    try fs.moveItem(at: realFile, to: noSuchSubdirDst)
                }

                // Symlink refusal across every operation on fileSymlink
                try expectThrows(ConfigStoreError.self) { _ = try fs.fileSize(at: fileSymlink) }
                try expectThrows(ConfigStoreError.self) { _ = try fs.readData(at: fileSymlink) }
                try expectThrows(ConfigStoreError.self) { try fs.writeAtomicData(Data("x".utf8), to: fileSymlink, permissions: 0o600) }
                try expectThrows(ConfigStoreError.self) { try fs.setPermissions(0o600, at: fileSymlink) }
                try expectThrows(ConfigStoreError.self) {
                    try fs.moveItem(at: fileSymlink, to: realDir.appendingPathComponent("moved-sym.json"))
                }
                try expectThrows(ConfigStoreError.self) {
                    try fs.createDirectoryWithPermissions(at: dirSymlink, permissions: 0o700)
                }

                // Parent-is-a-symlink refusal (accessing child through dirSymlink)
                let childViaDirSymlink = dirSymlink.appendingPathComponent("real.json", isDirectory: false)
                try expectThrows(ConfigStoreError.self) { _ = try fs.fileSize(at: childViaDirSymlink) }
                try expectThrows(ConfigStoreError.self) { _ = try fs.readData(at: childViaDirSymlink) }
                try expectThrows(ConfigStoreError.self) {
                    try fs.writeAtomicData(Data("x".utf8), to: childViaDirSymlink, permissions: 0o600)
                }
                try expectThrows(ConfigStoreError.self) {
                    try fs.moveItem(at: childViaDirSymlink, to: realDir.appendingPathComponent("out.json"))
                }

                // Non-regular file / non-directory type mismatches
                try expectThrows(ConfigStoreError.self) { _ = try fs.fileSize(at: realDir) }
                try expectThrows(ConfigStoreError.self) { _ = try fs.readData(at: realDir) }
                try expectThrows(ConfigStoreError.self) { try fs.writeAtomicData(Data("x".utf8), to: realDir, permissions: 0o600) }
                try expectThrows(ConfigStoreError.self) { try fs.createDirectoryWithPermissions(at: realFile, permissions: 0o700) }
                // Parent is a regular file instead of directory
                let childUnderRegularFile = realFile.appendingPathComponent("impossible.json", isDirectory: false)
                try expectThrows(ConfigStoreError.self) {
                    try fs.writeAtomicData(Data("x".utf8), to: childUnderRegularFile, permissions: 0o600)
                }

                // Read-only directory refuses temp-file creation in writeAtomicData
                let readOnlyDir = root.appendingPathComponent("readonly", isDirectory: true)
                try fs.createDirectoryWithPermissions(at: readOnlyDir, permissions: 0o700)
                try expectEqual(chmod(readOnlyDir.path, 0o500), 0)
                defer { _ = chmod(readOnlyDir.path, 0o700) }
                try expectThrows(ConfigStoreError.self) {
                    try fs.writeAtomicData(
                        Data("x".utf8),
                        to: readOnlyDir.appendingPathComponent("blocked.json"),
                        permissions: 0o600
                    )
                }

                // User-immutable file refuses chmod in setPermissions and atomic rename overwrite in writeAtomicData
                let immutableFile = realDir.appendingPathComponent("immutable.json", isDirectory: false)
                try fs.writeAtomicData(Data("locked".utf8), to: immutableFile, permissions: 0o600)
                if chflags(immutableFile.path, UInt32(UF_IMMUTABLE)) == 0 {
                    defer { _ = chflags(immutableFile.path, 0) }
                    try expectThrows(ConfigStoreError.self) {
                        try fs.setPermissions(0o644, at: immutableFile)
                    }
                    try expectThrows(ConfigStoreError.self) {
                        try fs.writeAtomicData(Data("overwrite".utf8), to: immutableFile, permissions: 0o600)
                    }
                }
            },

            TestCase("realConfigStoreEndToEndRoundTripCorruptionAndSymlinkQuarantine") {
                let root = try makeIsolatedTempDir()
                defer { try? FileManager.default.removeItem(at: root) }

                let dir = root.appendingPathComponent("MagicTrack", isDirectory: true)
                let fs = LocalFileSystem(directoryURL: dir)
                let fixedDate = Date(timeIntervalSince1970: 1_735_000_000)
                let store = ConfigStore(fileSystem: fs, dateProvider: { fixedDate })

                try expect(store.currentTimestamp() > 0)

                // Default fileSystem/clock/dateProvider initializer coverage (scoped to isolated temp dir)
                let defaultClockStore = ConfigStore(configDirectoryURL: dir)
                try expectEqual(defaultClockStore.configDirectoryURL, dir)

                // Save and reload custom config on real POSIX disk
                var custom = MagicTrackConfig.defaultConfig()
                custom.zones.buttonCount = 5
                custom.general.launchAtLogin = true
                try store.save(custom)

                try expectEqual(try posixMode(at: dir), 0o700)
                try expectEqual(try posixMode(at: store.configFileURL), 0o600)

                let loaded = try store.load()
                try expectEqual(loaded.config, custom)
                try expectEqual(loaded.loadedFromDisk, true)
                try expectEqual(loaded.recoveredFromCorruption, false)

                // Corrupt config #1 -> quarantined to config.corrupt-<stamp>.json
                try fs.writeAtomicData(Data("{corrupt-json".utf8), to: store.configFileURL, permissions: 0o600)
                let rec1 = try store.load()
                try expectEqual(rec1.recoveredFromCorruption, true)
                let b1 = try expectNotNil(rec1.backupURL)
                try expect(fs.fileExists(at: b1))

                // Corrupt config #2 at same timestamp -> quarantined to config.corrupt-<stamp>-1.json
                try fs.writeAtomicData(Data("{\"schemaVersion\":999}".utf8), to: store.configFileURL, permissions: 0o600)
                let rec2 = try store.load()
                try expectEqual(rec2.recoveredFromCorruption, true)
                let b2 = try expectNotNil(rec2.backupURL)
                try expect(b2.lastPathComponent.hasSuffix("-1.json"))
                try expect(fs.fileExists(at: b2))

                // Replace config.json with a symlink -> load() throws .symlinkNotAllowed, loadOrDefault() warns & returns defaults
                try expectEqual(symlink(b1.path, store.configFileURL.path), 0)
                try expectThrows(ConfigStoreError.self) {
                    _ = try store.load()
                }
                let fallback = store.loadOrDefault()
                try expectEqual(fallback.config, .defaultConfig())
                _ = try expectNotNil(fallback.warning)
            },
        ])
    }

    // MARK: 5. ConfigStore Defensive Fault-Injection Branches

    private static func configStoreEdgeSuite() -> TestSuite {
        TestSuite("CoreCoverage.ConfigStoreFaultBranches", cases: [
            TestCase("fileSizeAndReadDataFaultsAndSymlinkRethrows") {
                // 1. fileSize throws .notARegularFile -> recovers corrupt file
                do {
                    let fs = FaultInjectingFileSystem()
                    fs.fileSizeError = ConfigStoreError.notARegularFile(path: "/tmp/cfg")
                    let store = ConfigStore(fileSystem: fs)
                    let res = try store.load()
                    try expect(res.recoveredFromCorruption)
                    _ = try expectNotNil(res.backupURL)
                }

                // 2. fileSize throws .symlinkNotAllowed -> rethrows even without SymlinkCheckingFileSystem
                do {
                    let fs = FaultInjectingFileSystem()
                    fs.fileSizeError = ConfigStoreError.symlinkNotAllowed(path: "/tmp/cfg")
                    let store = ConfigStore(fileSystem: fs)
                    try expectThrows(ConfigStoreError.self) { _ = try store.load() }
                }

                // 3. fileSize throws non-ConfigStoreError -> recovers corrupt file
                do {
                    let fs = FaultInjectingFileSystem()
                    fs.fileSizeError = DummyForeignError(detail: "disk hiccup")
                    let store = ConfigStore(fileSystem: fs)
                    let res = try store.load()
                    try expect(res.recoveredFromCorruption)
                }

                // 4. readData throws .ioFailed -> recovers corrupt file
                do {
                    let fs = FaultInjectingFileSystem()
                    fs.readDataError = ConfigStoreError.ioFailed(operation: "read", path: "/tmp/cfg", detail: "EIO")
                    let store = ConfigStore(fileSystem: fs)
                    let res = try store.load()
                    try expect(res.recoveredFromCorruption)
                }

                // 5. readData throws .symlinkNotAllowed -> rethrows
                do {
                    let fs = FaultInjectingFileSystem()
                    fs.readDataError = ConfigStoreError.symlinkNotAllowed(path: "/tmp/cfg")
                    let store = ConfigStore(fileSystem: fs)
                    try expectThrows(ConfigStoreError.self) { _ = try store.load() }
                }

                // 6. readData throws non-ConfigStoreError -> recovers corrupt file
                do {
                    let fs = FaultInjectingFileSystem()
                    fs.readDataError = DummyForeignError(detail: "foreign read failure")
                    let store = ConfigStore(fileSystem: fs)
                    let res = try store.load()
                    try expect(res.recoveredFromCorruption)
                }

                // 7. File grew past 1 MB between fileSize check and readData
                do {
                    let fs = FaultInjectingFileSystem()
                    fs.reportedSize = 512
                    fs.dataToRead = Data(count: Int(ConfigStore.maxConfigFileBytes) + 1)
                    let store = ConfigStore(fileSystem: fs)
                    let res = try store.load()
                    try expect(res.recoveredFromCorruption)
                    try expect(res.warning?.contains("exceeds") == true)
                }
            },

            TestCase("backupMoveFailuresAndOversizedValidSave") {
                // 1. moveItem throws ConfigStoreError.ioFailed during recovery -> returns defaults with nil backupURL
                do {
                    let fs = FaultInjectingFileSystem()
                    fs.dataToRead = Data("not-json".utf8)
                    fs.moveItemError = ConfigStoreError.ioFailed(operation: "rename", path: "/tmp/b", detail: "ENOSPC")
                    let store = ConfigStore(fileSystem: fs)
                    let res = try store.load()
                    try expect(res.recoveredFromCorruption)
                    try expectNil(res.backupURL)
                    try expect(res.warning?.contains("Backup failed") == true)
                }

                // 2. moveItem throws ConfigStoreError.symlinkNotAllowed -> rethrows
                do {
                    let fs = FaultInjectingFileSystem()
                    fs.dataToRead = Data("not-json".utf8)
                    fs.moveItemError = ConfigStoreError.symlinkNotAllowed(path: "/tmp/sym")
                    let store = ConfigStore(fileSystem: fs)
                    try expectThrows(ConfigStoreError.self) { _ = try store.load() }
                }

                // 3. moveItem throws generic Error during recovery -> returns defaults with nil backupURL
                do {
                    let fs = FaultInjectingFileSystem()
                    fs.dataToRead = Data("not-json".utf8)
                    fs.moveItemError = DummyForeignError(detail: "foreign move error")
                    let store = ConfigStore(fileSystem: fs)
                    let res = try store.load()
                    try expect(res.recoveredFromCorruption)
                    try expectNil(res.backupURL)
                }

                // 4. Exhausted backup filename attempts (all 10,000 backup names already occupied) throws ioFailed
                do {
                    let fs = FaultInjectingFileSystem()
                    fs.dataToRead = Data("not-json".utf8)
                    fs.allBackupsExist = true
                    let store = ConfigStore(fileSystem: fs)
                    try expectThrows(ConfigStoreError.self) {
                        _ = try store.load()
                    }
                }

                // 5. Valid config whose pretty-printed JSON exceeds 1 MB triggers ConfigStoreError.fileTooLarge on save()
                var hugeConfig = MagicTrackConfig.defaultConfig()
                let denseSample = (0..<256).map { i in
                    Point2D(
                        x: -0.123456789012345 + Double(i) * 0.001111111111111,
                        y: -0.213456789012345 + Double(i) * 0.001333333333333
                    )
                }
                // 16 gestures * 4 samples * 256 points = 16,384 points (<= maxTotalCustomPoints)
                hugeConfig.gestures.customGestures = (0..<16).map { gIdx in
                    CustomGestureConfig(
                        name: "Gesture-\(gIdx)",
                        samples: [denseSample, denseSample, denseSample, denseSample],
                        action: .none
                    )
                }
                let fs = FaultInjectingFileSystem()
                let store = ConfigStore(fileSystem: fs)
                try expectThrows(ConfigStoreError.self) {
                    try store.save(hugeConfig)
                }
            },
        ])
    }
}
