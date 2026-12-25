import MagicTrackCore
import SwiftUI

/// Renders a miniature vector preview of one or more gesture strokes (origin bottom-left -> flipped vertically for screen).
struct GestureStrokePreview: View, Equatable {
    let strokes: [[Point2D]]
    var strokeColor: Color = .accentColor
    var lineWidth: CGFloat = 2.0

    init(strokes: [[Point2D]], strokeColor: Color = .accentColor, lineWidth: CGFloat = 2.0) {
        self.strokes = strokes
        self.strokeColor = strokeColor
        self.lineWidth = lineWidth
    }

    init(points: [Point2D], strokeColor: Color = .accentColor, lineWidth: CGFloat = 2.0) {
        self.strokes = points.isEmpty ? [] : [points]
        self.strokeColor = strokeColor
        self.lineWidth = lineWidth
    }

    var body: some View {
        Canvas { context, size in
            let allPoints = strokes.flatMap { $0 }
            guard allPoints.count >= 2 else { return }

            let xs = allPoints.map(\.x)
            let ys = allPoints.map(\.y)
            let minX = xs.min() ?? 0
            let maxX = xs.max() ?? 1
            let minY = ys.min() ?? 0
            let maxY = ys.max() ?? 1

            let span = max(maxX - minX, maxY - minY, 0.001)
            let padding: CGFloat = 6
            let drawable = max(min(size.width, size.height) - padding * 2, 1)
            let offsetX = (size.width - CGFloat((maxX - minX) / span) * drawable) / 2
            let offsetY = (size.height - CGFloat((maxY - minY) / span) * drawable) / 2

            func mapPoint(_ p: Point2D) -> CGPoint {
                let nx = (p.x - minX) / span
                let ny = (p.y - minY) / span
                // Normalized trackpad coordinates have y=0 at bottom, y=1 at top.
                return CGPoint(
                    x: offsetX + CGFloat(nx) * drawable,
                    y: size.height - (offsetY + CGFloat(ny) * drawable)
                )
            }

            for stroke in strokes where stroke.count >= 2 {
                var path = Path()
                let mapped = stroke.map(mapPoint)
                path.move(to: mapped[0])
                for pt in mapped.dropFirst() {
                    path.addLine(to: pt)
                }

                context.stroke(
                    path,
                    with: .color(strokeColor),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
                )
            }

            // Start dot on first stroke so direction is clear.
            if let firstPoint = strokes.first?.first {
                let start = mapPoint(firstPoint)
                let dotRect = CGRect(x: start.x - 2.5, y: start.y - 2.5, width: 5, height: 5)
                context.fill(Path(ellipseIn: dotRect), with: .color(strokeColor))
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
        )
        .accessibilityHidden(true)
    }
}

/// Resampling & coordinate clamping utility for custom gesture recording.
enum StrokeGeometryHelper {
    /// Resamples a polyline to `targetCount` evenly spaced points and clamps coordinates into `CustomGestureConfig.coordinateRange`.
    static func resample(_ input: [Point2D], targetCount: Int = 64) -> [Point2D] {
        guard input.count >= 2, targetCount >= 2 else { return input }

        let clampedInput = input.map { clamp($0) }
        var totalLength = 0.0
        for i in 1..<clampedInput.count {
            totalLength += clampedInput[i - 1].distance(to: clampedInput[i])
        }
        guard totalLength > 1e-6 else {
            return Array(repeating: clampedInput[0], count: 2)
        }

        let step = totalLength / Double(targetCount - 1)
        var points = clampedInput
        var resampled: [Point2D] = [points[0]]
        var accumulated = 0.0
        var i = 1

        while i < points.count {
            let prev = points[i - 1]
            let curr = points[i]
            let dist = prev.distance(to: curr)
            if accumulated + dist >= step && dist > 1e-9 {
                let t = (step - accumulated) / dist
                let q = Point2D(
                    x: prev.x + t * (curr.x - prev.x),
                    y: prev.y + t * (curr.y - prev.y)
                )
                resampled.append(clamp(q))
                points.insert(q, at: i)
                accumulated = 0
                i += 1
            } else {
                accumulated += dist
                i += 1
            }
        }

        while resampled.count < targetCount {
            resampled.append(clampedInput[clampedInput.count - 1])
        }
        if resampled.count > targetCount {
            resampled = Array(resampled.prefix(targetCount))
        }
        return resampled
    }

