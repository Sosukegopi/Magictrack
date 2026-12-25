import Foundation
import MagicTrackCore
import MagicTrackTestKit

public enum ReplayTests {
    private static var fixturesDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures", isDirectory: true)
    }

    private static func loadFixture(_ filename: String) throws -> [TouchFrame] {
        let url = fixturesDirectory.appendingPathComponent(filename)
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode([TouchFrame].self, from: data)
    }

    private static func replay(
        _ frames: [TouchFrame],
        modifiersForFrame: (Int) -> ModifierCombination = { _ in [.option] },
        config: MagicTrackConfig = MagicTrackConfig.defaultConfig()
    ) throws -> [EngineEvent] {
        let engine = GestureEngine()
        var events: [EngineEvent] = []
        for (idx, frame) in frames.enumerated() {
            events += engine.handle(frame: frame, modifiers: modifiersForFrame(idx), config: config)
        }
        try expect(!engine.isInteractionActive, "Engine should not remain stuck in active interaction after fixture replay")

        var depth = 0
        for event in events {
            switch event {
            case .interactionBegan:
                depth += 1
                try expectEqual(depth, 1)
            case .interactionEnded:
                depth -= 1
                try expectEqual(depth, 0)
            default:
                break
            }
        }
        try expectEqual(depth, 0)
        return events
    }

    public static func suites() -> [TestSuite] {
        [
            TestSuite("ReplayFixtures", cases: [
                TestCase("leftEdgeOneFingerSlide") {
                    let frames = try loadFixture("left_edge_1finger_slide.json")
                    let events = try replay(frames)
                    try expectEqual(events.count, 5)
                    try expectEqual(events[0], .interactionBegan(.leftEdge))
                    if case .sliderDelta(.left, let d1) = events[1] { try expectApproxEqual(d1, 0.15, accuracy: 1e-6) } else { try fail("Bad event 1") }
                    if case .sliderDelta(.left, let d2) = events[2] { try expectApproxEqual(d2, 0.20, accuracy: 1e-6) } else { try fail("Bad event 2") }
                    if case .sliderDelta(.left, let d3) = events[3] { try expectApproxEqual(d3, -0.10, accuracy: 1e-6) } else { try fail("Bad event 3") }
                    try expectEqual(events[4], .interactionEnded)
                },
                TestCase("rightEdgeOneFingerSlide") {
                    let frames = try loadFixture("right_edge_1finger_slide.json")
                    let events = try replay(frames)
                    try expectEqual(events.count, 4)
                    try expectEqual(events[0], .interactionBegan(.rightEdge))
                    if case .sliderDelta(.right, let d1) = events[1] { try expectApproxEqual(d1, -0.20, accuracy: 1e-6) } else { try fail("Bad event 1") }
                    if case .sliderDelta(.right, let d2) = events[2] { try expectApproxEqual(d2, 0.10, accuracy: 1e-6) } else { try fail("Bad event 2") }
                    try expectEqual(events[3], .interactionEnded)
                },
                TestCase("leftEdgeTwoFingerSlide") {
                    let frames = try loadFixture("left_edge_2finger_slide.json")
                    let events = try replay(frames)
                    try expectEqual(events.count, 3)
                    try expectEqual(events[0], .interactionBegan(.leftEdge))
                    if case .twoFingerSlide(.left, let d) = events[1] { try expectApproxEqual(d, 0.20, accuracy: 1e-6) } else { try fail("Bad event 1") }
                    try expectEqual(events[2], .interactionEnded)
                },
                TestCase("rightEdgeTwoFingerSlide") {
                    let frames = try loadFixture("right_edge_2finger_slide.json")
                    let events = try replay(frames)
                    try expectEqual(events.count, 3)
                    try expectEqual(events[0], .interactionBegan(.rightEdge))
                    if case .twoFingerSlide(.right, let d) = events[1] { try expectApproxEqual(d, -0.20, accuracy: 1e-6) } else { try fail("Bad event 1") }
                    try expectEqual(events[2], .interactionEnded)
                },
                TestCase("topButtonTap") {
                    let frames = try loadFixture("top_button_tap.json")
                    let events = try replay(frames)
                    try expectEqual(events, [
                        .interactionBegan(.topButton(2)),
                        .buttonTap(index: 2),
                        .interactionEnded,
                    ])
                },
                TestCase("topButtonForcePress") {
                    let frames = try loadFixture("top_button_force_press.json")
                    let events = try replay(frames)
                    try expectEqual(events, [
                        .interactionBegan(.topButton(0)),
                        .buttonForcePress(index: 0),
                        .interactionEnded,
                    ])
                },
                TestCase("allFourCorners") {
                    let frames = try loadFixture("all_four_corners.json")
                    let events = try replay(frames)
                    try expectEqual(events, [
                        .interactionBegan(.corner(.topLeft)), .cornerTap(.topLeft), .interactionEnded,
                        .interactionBegan(.corner(.topRight)), .cornerTap(.topRight), .interactionEnded,
                        .interactionBegan(.corner(.bottomLeft)), .cornerTap(.bottomLeft), .interactionEnded,
                        .interactionBegan(.corner(.bottomRight)), .cornerTap(.bottomRight), .interactionEnded,
                    ])
                },
                TestCase("centerCircleDrawRecognizedByPointCloudRecognizer") {
                    let frames = try loadFixture("center_circle_draw.json")
                    let events = try replay(frames)
                    try expectEqual(events.count, 3)
                    try expectEqual(events[0], .interactionBegan(.center))
                    try expectEqual(events[2], .interactionEnded)
                    guard case .strokeCompleted(let points) = events[1] else {
                        try fail("Expected strokeCompleted event")
                    }
                    let recognizer = PointCloudRecognizer()
                    let match = try expectNotNil(
                        recognizer.recognize(points: points, templates: PresetGestures.allTemplates(), scoreThreshold: 0.72)
                    )
                    try expectEqual(match.id, "circle")
                    try expect(match.score >= 0.85, "Expected high circle score, got \(match.score)")
                },
                TestCase("midGestureModifierReleaseCancelsWithoutAction") {
                    let frames = try loadFixture("mid_gesture_modifier_release.json")
                    // Modifier held on frames 0..1, released on frame 2..3
                    let events = try replay(frames, modifiersForFrame: { idx in idx < 2 ? [.option] : .none })
                    try expectEqual(events, [
                        .interactionBegan(.topButton(2)),
                        .interactionEnded,
                    ])
                },
                TestCase("multiFingerTransitions") {
                    let frames = try loadFixture("multi_finger_transitions.json")
                    let events = try replay(frames)
                    try expectEqual(events.count, 5)
                    try expectEqual(events[0], .interactionBegan(.leftEdge))
                    if case .sliderDelta(.left, let d1) = events[1] { try expectApproxEqual(d1, 0.10, accuracy: 1e-6) } else { try fail("Expected 1f delta") }
                    if case .twoFingerSlide(.left, let d2) = events[2] { try expectApproxEqual(d2, 0.10, accuracy: 1e-6) } else { try fail("Expected 2f delta") }
                    if case .sliderDelta(.left, let d3) = events[3] { try expectApproxEqual(d3, -0.05, accuracy: 1e-6) } else { try fail("Expected 1f return delta") }
                    try expectEqual(events[4], .interactionEnded)
                },
            ])
        ]
    }
}
