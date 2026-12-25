import Foundation
import MagicTrackCore
import MagicTrackTestKit

public enum PresetGesturesTests {
    public static func suites() -> [TestSuite] {
        [presetCatalogSuite(), recognitionAccuracySuite()]
    }

    /// Deterministic small hand-drawn jitter + scale/offset transform.
    private static func perturb(_ stroke: [Point2D], seed: Int, amplitude: Double = 0.025) -> [Point2D] {
        let dense = PointCloudRecognizer.resample(stroke, count: 40)
        return dense.enumerated().map { idx, pt in
            let phase = Double((idx + 1) * (seed + 7))
            let dx = sin(phase * 1.37) * amplitude
            let dy = cos(phase * 1.91) * amplitude
            return Point2D(x: pt.x * 0.72 + 0.14 + dx, y: pt.y * 0.68 + 0.16 + dy)
        }
    }

    static func presetCatalogSuite() -> TestSuite {
        TestSuite("PresetGestures.Catalog", cases: [
            TestCase("matchesBuiltInPresetIdsExactly") {
                let presets = PresetGestures.allPresets()
                try expectEqual(presets.map(\.id), PresetGestureBinding.builtInPresetIds)
                try expectEqual(presets.count, 12)
            },
            TestCase("lookupByIdWorksAndRejectsUnknown") {
                for id in PresetGestureBinding.builtInPresetIds {
                    let preset = try expectNotNil(PresetGestures.preset(id: id))
                    try expectEqual(preset.id, id)
                    try expect(!preset.name.isEmpty)
                    try expect(!preset.templates.isEmpty)
                    try expect(!preset.previewStrokes.isEmpty)
                }
                try expectNil(PresetGestures.preset(id: "nonexistent"))
            },
            TestCase("previewStrokesStayWithinNormalizedBounds") {
                for preset in PresetGestures.allPresets() {
                    for stroke in preset.previewStrokes {
                        try expect(stroke.count >= 2, "Preset \(preset.id) preview stroke needs >= 2 points")
                        for pt in stroke {
                            try expect(pt.isFinite)
                            try expect(pt.x >= 0.0 && pt.x <= 1.0, "Preset \(preset.id) x out of 0...1")
                            try expect(pt.y >= 0.0 && pt.y <= 1.0, "Preset \(preset.id) y out of 0...1")
                        }
                    }
                }
            },
        ])
    }

    static func recognitionAccuracySuite() -> TestSuite {
        TestSuite("PresetGestures.Accuracy", cases: [
            TestCase("everyPresetRecognizesItselfWithHighScore") {
                let recognizer = PointCloudRecognizer()
                let allTemplates = PresetGestures.allTemplates()

                for preset in PresetGestures.allPresets() {
                    let match = try expectNotNil(
                        recognizer.recognize(strokes: preset.previewStrokes, templates: allTemplates, scoreThreshold: 0.72),
                        "Preset \(preset.id) failed to match itself"
                    )
                    try expectEqual(match.id, preset.id, "Preset \(preset.id) misclassified as \(match.id)")
                    try expect(match.score >= 0.98, "Preset \(preset.id) self-score \(match.score) too low")
                }
            },
            TestCase("everyPresetRecognizesNoisyVariations") {
                let recognizer = PointCloudRecognizer()
                let allTemplates = PresetGestures.allTemplates()

                for (idx, preset) in PresetGestures.allPresets().enumerated() {
                    let noisyStrokes = preset.previewStrokes.enumerated().map { sIdx, stroke in
                        perturb(stroke, seed: idx * 13 + sIdx, amplitude: 0.025)
                    }
                    let match = try expectNotNil(
                        recognizer.recognize(strokes: noisyStrokes, templates: allTemplates, scoreThreshold: 0.72),
                        "Noisy preset \(preset.id) failed to match"
                    )
                    try expectEqual(match.id, preset.id, "Noisy preset \(preset.id) misclassified as \(match.id) (score \(match.score))")
                    try expect(match.score >= 0.78, "Noisy preset \(preset.id) score \(match.score) too low")
                }
            },
            TestCase("singleStrokeCursiveXMatchesX") {
                let recognizer = PointCloudRecognizer()
                let allTemplates = PresetGestures.allTemplates()
                let cursiveX = [
                    Point2D(x: 0.20, y: 0.80),
                    Point2D(x: 0.80, y: 0.20),
                    Point2D(x: 0.80, y: 0.80),
                    Point2D(x: 0.20, y: 0.20),
                ]
                let match = try expectNotNil(recognizer.recognize(points: cursiveX, templates: allTemplates, scoreThreshold: 0.72))
                try expectEqual(match.id, "x")
            },
            TestCase("lowCrossConfusionAcrossAllTwelvePresets") {
                let recognizer = PointCloudRecognizer()
                let presets = PresetGestures.allPresets()

                for source in presets {
                    let selfMatch = try expectNotNil(
                        recognizer.recognize(strokes: source.previewStrokes, templates: source.templates, scoreThreshold: 0.0)
                    )
                    for other in presets where other.id != source.id {
                        let crossMatch = recognizer.recognize(
                            strokes: source.previewStrokes,
                            templates: other.templates,
                            scoreThreshold: 0.0
                        )
                        let crossScore = crossMatch?.score ?? 0.0
                        let margin = selfMatch.score - crossScore
                        try expect(
                            margin >= 0.15,
                            "Cross-confusion too high between \(source.id) and \(other.id): self=\(selfMatch.score), cross=\(crossScore)"
                        )
                    }
                }
            },
        ])
    }
}
