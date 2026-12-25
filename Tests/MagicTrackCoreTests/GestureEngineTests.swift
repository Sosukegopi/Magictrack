import Foundation
import MagicTrackCore
import MagicTrackTestKit

public enum GestureEngineTests {
    public static func suites() -> [TestSuite] {
        [
            activationAndCancellationSuite(),
            slidersSuite(),
            buttonsAndCornersSuite(),
            centerStrokeAndInvariantsSuite(),
        ]
    }

    private static func touch(
        id: Int = 1,
        x: Double,
        y: Double,
        pressure: Double = 0.25,
        state: TouchState = .touching
    ) -> Touch {
        Touch(id: id, position: Point2D(x: x, y: y), pressure: pressure, size: 0.8, state: state)
    }

    private static func frame(_ t: Double, _ touches: [Touch]) -> TouchFrame {
        TouchFrame(timestamp: t, deviceId: 1, touches: touches)
    }

    private static func assertPairedInteractions(_ events: [EngineEvent], file: String = #filePath, line: UInt = #line) throws {
        var depth = 0
        for event in events {
            switch event {
            case .interactionBegan:
                depth += 1
                try expectEqual(depth, 1, "Nested interactionBegan detected", file: file, line: line)
            case .interactionEnded:
                depth -= 1
                try expectEqual(depth, 0, "Unmatched interactionEnded detected", file: file, line: line)
            default:
                break
            }
        }
        try expectEqual(depth, 0, "Unclosed interactionBegan at end of stream", file: file, line: line)
    }

    static func activationAndCancellationSuite() -> TestSuite {
        TestSuite("GestureEngine.Activation", cases: [
            TestCase("noModifierProducesZeroEvents") {
                let engine = GestureEngine()
                let config = MagicTrackConfig.defaultConfig()
                try expectEqual(engine.handle(frame: frame(1.0, [touch(x: 0.05, y: 0.5, state: .making)]), modifiers: .none, config: config), [])
                try expectEqual(engine.handle(frame: frame(1.05, [touch(x: 0.05, y: 0.7)]), modifiers: .none, config: config), [])
                try expectEqual(engine.handle(frame: frame(1.10, []), modifiers: .none, config: config), [])
                try expect(!engine.isInteractionActive)
            },
            TestCase("extraModifierDoesNotActivateExactMatch") {
                let engine = GestureEngine()
                let config = MagicTrackConfig.defaultConfig() // requires [.option]
                let held: ModifierCombination = [.option, .command]
                try expectEqual(engine.handle(frame: frame(1.0, [touch(x: 0.45, y: 0.90, state: .making)]), modifiers: held, config: config), [])
                try expect(!engine.isInteractionActive)
            },
            TestCase("midGestureModifierReleaseCancelsWithoutTriggeringAction") {
                let engine = GestureEngine()
                let config = MagicTrackConfig.defaultConfig()
                let mod: ModifierCombination = [.option]

                var all: [EngineEvent] = []
                all += engine.handle(frame: frame(1.0, [touch(x: 0.45, y: 0.90, state: .making)]), modifiers: mod, config: config)
                try expect(engine.isInteractionActive)
                // Release modifier before lifting finger
                all += engine.handle(frame: frame(1.05, [touch(x: 0.45, y: 0.90)]), modifiers: .none, config: config)
                try expect(!engine.isInteractionActive)
                // Lift finger with modifier still released
                all += engine.handle(frame: frame(1.10, []), modifiers: .none, config: config)

                try expectEqual(all, [.interactionBegan(.topButton(2)), .interactionEnded])
                try assertPairedInteractions(all)
            },
            TestCase("disablingConfigMidGestureCancelsCleanly") {
                let engine = GestureEngine()
                var config = MagicTrackConfig.defaultConfig()
                let mod: ModifierCombination = [.option]

                let e1 = engine.handle(frame: frame(1.0, [touch(x: 0.05, y: 0.5, state: .making)]), modifiers: mod, config: config)
                try expectEqual(e1, [.interactionBegan(.leftEdge)])

                config.general.enabled = false
                let e2 = engine.handle(frame: frame(1.02, [touch(x: 0.05, y: 0.6)]), modifiers: mod, config: config)
                try expectEqual(e2, [.interactionEnded])
                try expect(!engine.isInteractionActive)
            },
            TestCase("resetClearsActiveState") {
                let engine = GestureEngine()
                let config = MagicTrackConfig.defaultConfig()
                _ = engine.handle(frame: frame(1.0, [touch(x: 0.05, y: 0.5, state: .making)]), modifiers: [.option], config: config)
                try expect(engine.isInteractionActive)
                engine.reset()
                try expect(!engine.isInteractionActive)
            },
        ])
    }

