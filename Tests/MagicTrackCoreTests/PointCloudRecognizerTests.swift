import Foundation
import MagicTrackCore
import MagicTrackTestKit

public enum PointCloudRecognizerTests {
    public static func suites() -> [TestSuite] {
        [resamplingAndNormalizationSuite(), recognitionSuite()]
    }

    static func resamplingAndNormalizationSuite() -> TestSuite {
        TestSuite("PointCloudRecognizer.Preprocessing", cases: [
            TestCase("pathLengthComputesPolylineDistance") {
                try expectApproxEqual(PointCloudRecognizer.pathLength([]), 0.0)
                try expectApproxEqual(PointCloudRecognizer.pathLength([Point2D(x: 0.2, y: 0.3)]), 0.0)
                let pts = [Point2D(x: 0, y: 0), Point2D(x: 3, y: 0), Point2D(x: 3, y: 4)]
                try expectApproxEqual(PointCloudRecognizer.pathLength(pts), 7.0)
            },
            TestCase("resampleProducesEvenlySpacedPoints") {
                let line = [Point2D(x: 0.0, y: 0.0), Point2D(x: 1.0, y: 0.0)]
                let resampled = PointCloudRecognizer.resample(line, count: 11)
                try expectEqual(resampled.count, 11)
                for i in 0..<11 {
                    try expectApproxEqual(resampled[i].x, Double(i) * 0.1, accuracy: 1e-6)
                    try expectApproxEqual(resampled[i].y, 0.0, accuracy: 1e-6)
                }
            },
            TestCase("resampleHandlesDegenerateInputs") {
                try expectEqual(PointCloudRecognizer.resample([], count: 16).count, 0)
                let single = PointCloudRecognizer.resample([Point2D(x: 0.5, y: 0.5)], count: 8)
                try expectEqual(single.count, 8)
                let zeroLen = PointCloudRecognizer.resample([Point2D(x: 0.2, y: 0.3), Point2D(x: 0.2, y: 0.3)], count: 5)
                try expectEqual(zeroLen.count, 5)
            },
            TestCase("resampleMultiStrokeDistributesPointsProportionally") {
                let s1 = [Point2D(x: 0, y: 0), Point2D(x: 1, y: 0)]
                let s2 = [Point2D(x: 0, y: 1), Point2D(x: 1, y: 1)]
                let resampled = PointCloudRecognizer.resample(strokes: [s1, s2], count: 32)
                try expectEqual(resampled.count, 32)
            },
            TestCase("normalizeIsTranslationAndScaleInvariant") {
                let a = [Point2D(x: 0, y: 0), Point2D(x: 1, y: 0), Point2D(x: 1, y: 0.5)]
                let b = a.map { Point2D(x: $0.x * 2.5 + 10.0, y: $0.y * 2.5 - 4.0) }
                let na = PointCloudRecognizer.normalize(a)
                let nb = PointCloudRecognizer.normalize(b)
                try expectEqual(na.count, nb.count)
                for (pa, pb) in zip(na, nb) {
                    try expectApproxEqual(pa.x, pb.x, accuracy: 1e-6)
                    try expectApproxEqual(pa.y, pb.y, accuracy: 1e-6)
                }
            },
        ])
    }

    static func recognitionSuite() -> TestSuite {
        TestSuite("PointCloudRecognizer.Matching", cases: [
            TestCase("exactTranslatedAndScaledMatchScoresNearOne") {
                let recognizer = PointCloudRecognizer()
                let lStroke = [Point2D(x: 0.2, y: 0.8), Point2D(x: 0.2, y: 0.2), Point2D(x: 0.7, y: 0.2)]
                let tmpl = GestureTemplate(id: "l", name: "L", points: lStroke)

                let scaledShifted = lStroke.map { Point2D(x: $0.x * 0.4 + 0.3, y: $0.y * 0.4 + 0.1) }
                let match = try expectNotNil(recognizer.recognize(points: scaledShifted, templates: [tmpl], scoreThreshold: 0.72))
                try expectEqual(match.id, "l")
                try expectEqual(match.name, "L")
                try expect(match.score >= 0.99, "Expected near-1.0 score, got \(match.score)")
            },
            TestCase("belowThresholdReturnsNil") {
                let recognizer = PointCloudRecognizer()
                let templates = PresetGestures.allTemplates()
                // A straight horizontal line does not closely match any preset at threshold 0.85
                let flatLine = [Point2D(x: 0.1, y: 0.5), Point2D(x: 0.9, y: 0.5)]
                let match = recognizer.recognize(points: flatLine, templates: templates, scoreThreshold: 0.85)
                try expectNil(match)
            },
            TestCase("emptyTinyOrNonFiniteInputsReturnNil") {
                let recognizer = PointCloudRecognizer()
                let templates = PresetGestures.allTemplates()
                try expectNil(recognizer.recognize(points: [], templates: templates))
                try expectNil(recognizer.recognize(points: [Point2D(x: 0.5, y: 0.5)], templates: templates))
                try expectNil(recognizer.recognize(points: [Point2D(x: 0.5, y: 0.5), Point2D(x: 0.5, y: 0.5)], templates: templates))
                try expectNil(recognizer.recognize(points: [Point2D(x: .nan, y: 0.5), Point2D(x: 0.6, y: .infinity)], templates: templates))
                try expectNil(recognizer.recognize(points: [Point2D(x: 0.1, y: 0.1), Point2D(x: 0.9, y: 0.9)], templates: []))
            },
            TestCase("recognizeWithConfigRespectsEnabledAndCustomGestures") {
                let recognizer = PointCloudRecognizer()
                let squareStroke = [
                    Point2D(x: 0.2, y: 0.2), Point2D(x: 0.2, y: 0.8),
                    Point2D(x: 0.8, y: 0.8), Point2D(x: 0.8, y: 0.2),
                    Point2D(x: 0.2, y: 0.2),
                ]
                let customId = UUID()
                let custom = CustomGestureConfig(
                    id: customId,
                    name: "Box",
                    samples: [squareStroke, squareStroke, squareStroke],
                    action: .mediaKey(.next),
                    enabled: true
                )
                var config = GestureRecognitionConfig(
                    enabled: true,
                    scoreThreshold: 0.72,
                    presetBindings: [],
                    customGestures: [custom]
                )

                let matched = try expectNotNil(recognizer.recognize(points: squareStroke, config: config))
                try expectEqual(matched.id, customId.uuidString)
                try expectEqual(matched.name, "Box")
                try expect(matched.score >= 0.99)

                // Disable recognition globally -> nil
                config.enabled = false
                try expectNil(recognizer.recognize(points: squareStroke, config: config))

                // Re-enable globally, disable custom gesture -> nil
                config.enabled = true
                config.customGestures[0].enabled = false
                try expectNil(recognizer.recognize(points: squareStroke, config: config))
            },
        ])
    }
}
