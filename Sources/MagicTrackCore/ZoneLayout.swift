import Foundation

/// A rectangle in normalized trackpad coordinates (origin bottom-left, y pointing UP).
public struct NormalizedRect: Codable, Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var minX: Double { x }
    public var minY: Double { y }
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var midX: Double { x + width * 0.5 }
    public var midY: Double { y + height * 0.5 }
    public var center: Point2D { Point2D(x: midX, y: midY) }

    public func contains(_ point: Point2D) -> Bool {
        point.isFinite
            && point.x >= minX && point.x <= maxX
            && point.y >= minY && point.y <= maxY
    }
}

/// Pure hit-testing and visualization geometry derived from `ZoneGeometryConfig`.
///
/// Coordinate convention (matches MultitouchSupport):
/// - `x` runs `0` (left) ... `1` (right)
/// - `y` runs `0` (bottom, nearest user) ... `1` (top, nearest keyboard)
/// - Corners have priority and are excluded from edge strips.
public struct ZoneLayout: Equatable, Sendable {
    public let config: ZoneGeometryConfig

    public init(config: ZoneGeometryConfig = ZoneGeometryConfig()) {
        self.config = config
    }

    /// Hit-tests a normalized trackpad point into its `ZoneID`.
    public func zone(at point: Point2D) -> ZoneID {
        guard point.isFinite else { return .center }

        let x = min(1.0, max(0.0, point.x))
        let y = min(1.0, max(0.0, point.y))

        let left = clampedFraction(config.leftEdgeWidth)
        let rightStart = 1.0 - clampedFraction(config.rightEdgeWidth)
        let topStart = 1.0 - clampedFraction(config.topRowHeight)
        let bottom = clampedFraction(config.bottomCornerHeight)
        let eps = 1e-12

        // 1. Corners take priority and are excluded from edge strips.
        if x <= left + eps && y >= topStart - eps {
            return .corner(.topLeft)
        }
        if x >= rightStart - eps && y >= topStart - eps {
            return .corner(.topRight)
        }
        if x <= left + eps && y <= bottom + eps {
            return .corner(.bottomLeft)
        }
        if x >= rightStart - eps && y <= bottom + eps {
            return .corner(.bottomRight)
        }

        // 2. Left and right edge strips (excluding corners).
        if x <= left + eps {
            return .leftEdge
        }
        if x >= rightStart - eps {
            return .rightEdge
        }

        // 3. Top row buttons between the left and right edge strips.
        if y >= topStart - eps {
            let count = max(1, config.buttonCount)
            let span = max(1e-9, rightStart - left)
            let fraction = (x - left) / span
            let rawIndex = Int(floor(fraction * Double(count)))
            let clampedIndex = min(count - 1, max(0, rawIndex))
            return .topButton(clampedIndex)
        }

        // 4. Center: everything else.
        return .center
    }

    // MARK: - Visualization Rect Helpers

    public func cornerRect(for corner: CornerPosition) -> NormalizedRect {
        let left = clampedFraction(config.leftEdgeWidth)
        let right = clampedFraction(config.rightEdgeWidth)
        let top = clampedFraction(config.topRowHeight)
        let bottom = clampedFraction(config.bottomCornerHeight)

        switch corner {
        case .topLeft:
            return NormalizedRect(x: 0, y: 1.0 - top, width: left, height: top)
        case .topRight:
            return NormalizedRect(x: 1.0 - right, y: 1.0 - top, width: right, height: top)
        case .bottomLeft:
            return NormalizedRect(x: 0, y: 0, width: left, height: bottom)
        case .bottomRight:
            return NormalizedRect(x: 1.0 - right, y: 0, width: right, height: bottom)
        }
    }

    public func edgeRect(for edge: EdgeSide) -> NormalizedRect {
        let left = clampedFraction(config.leftEdgeWidth)
        let right = clampedFraction(config.rightEdgeWidth)
        let topStart = 1.0 - clampedFraction(config.topRowHeight)
        let bottom = clampedFraction(config.bottomCornerHeight)
        let stripHeight = max(0.0, topStart - bottom)

        switch edge {
        case .left:
            return NormalizedRect(x: 0, y: bottom, width: left, height: stripHeight)
        case .right:
            return NormalizedRect(x: 1.0 - right, y: bottom, width: right, height: stripHeight)
        }
    }

    public var topButtonRects: [NormalizedRect] {
        let count = max(1, config.buttonCount)
        let left = clampedFraction(config.leftEdgeWidth)
        let rightStart = 1.0 - clampedFraction(config.rightEdgeWidth)
        let top = clampedFraction(config.topRowHeight)
        let rowWidth = max(0.0, rightStart - left)
        let buttonWidth = rowWidth / Double(count)

        return (0..<count).map { index in
            NormalizedRect(
                x: left + Double(index) * buttonWidth,
                y: 1.0 - top,
                width: buttonWidth,
                height: top
            )
        }
    }

    public func topButtonRect(at index: Int) -> NormalizedRect? {
        let rects = topButtonRects
        guard index >= 0 && index < rects.count else { return nil }
        return rects[index]
    }

    public var centerRect: NormalizedRect {
        let left = clampedFraction(config.leftEdgeWidth)
        let rightStart = 1.0 - clampedFraction(config.rightEdgeWidth)
        let topStart = 1.0 - clampedFraction(config.topRowHeight)
        return NormalizedRect(
            x: left,
            y: 0,
            width: max(0.0, rightStart - left),
            height: max(0.0, topStart)
        )
    }

    public func rect(for zone: ZoneID) -> NormalizedRect {
        switch zone {
        case .leftEdge:
            return edgeRect(for: .left)
        case .rightEdge:
            return edgeRect(for: .right)
        case .topButton(let index):
            return topButtonRect(at: index) ?? NormalizedRect(x: 0, y: 0, width: 0, height: 0)
        case .corner(let corner):
            return cornerRect(for: corner)
        case .center:
            return centerRect
        }
    }

    /// Returns every active zone paired with its normalized rect for UI visualization.
    public func allZones() -> [(zone: ZoneID, rect: NormalizedRect)] {
        var result: [(zone: ZoneID, rect: NormalizedRect)] = []
        for corner in CornerPosition.allCases {
            result.append((.corner(corner), cornerRect(for: corner)))
        }
        result.append((.leftEdge, edgeRect(for: .left)))
        result.append((.rightEdge, edgeRect(for: .right)))
        for (idx, r) in topButtonRects.enumerated() {
            result.append((.topButton(idx), r))
        }
        result.append((.center, centerRect))
        return result
    }

    private func clampedFraction(_ value: Double) -> Double {
        guard value.isFinite else { return 0.0 }
        return min(1.0, max(0.0, value))
    }
}