    static func slidersSuite() -> TestSuite {
        TestSuite("GestureEngine.Sliders", cases: [
            TestCase("leftAndRightOneFingerSlidePositiveUpNegativeDown") {
                let engine = GestureEngine()
                let config = MagicTrackConfig.defaultConfig()
                let mod: ModifierCombination = [.option]

                var leftEvents: [EngineEvent] = []
                leftEvents += engine.handle(frame: frame(1.0, [touch(x: 0.05, y: 0.30, state: .making)]), modifiers: mod, config: config)
                leftEvents += engine.handle(frame: frame(1.02, [touch(x: 0.05, y: 0.50)]), modifiers: mod, config: config)
                leftEvents += engine.handle(frame: frame(1.04, [touch(x: 0.05, y: 0.40)]), modifiers: mod, config: config)
                leftEvents += engine.handle(frame: frame(1.06, []), modifiers: mod, config: config)

                try expectEqual(leftEvents.count, 4)
                try expectEqual(leftEvents[0], .interactionBegan(.leftEdge))
                if case .sliderDelta(.left, let d1) = leftEvents[1] {
                    try expectApproxEqual(d1, 0.20, accuracy: 1e-6)
                } else { try fail("Expected left sliderDelta +0.20") }
                if case .sliderDelta(.left, let d2) = leftEvents[2] {
                    try expectApproxEqual(d2, -0.10, accuracy: 1e-6)
                } else { try fail("Expected left sliderDelta -0.10") }
                try expectEqual(leftEvents[3], .interactionEnded)

                var rightEvents: [EngineEvent] = []
                rightEvents += engine.handle(frame: frame(2.0, [touch(id: 2, x: 0.95, y: 0.40, state: .making)]), modifiers: mod, config: config)
                rightEvents += engine.handle(frame: frame(2.02, [touch(id: 2, x: 0.95, y: 0.55)]), modifiers: mod, config: config)
                rightEvents += engine.handle(frame: frame(2.04, []), modifiers: mod, config: config)

                try expectEqual(rightEvents[0], .interactionBegan(.rightEdge))
                if case .sliderDelta(.right, let dr) = rightEvents[1] {
                    try expectApproxEqual(dr, 0.15, accuracy: 1e-6)
                } else { try fail("Expected right sliderDelta +0.15") }
                try expectEqual(rightEvents[2], .interactionEnded)
            },
            TestCase("twoFingerSlideIndependentFromOneFingerAndSmoothTransitions") {
                let engine = GestureEngine()
                let config = MagicTrackConfig.defaultConfig()
                let mod: ModifierCombination = [.option]

                var events: [EngineEvent] = []
                // Start directly with 2 fingers on left edge
                events += engine.handle(
                    frame: frame(1.0, [touch(id: 1, x: 0.04, y: 0.30, state: .making), touch(id: 2, x: 0.08, y: 0.40, state: .making)]),
                    modifiers: mod,
                    config: config
                )
                events += engine.handle(
                    frame: frame(1.02, [touch(id: 1, x: 0.04, y: 0.45), touch(id: 2, x: 0.08, y: 0.55)]),
                    modifiers: mod,
                    config: config
                )
                // Lift 1 finger -> drops to 1-finger mode without delta spike
                events += engine.handle(
                    frame: frame(1.04, [touch(id: 1, x: 0.04, y: 0.45)]),
                    modifiers: mod,
                    config: config
                )
                events += engine.handle(
                    frame: frame(1.06, [touch(id: 1, x: 0.04, y: 0.50)]),
                    modifiers: mod,
                    config: config
                )
                events += engine.handle(frame: frame(1.08, []), modifiers: mod, config: config)

                try expectEqual(events[0], .interactionBegan(.leftEdge))
                if case .twoFingerSlide(.left, let d) = events[1] {
                    try expectApproxEqual(d, 0.15, accuracy: 1e-6)
                } else { try fail("Expected twoFingerSlide +0.15, got \(events)") }
                if case .sliderDelta(.left, let d) = events[2] {
                    try expectApproxEqual(d, 0.05, accuracy: 1e-6)
                } else { try fail("Expected sliderDelta +0.05 after 2->1 transition, got \(events)") }
                try expectEqual(events[3], .interactionEnded)
                try assertPairedInteractions(events)
            },
            TestCase("disabledSlidersSuppressEdgeEvents") {
                let engine = GestureEngine()
                var config = MagicTrackConfig.defaultConfig()
                config.sliders.brightnessEnabled = false
                config.sliders.keyboardBacklightEnabled = false
                let mod: ModifierCombination = [.option]

                let e1 = engine.handle(frame: frame(1.0, [touch(x: 0.05, y: 0.40, state: .making)]), modifiers: mod, config: config)
                let e2 = engine.handle(frame: frame(1.02, [touch(x: 0.05, y: 0.60)]), modifiers: mod, config: config)
                let e3 = engine.handle(frame: frame(1.04, []), modifiers: mod, config: config)
                try expectEqual(e1 + e2 + e3, [])
            },
        ])
    }

