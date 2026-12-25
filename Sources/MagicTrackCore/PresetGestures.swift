import Foundation

/// A built-in gesture preset with normalized preview strokes and recognition templates.
public struct PresetGesture: Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    /// Normalized `0...1` strokes (origin bottom-left, y pointing UP) for UI miniature previews.
    public let previewStrokes: [[Point2D]]
    /// One or more $P/$Q templates associated with this preset.
    public let templates: [GestureTemplate]

    public init(id: String, name: String, previewStrokes: [[Point2D]], templates: [GestureTemplate]) {
        self.id = id
        self.name = name
        self.previewStrokes = previewStrokes
        self.templates = templates
    }

    /// Convenience flattened points for single-path preview rendering.
    public var previewPoints: [Point2D] {
        previewStrokes.flatMap { $0 }
    }
}

/// Programmatically generated templates for all 12 built-in MagicTrack preset gestures.
///
/// All coordinates use MagicTrack's normalized `0...1` space with origin bottom-left
/// and `y` pointing UP.
public enum PresetGestures {
    private static let cachedPresets: [PresetGesture] = buildAllPresets()
    private static let cachedPresetsById: [String: PresetGesture] = Dictionary(
        uniqueKeysWithValues: cachedPresets.map { ($0.id, $0) }
    )
    private static let cachedAllTemplates: [GestureTemplate] = cachedPresets.flatMap(\.templates)

    /// Returns all 12 built-in presets in the exact order of `PresetGestureBinding.builtInPresetIds`.
    public static func allPresets() -> [PresetGesture] {
        cachedPresets
    }

    /// Returns every `GestureTemplate` across all 12 built-in presets.
    public static func allTemplates() -> [GestureTemplate] {
        cachedAllTemplates
    }

    /// Looks up a built-in preset by its canonical ID in O(1).
    public static func preset(id: String) -> PresetGesture? {
        cachedPresetsById[id]
    }

    // MARK: - Programmatic Generators

    private static func buildAllPresets() -> [PresetGesture] {
        PresetGestureBinding.builtInPresetIds.map { id in
            switch id {
            case "circle":
                let pts = makeCircle(segments: 36)
                return makeSingleStroke(id: "circle", name: "Circle", points: pts)

            case "check":
                let pts = [
                    Point2D(x: 0.12, y: 0.48),
                    Point2D(x: 0.36, y: 0.14),
                    Point2D(x: 0.88, y: 0.88),
                ]
                return makeSingleStroke(id: "check", name: "Check Mark", points: pts)

            case "x":
                let diag1 = [Point2D(x: 0.15, y: 0.85), Point2D(x: 0.85, y: 0.15)]
                let diag2 = [Point2D(x: 0.85, y: 0.85), Point2D(x: 0.15, y: 0.15)]
                let preview = [diag1, diag2]
                // Single-stroke X variants + clean two-diagonal X template for robust matching.
                let twoStrokeTemplate = GestureTemplate(id: "x", name: "X", strokes: preview)
                let singleStrokeRight = GestureTemplate(
                    id: "x",
                    name: "X",
                    points: [
                        Point2D(x: 0.15, y: 0.85),
                        Point2D(x: 0.85, y: 0.15),
                        Point2D(x: 0.85, y: 0.85),
                        Point2D(x: 0.15, y: 0.15),
                    ]
                )
                return PresetGesture(
                    id: "x",
                    name: "X",
                    previewStrokes: preview,
                    templates: [twoStrokeTemplate, singleStrokeRight]
                )

            case "triangle":
                let pts = [
                    Point2D(x: 0.12, y: 0.15),
                    Point2D(x: 0.50, y: 0.88),
                    Point2D(x: 0.88, y: 0.15),
                    Point2D(x: 0.12, y: 0.15),
                ]
                return makeSingleStroke(id: "triangle", name: "Triangle", points: pts)

            case "arrowLeft":
                // Chevron pointing left (<)
                let pts = [
                    Point2D(x: 0.78, y: 0.88),
                    Point2D(x: 0.22, y: 0.50),
                    Point2D(x: 0.78, y: 0.12),
                ]
                return makeSingleStroke(id: "arrowLeft", name: "Arrow Left", points: pts)

            case "arrowRight":
                // Chevron pointing right (>)
                let pts = [
                    Point2D(x: 0.22, y: 0.88),
                    Point2D(x: 0.78, y: 0.50),
                    Point2D(x: 0.22, y: 0.12),
                ]
                return makeSingleStroke(id: "arrowRight", name: "Arrow Right", points: pts)

            case "arrowUp":
                // Chevron pointing up (^)
                let pts = [
                    Point2D(x: 0.12, y: 0.22),
                    Point2D(x: 0.50, y: 0.82),
                    Point2D(x: 0.88, y: 0.22),
                ]
                return makeSingleStroke(id: "arrowUp", name: "Arrow Up", points: pts)

            case "arrowDown":
                // Chevron pointing down (v)
                let pts = [
                    Point2D(x: 0.12, y: 0.78),
                    Point2D(x: 0.50, y: 0.18),
                    Point2D(x: 0.88, y: 0.78),
                ]
                return makeSingleStroke(id: "arrowDown", name: "Arrow Down", points: pts)

            case "z":
                let pts = [
                    Point2D(x: 0.15, y: 0.86),
                    Point2D(x: 0.85, y: 0.86),
                    Point2D(x: 0.15, y: 0.14),
                    Point2D(x: 0.85, y: 0.14),
                ]
                return makeSingleStroke(id: "z", name: "Z", points: pts)

            case "s":
                let pts = makeS()
                return makeSingleStroke(id: "s", name: "S", points: pts)

            case "m":
                let pts = [
                    Point2D(x: 0.12, y: 0.14),
                    Point2D(x: 0.12, y: 0.86),
                    Point2D(x: 0.50, y: 0.42),
                    Point2D(x: 0.88, y: 0.86),
                    Point2D(x: 0.88, y: 0.14),
                ]
                return makeSingleStroke(id: "m", name: "M", points: pts)

            case "l":
                let pts = [
                    Point2D(x: 0.24, y: 0.88),
                    Point2D(x: 0.24, y: 0.14),
                    Point2D(x: 0.80, y: 0.14),
                ]
                return makeSingleStroke(id: "l", name: "L", points: pts)

            default:
                preconditionFailure("Unhandled built-in preset id: \(id)")
            }
        }
    }

