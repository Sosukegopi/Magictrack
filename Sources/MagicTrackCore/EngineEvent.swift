import Foundation

/// One of the four corner squares of the trackpad.
public enum CornerPosition: String, Codable, CaseIterable, Hashable, Sendable {
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight
}

/// Which vertical edge strip a slider lives on.
public enum EdgeSide: String, Codable, CaseIterable, Hashable, Sendable {
    case left
    case right
}

/// A hit-test region of the trackpad (see `ZoneLayout`).
public enum ZoneID: Hashable, Sendable {
    case leftEdge
    case rightEdge
    /// Top-row button, index `0..<buttonCount`, counted left to right.
    case topButton(Int)
    case corner(CornerPosition)
    case center
}

/// Semantic events produced by `GestureEngine` from touch frames plus modifier state.
public enum EngineEvent: Hashable, Sendable {
    /// One-finger vertical slide on an edge strip. `delta` is normalized vertical travel
    /// since the previous event: positive = finger moved up (toward the keyboard).
    case sliderDelta(edge: EdgeSide, delta: Double)
    /// Two-finger vertical slide on an edge strip (left: keyboard backlight, right: media scrub).
    /// Same sign convention as `sliderDelta`.
    case twoFingerSlide(edge: EdgeSide, delta: Double)
    case buttonTap(index: Int)
    case buttonForcePress(index: Int)
    case cornerTap(CornerPosition)
    /// A completed one-finger stroke drawn in the center zone, in normalized coordinates.
    case strokeCompleted([Point2D])
    /// A zone interaction started; pointer suppression may engage.
    case interactionBegan(ZoneID)
    /// The current zone interaction ended (or was cancelled); pointer suppression must release.
    case interactionEnded
}