    static func clamp(_ point: Point2D) -> Point2D {
        let range = CustomGestureConfig.coordinateRange
        return Point2D(
            x: min(max(point.x.isFinite ? point.x : 0.5, range.lowerBound), range.upperBound),
            y: min(max(point.y.isFinite ? point.y : 0.5, range.lowerBound), range.upperBound)
        )
    }
}

/// Fallback geometric shapes for preset preview thumbnails before `PresetGestures` is wired.
enum PresetPreviewFallback {
    static func points(for presetId: String) -> [Point2D] {
        switch presetId {
        case "circle":
            return (0...32).map { i in
                let angle = Double(i) / 32.0 * 2.0 * .pi
                return Point2D(x: 0.5 + 0.38 * cos(angle), y: 0.5 + 0.38 * sin(angle))
            }
        case "check":
            return [Point2D(x: 0.15, y: 0.52), Point2D(x: 0.42, y: 0.2), Point2D(x: 0.85, y: 0.82)]
        case "x":
            return [Point2D(x: 0.2, y: 0.8), Point2D(x: 0.8, y: 0.2), Point2D(x: 0.8, y: 0.8), Point2D(x: 0.2, y: 0.2)]
        case "triangle":
            return [Point2D(x: 0.5, y: 0.85), Point2D(x: 0.15, y: 0.2), Point2D(x: 0.85, y: 0.2), Point2D(x: 0.5, y: 0.85)]
        case "arrowLeft":
            return [Point2D(x: 0.85, y: 0.5), Point2D(x: 0.15, y: 0.5), Point2D(x: 0.42, y: 0.78), Point2D(x: 0.15, y: 0.5), Point2D(x: 0.42, y: 0.22)]
        case "arrowRight":
            return [Point2D(x: 0.15, y: 0.5), Point2D(x: 0.85, y: 0.5), Point2D(x: 0.58, y: 0.78), Point2D(x: 0.85, y: 0.5), Point2D(x: 0.58, y: 0.22)]
        case "arrowUp":
            return [Point2D(x: 0.5, y: 0.15), Point2D(x: 0.5, y: 0.85), Point2D(x: 0.22, y: 0.58), Point2D(x: 0.5, y: 0.85), Point2D(x: 0.78, y: 0.58)]
        case "arrowDown":
            return [Point2D(x: 0.5, y: 0.85), Point2D(x: 0.5, y: 0.15), Point2D(x: 0.22, y: 0.42), Point2D(x: 0.5, y: 0.15), Point2D(x: 0.78, y: 0.42)]
        case "z":
            return [Point2D(x: 0.2, y: 0.82), Point2D(x: 0.8, y: 0.82), Point2D(x: 0.2, y: 0.18), Point2D(x: 0.8, y: 0.18)]
        case "s":
            return [
                Point2D(x: 0.78, y: 0.82), Point2D(x: 0.32, y: 0.82), Point2D(x: 0.22, y: 0.65),
                Point2D(x: 0.5, y: 0.5), Point2D(x: 0.78, y: 0.35), Point2D(x: 0.68, y: 0.18),
                Point2D(x: 0.22, y: 0.18),
            ]
        case "m":
            return [
                Point2D(x: 0.15, y: 0.18), Point2D(x: 0.22, y: 0.82),
                Point2D(x: 0.5, y: 0.42), Point2D(x: 0.78, y: 0.82),
                Point2D(x: 0.85, y: 0.18),
            ]
        case "l":
            return [Point2D(x: 0.25, y: 0.85), Point2D(x: 0.25, y: 0.18), Point2D(x: 0.8, y: 0.18)]
        default:
            return [Point2D(x: 0.2, y: 0.5), Point2D(x: 0.8, y: 0.5)]
        }
    }
}