    private static func makeSingleStroke(id: String, name: String, points: [Point2D]) -> PresetGesture {
        let template = GestureTemplate(id: id, name: name, points: points)
        return PresetGesture(id: id, name: name, previewStrokes: [points], templates: [template])
    }

    private static func makeCircle(segments: Int) -> [Point2D] {
        let cx = 0.5
        let cy = 0.5
        let r = 0.36
        return (0...segments).map { i in
            let angle = (Double(i) / Double(segments)) * 2.0 * Double.pi
            return Point2D(x: cx + r * cos(angle), y: cy + r * sin(angle))
        }
    }

    /// Generates a smooth S-curve in bottom-left origin space (top loop curves left, bottom loop curves right).
    private static func makeS() -> [Point2D] {
        // Upper arc: starts top-right (0.78, 0.82), sweeps over top (0.50, 0.88) to upper-left (0.20, 0.68),
        // crosses center (0.50, 0.50), sweeps to lower-right (0.80, 0.32), around bottom (0.50, 0.12) to (0.22, 0.18).
        var pts: [Point2D] = []
        let upperSteps = 14
        for i in 0...upperSteps {
            let t = Double(i) / Double(upperSteps)
            // Angle from 30 deg (top-right) counterclockwise through 90 deg (top) and 180 deg (left) to 270 deg (mid)
            let deg = 30.0 + t * 240.0
            let rad = deg * Double.pi / 180.0
            let x = 0.50 + 0.28 * cos(rad)
            let y = 0.69 + 0.19 * sin(rad)
            pts.append(Point2D(x: x, y: y))
        }
        let lowerSteps = 14
        for i in 1...lowerSteps {
            let t = Double(i) / Double(lowerSteps)
            // Angle from 90 deg (mid) clockwise through 0 deg (right) and -90 deg (bottom) to -150 deg (bottom-left)
            let deg = 90.0 - t * 240.0
            let rad = deg * Double.pi / 180.0
            let x = 0.50 + 0.28 * cos(rad)
            let y = 0.31 + 0.19 * sin(rad)
            pts.append(Point2D(x: x, y: y))
        }
        return pts
    }
}
