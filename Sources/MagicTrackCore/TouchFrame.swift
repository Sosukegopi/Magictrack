import Foundation

/// A 2D point or vector in normalized trackpad space.
///
/// Coordinate convention (used everywhere in MagicTrack):
/// - `x` runs 0 (left edge) ... 1 (right edge).
/// - `y` runs 0 (bottom edge, nearest the user) ... 1 (top edge, nearest the keyboard).
///   This matches MultitouchSupport's native normalized coordinates, so the bridge
///   must NOT flip y. The "top row" of buttons is therefore `y >= 1 - topRowHeight`.
public struct Point2D: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public static let zero = Point2D(x: 0, y: 0)

    public var isFinite: Bool { x.isFinite && y.isFinite }

    public func distance(to other: Point2D) -> Double {
        let dx = other.x - x
        let dy = other.y - y
        return (dx * dx + dy * dy).squareRoot()
    }

    public static func + (lhs: Point2D, rhs: Point2D) -> Point2D {
        Point2D(x: lhs.x + rhs.x, y: lhs.y + rhs.y)
    }

    public static func - (lhs: Point2D, rhs: Point2D) -> Point2D {
        Point2D(x: lhs.x - rhs.x, y: lhs.y - rhs.y)
    }
}

/// Contact phase of a single touch, mirroring MultitouchSupport's path stages.
public enum TouchState: String, Codable, CaseIterable, Hashable, Sendable {
    case notTouching
    case starting
    case hovering
    case making
    case touching
    case breaking
    case lingering
    case outOfRange

    /// Maps MultitouchSupport's raw `state` integer (0...7) to a `TouchState`.
    public init?(multitouchState raw: Int) {
        switch raw {
        case 0: self = .notTouching
        case 1: self = .starting
        case 2: self = .hovering
        case 3: self = .making
        case 4: self = .touching
        case 5: self = .breaking
        case 6: self = .lingering
        case 7: self = .outOfRange
        default: return nil
        }
    }

    /// True while the finger is physically on the surface (`making` or `touching`).
    public var isInContact: Bool { self == .making || self == .touching }
}

/// One finger in a frame.
public struct Touch: Codable, Hashable, Sendable {
    /// Stable per-contact identifier for the lifetime of the contact.
    public var id: Int
    /// Normalized position (see `Point2D` for the coordinate convention).
    public var position: Point2D
    /// Normalized units per second, as reported by the device.
    public var velocity: Point2D
    /// Normalized pressure, 0 (none) ... 1 (deep press). The bridge is responsible for scaling.
    public var pressure: Double
    /// Contact size in device units (informational).
    public var size: Double
    public var state: TouchState

    public init(
        id: Int,
        position: Point2D,
        velocity: Point2D = .zero,
        pressure: Double = 0,
        size: Double = 0,
        state: TouchState = .touching
    ) {
        self.id = id
        self.position = position
        self.velocity = velocity
        self.pressure = pressure
        self.size = size
        self.state = state
    }
}

/// A snapshot of all contacts on one device at one instant.
public struct TouchFrame: Codable, Hashable, Sendable {
    /// Monotonic seconds (device timestamp). Only differences are meaningful.
    public var timestamp: Double
    public var deviceId: UInt64
    public var touches: [Touch]

    public init(timestamp: Double, deviceId: UInt64 = 0, touches: [Touch]) {
        self.timestamp = timestamp
        self.deviceId = deviceId
        self.touches = touches
    }

    /// Touches that are currently on the surface.
    public var contacts: [Touch] { touches.filter { $0.state.isInContact } }
}