    static func buttonsAndCornersSuite() -> TestSuite {
        TestSuite("GestureEngine.ButtonsAndCorners", cases: [
            TestCase("topButtonQuickTapAndSlowHoldAndDriftRejection") {
                let engine = GestureEngine()
                let config = MagicTrackConfig.defaultConfig()
                let mod: ModifierCombination = [.option]

                // Quick tap on button 2
                var e1: [EngineEvent] = []
                e1 += engine.handle(frame: frame(1.0, [touch(id: 1, x: 0.44, y: 0.90, state: .making)]), modifiers: mod, config: config)
                e1 += engine.handle(frame: frame(1.10, []), modifiers: mod, config: config)
                try expectEqual(e1, [.interactionBegan(.topButton(2)), .buttonTap(index: 2), .interactionEnded])

                // Slow hold (> tapMaxDuration 0.28s) -> no tap
                var e2: [EngineEvent] = []
                e2 += engine.handle(frame: frame(2.0, [touch(id: 2, x: 0.44, y: 0.90, state: .making)]), modifiers: mod, config: config)
                e2 += engine.handle(frame: frame(2.40, []), modifiers: mod, config: config)
                try expectEqual(e2, [.interactionBegan(.topButton(2)), .interactionEnded])

                // Excess drift (> tapMaxMovement 0.04) -> no tap
                var e3: [EngineEvent] = []
                e3 += engine.handle(frame: frame(3.0, [touch(id: 3, x: 0.44, y: 0.90, state: .making)]), modifiers: mod, config: config)
                e3 += engine.handle(frame: frame(3.05, [touch(id: 3, x: 0.52, y: 0.90)]), modifiers: mod, config: config)
                e3 += engine.handle(frame: frame(3.10, []), modifiers: mod, config: config)
                try expectEqual(e3, [.interactionBegan(.topButton(2)), .interactionEnded])
            },
            TestCase("topButtonForcePressFiresOnceAndSuppressesRegularTap") {
                let engine = GestureEngine()
                let config = MagicTrackConfig.defaultConfig() // threshold 0.75
                let mod: ModifierCombination = [.option]

                var events: [EngineEvent] = []
                events += engine.handle(frame: frame(1.00, [touch(id: 1, x: 0.20, y: 0.90, pressure: 0.30, state: .making)]), modifiers: mod, config: config)
                events += engine.handle(frame: frame(1.04, [touch(id: 1, x: 0.20, y: 0.90, pressure: 0.80)]), modifiers: mod, config: config)
                events += engine.handle(frame: frame(1.08, [touch(id: 1, x: 0.20, y: 0.90, pressure: 0.95)]), modifiers: mod, config: config)
                events += engine.handle(frame: frame(1.12, []), modifiers: mod, config: config)

                try expectEqual(events, [
                    .interactionBegan(.topButton(0)),
                    .buttonForcePress(index: 0),
                    .interactionEnded,
                ])
            },
            TestCase("allFourCornersTapAndRejectSlowHold") {
                let engine = GestureEngine()
                let config = MagicTrackConfig.defaultConfig()
                let mod: ModifierCombination = [.option]
                let layout = ZoneLayout(config: config.zones)

                var t = 1.0
                for corner in CornerPosition.allCases {
                    let pt = layout.cornerRect(for: corner).center
                    var events: [EngineEvent] = []
                    events += engine.handle(frame: frame(t, [touch(id: 1, x: pt.x, y: pt.y, state: .making)]), modifiers: mod, config: config)
                    events += engine.handle(frame: frame(t + 0.08, []), modifiers: mod, config: config)
                    try expectEqual(events, [.interactionBegan(.corner(corner)), .cornerTap(corner), .interactionEnded])
                    t += 1.0
                }

                // Slow hold in bottomLeft -> no cornerTap
                let bl = layout.cornerRect(for: .bottomLeft).center
                var slow: [EngineEvent] = []
                slow += engine.handle(frame: frame(10.0, [touch(id: 9, x: bl.x, y: bl.y, state: .making)]), modifiers: mod, config: config)
                slow += engine.handle(frame: frame(10.50, []), modifiers: mod, config: config)
                try expectEqual(slow, [.interactionBegan(.corner(.bottomLeft)), .interactionEnded])
            },
        ])
    }

