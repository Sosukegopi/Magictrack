import Foundation
import MagicTrackCore
import MagicTrackTestKit

public enum ZoneLayoutTests {
    public static func suites() -> [TestSuite] {
        [hitTestingSuite(), geometryHelpersSuite()]
    }

    static func hitTestingSuite() -> TestSuite {
        TestSuite("ZoneLayout.HitTesting", cases: [
            TestCase("cornersHavePriorityOverEdgesAndTopRow") {
                let layout = ZoneLayout(config: ZoneGeometryConfig())
                // Default: left=0.12, right=0.12 (start=0.88), top=0.18 (start=0.82), bottom=0.18
                try expectEqual(layout.zone(at: Point2D(x: 0.0, y: 1.0)), .corner(.topLeft))
                try expectEqual(layout.zone(at: Point2D(x: 0.12, y: 0.82)), .corner(.topLeft))
                try expectEqual(layout.zone(at: Point2D(x: 1.0, y: 1.0)), .corner(.topRight))
                try expectEqual(layout.zone(at: Point2D(x: 0.88, y: 0.82)), .corner(.topRight))
                try expectEqual(layout.zone(at: Point2D(x: 0.0, y: 0.0)), .corner(.bottomLeft))
                try expectEqual(layout.zone(at: Point2D(x: 0.12, y: 0.18)), .corner(.bottomLeft))
                try expectEqual(layout.zone(at: Point2D(x: 1.0, y: 0.0)), .corner(.bottomRight))
                try expectEqual(layout.zone(at: Point2D(x: 0.88, y: 0.18)), .corner(.bottomRight))
            },
            TestCase("edgeStripsExcludeCorners") {
                let layout = ZoneLayout(config: ZoneGeometryConfig())
                try expectEqual(layout.zone(at: Point2D(x: 0.05, y: 0.50)), .leftEdge)
                try expectEqual(layout.zone(at: Point2D(x: 0.12, y: 0.19)), .leftEdge)
                try expectEqual(layout.zone(at: Point2D(x: 0.12, y: 0.81)), .leftEdge)
                try expectEqual(layout.zone(at: Point2D(x: 0.95, y: 0.50)), .rightEdge)
                try expectEqual(layout.zone(at: Point2D(x: 0.88, y: 0.19)), .rightEdge)
                try expectEqual(layout.zone(at: Point2D(x: 0.88, y: 0.81)), .rightEdge)
            },
            TestCase("topRowSixButtonsSubdivision") {
                let layout = ZoneLayout(config: ZoneGeometryConfig(buttonCount: 6))
                let rects = layout.topButtonRects
                try expectEqual(rects.count, 6)
                for (index, rect) in rects.enumerated() {
                    try expectEqual(layout.zone(at: rect.center), .topButton(index))
                }
                // Boundary near left edge & right edge of top row
                try expectEqual(layout.zone(at: Point2D(x: 0.121, y: 0.90)), .topButton(0))
                try expectEqual(layout.zone(at: Point2D(x: 0.879, y: 0.90)), .topButton(5))
            },
            TestCase("topRowFiveButtonsSubdivision") {
                let layout = ZoneLayout(config: ZoneGeometryConfig(buttonCount: 5))
                let rects = layout.topButtonRects
                try expectEqual(rects.count, 5)
                for (index, rect) in rects.enumerated() {
                    try expectEqual(layout.zone(at: rect.center), .topButton(index))
                }
                try expectEqual(layout.zone(at: Point2D(x: 0.879, y: 0.90)), .topButton(4))
            },
            TestCase("centerIncludesBottomMiddle") {
                let layout = ZoneLayout(config: ZoneGeometryConfig())
                try expectEqual(layout.zone(at: Point2D(x: 0.50, y: 0.50)), .center)
                try expectEqual(layout.zone(at: Point2D(x: 0.50, y: 0.05)), .center)
                try expectEqual(layout.zone(at: Point2D(x: 0.13, y: 0.81)), .center)
                try expectEqual(layout.zone(at: Point2D(x: 0.87, y: 0.01)), .center)
            },
            TestCase("outOfBoundsAndNonFinitePointsHandledSafely") {
                let layout = ZoneLayout(config: ZoneGeometryConfig())
                try expectEqual(layout.zone(at: Point2D(x: -0.1, y: 0.5)), .leftEdge)
                try expectEqual(layout.zone(at: Point2D(x: 1.2, y: 0.5)), .rightEdge)
                try expectEqual(layout.zone(at: Point2D(x: -0.1, y: 1.2)), .corner(.topLeft))
                try expectEqual(layout.zone(at: Point2D(x: 1.1, y: -0.2)), .corner(.bottomRight))
                try expectEqual(layout.zone(at: Point2D(x: .nan, y: 0.5)), .center)
                try expectEqual(layout.zone(at: Point2D(x: 0.5, y: .infinity)), .center)
            },
            TestCase("customAsymmetricGeometry") {
                let config = ZoneGeometryConfig(
                    leftEdgeWidth: 0.20,
                    rightEdgeWidth: 0.10,
                    topRowHeight: 0.25,
                    bottomCornerHeight: 0.15,
                    buttonCount: 5
                )
                let layout = ZoneLayout(config: config)
                try expectEqual(layout.zone(at: Point2D(x: 0.19, y: 0.50)), .leftEdge)
                try expectEqual(layout.zone(at: Point2D(x: 0.19, y: 0.76)), .corner(.topLeft))
                try expectEqual(layout.zone(at: Point2D(x: 0.85, y: 0.50)), .center)
                try expectEqual(layout.zone(at: Point2D(x: 0.91, y: 0.50)), .rightEdge)
                try expectEqual(layout.zone(at: Point2D(x: 0.91, y: 0.14)), .corner(.bottomRight))
            },
        ])
    }

    static func geometryHelpersSuite() -> TestSuite {
        TestSuite("ZoneLayout.GeometryHelpers", cases: [
            TestCase("allZonesPartitionUnitSquareExactly") {
                for count in [5, 6] {
                    let layout = ZoneLayout(config: ZoneGeometryConfig(buttonCount: count))
                    let zones = layout.allZones()
                    try expectEqual(zones.count, 4 + 2 + count + 1)

                    var totalArea = 0.0
                    for (zone, rect) in zones {
                        totalArea += rect.width * rect.height
                        try expectEqual(layout.zone(at: rect.center), zone, "Center of \(zone) must hit-test to itself")
                        try expectEqual(layout.rect(for: zone), rect)
                        try expect(rect.contains(rect.center))
                    }
                    try expectApproxEqual(totalArea, 1.0, accuracy: 1e-9)
                }
            },
            TestCase("topButtonRectOutOfRangeReturnsNil") {
                let layout = ZoneLayout(config: ZoneGeometryConfig(buttonCount: 5))
                try expectNil(layout.topButtonRect(at: -1))
                try expectNil(layout.topButtonRect(at: 5))
                _ = try expectNotNil(layout.topButtonRect(at: 0))
                _ = try expectNotNil(layout.topButtonRect(at: 4))
            },
        ])
    }
}