    static func centerStrokeAndInvariantsSuite() -> TestSuite {
        TestSuite("GestureEngine.CenterStrokeAndInvariants", cases: [
            TestCase("centerDrawEmitsStrokeAndIgnoresTinyTap") {
                let engine = GestureEngine()
                let config = MagicTrackConfig.defaultConfig()
                let mod: ModifierCombination = [.option]

                // Tiny tap in center -> no strokeCompleted
                var tiny: [EngineEvent] = []
                tiny += engine.handle(frame: frame(1.0, [touch(id: 1, x: 0.50, y: 0.50, state: .making)]), modifiers: mod, config: config)
                tiny += engine.handle(frame: frame(1.02, [touch(id: 1, x: 0.505, y: 0.505)]), modifiers: mod, config: config)
                tiny += engine.handle(frame: frame(1.05, []), modifiers: mod, config: config)
                try expectEqual(tiny, [.interactionBegan(.center), .interactionEnded])

                // Real stroke in center -> strokeCompleted
                var draw: [EngineEvent] = []
                draw += engine.handle(frame: frame(2.00, [touch(id: 2, x: 0.30, y: 0.70, state: .making)]), modifiers: mod, config: config)
                draw += engine.handle(frame: frame(2.02, [touch(id: 2, x: 0.30, y: 0.30)]), modifiers: mod, config: config)
                draw += engine.handle(frame: frame(2.04, [touch(id: 2, x: 0.70, y: 0.30)]), modifiers: mod, config: config)
                draw += engine.handle(frame: frame(2.06, []), modifiers: mod, config: config)

                try expectEqual(draw.count, 3)
                try expectEqual(draw[0], .interactionBegan(.center))
                if case .strokeCompleted(let pts) = draw[1] {
                    try expectEqual(pts.count, 3)
                } else { try fail("Expected strokeCompleted") }
                try expectEqual(draw[2], .interactionEnded)
            },
            TestCase("secondFingerCancelsCenterAndButtonCleanly") {
                let engine = GestureEngine()
                let config = MagicTrackConfig.defaultConfig()
                let mod: ModifierCombination = [.option]

                var events: [EngineEvent] = []
                events += engine.handle(frame: frame(1.0, [touch(id: 1, x: 0.50, y: 0.50, state: .making)]), modifiers: mod, config: config)
                events += engine.handle(frame: frame(1.02, [touch(id: 1, x: 0.50, y: 0.60)]), modifiers: mod, config: config)
                // 2nd finger lands -> cancels stroke immediately with interactionEnded
                events += engine.handle(
                    frame: frame(1.04, [touch(id: 1, x: 0.50, y: 0.60), touch(id: 2, x: 0.60, y: 0.60, state: .making)]),
                    modifiers: mod,
                    config: config
                )
                events += engine.handle(frame: frame(1.06, []), modifiers: mod, config: config)

                try expectEqual(events, [.interactionBegan(.center), .interactionEnded])
                try assertPairedInteractions(events)
            },
            TestCase("centerDisabledEmitsNothing") {
                let engine = GestureEngine()
                var config = MagicTrackConfig.defaultConfig()
                config.gestures.enabled = false
                let mod: ModifierCombination = [.option]

                var events: [EngineEvent] = []
                events += engine.handle(frame: frame(1.0, [touch(id: 1, x: 0.4, y: 0.4, state: .making)]), modifiers: mod, config: config)
                events += engine.handle(frame: frame(1.02, [touch(id: 1, x: 0.7, y: 0.7)]), modifiers: mod, config: config)
                events += engine.handle(frame: frame(1.04, []), modifiers: mod, config: config)
                try expectEqual(events, [])
            },
        ])
    }
}
