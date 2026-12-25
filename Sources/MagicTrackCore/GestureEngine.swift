import Foundation

/// Deterministic state machine converting raw `TouchFrame`s + modifier state + config
/// into semantic `EngineEvent`s.
///
/// Guarantee: every `.interactionBegan(zone)` is strictly paired with a subsequent
/// `.interactionEnded` on finger lift, multi-finger cancellation, config disable, or
/// modifier release so pointer suppression never gets stuck.
public final class GestureEngine: @unchecked Sendable {
    private static let maxStrokePoints = 2048
    private static let minStrokePointSpacing = 0.002
    private static let minStrokeTravel = 0.05

    private enum EdgeMode {
        case oneFinger(id: Int, lastY: Double)
        case twoFinger(ids: Set<Int>, lastAvgY: Double)
    }

    private enum State {
        case idle
        case ignoredUntilLift
        case edgeSlider(side: EdgeSide, mode: EdgeMode)
        case topButton(
            index: Int,
            touchId: Int,
            startPos: Point2D,
            startTime: Double,
            maxTravel: Double,
            forcePressFired: Bool
        )
        case corner(
            position: CornerPosition,
            touchId: Int,
            startPos: Point2D,
            startTime: Double,
            maxTravel: Double
        )
        case centerStroke(
            touchId: Int,
            points: [Point2D],
            totalLength: Double
        )
    }

    private let lock = NSLock()
    private var state: State = .idle

    public init() {}

    /// Whether a zone interaction is currently active (between `.interactionBegan` and `.interactionEnded`).
    public var isInteractionActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return hasActiveInteractionLocked
    }

    /// Resets the state machine back to `.idle`.
    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        state = .idle
    }

    /// Evaluates one touch frame against the current modifier state and configuration.
    public func handle(
        frame: TouchFrame,
        modifiers: ModifierCombination,
        config: MagicTrackConfig
    ) -> [EngineEvent] {
        lock.lock()
        defer { lock.unlock() }
        return handleLocked(frame: frame, modifiers: modifiers, config: config)
    }

    // MARK: - Internal State Machine

    private var hasActiveInteractionLocked: Bool {
        switch state {
        case .idle, .ignoredUntilLift:
            return false
        case .edgeSlider, .topButton, .corner, .centerStroke:
            return true
        }
    }

    private func handleLocked(
        frame: TouchFrame,
        modifiers: ModifierCombination,
        config: MagicTrackConfig
    ) -> [EngineEvent] {
        let isActive = config.general.enabled && config.activation.modifiers.isSatisfied(by: modifiers)

        // When disabled or activation modifier is not satisfied: cancel any active interaction cleanly.
        if !isActive {
            if hasActiveInteractionLocked {
                state = .idle
                return [.interactionEnded]
            }
            state = .idle
            return []
        }

        let contacts = frame.contacts.filter { $0.position.isFinite }
        let layout = ZoneLayout(config: config.zones)

        switch state {
        case .idle:
            return handleIdleLocked(contacts: contacts, timestamp: frame.timestamp, layout: layout, config: config)

        case .ignoredUntilLift:
            if contacts.isEmpty {
                state = .idle
            }
            return []

        case .edgeSlider(let side, let mode):
            return handleEdgeSliderLocked(side: side, mode: mode, contacts: contacts, config: config)

        case .topButton(let index, let touchId, let startPos, let startTime, let maxTravel, let forcePressFired):
            return handleTopButtonLocked(
                index: index,
                touchId: touchId,
                startPos: startPos,
                startTime: startTime,
                maxTravel: maxTravel,
                forcePressFired: forcePressFired,
                contacts: contacts,
                timestamp: frame.timestamp,
                layout: layout,
                config: config
            )

        case .corner(let position, let touchId, let startPos, let startTime, let maxTravel):
            return handleCornerLocked(
                position: position,
                touchId: touchId,
                startPos: startPos,
                startTime: startTime,
                maxTravel: maxTravel,
                contacts: contacts,
                timestamp: frame.timestamp,
                config: config
            )

        case .centerStroke(let touchId, let points, let totalLength):
            return handleCenterStrokeLocked(
                touchId: touchId,
                points: points,
                totalLength: totalLength,
                contacts: contacts,
                config: config
            )
        }
    }

    private func handleIdleLocked(
        contacts: [Touch],
        timestamp: Double,
        layout: ZoneLayout,
        config: MagicTrackConfig
    ) -> [EngineEvent] {
        guard !contacts.isEmpty else { return [] }

        if contacts.count == 2 {
            let z0 = layout.zone(at: contacts[0].position)
            let z1 = layout.zone(at: contacts[1].position)
            if z0 == .leftEdge && z1 == .leftEdge && config.sliders.keyboardBacklightEnabled {
                let avgY = (contacts[0].position.y + contacts[1].position.y) * 0.5
                state = .edgeSlider(side: .left, mode: .twoFinger(ids: [contacts[0].id, contacts[1].id], lastAvgY: avgY))
                return [.interactionBegan(.leftEdge)]
            }
            if z0 == .rightEdge && z1 == .rightEdge && config.sliders.mediaScrubEnabled {
                let avgY = (contacts[0].position.y + contacts[1].position.y) * 0.5
                state = .edgeSlider(side: .right, mode: .twoFinger(ids: [contacts[0].id, contacts[1].id], lastAvgY: avgY))
                return [.interactionBegan(.rightEdge)]
            }
            state = .ignoredUntilLift
            return []
        }

        if contacts.count > 2 {
            state = .ignoredUntilLift
            return []
        }

        // Single finger landed.
        let touch = contacts[0]
        let zone = layout.zone(at: touch.position)

        switch zone {
        case .leftEdge:
            guard config.sliders.brightnessEnabled || config.sliders.keyboardBacklightEnabled else {
                state = .ignoredUntilLift
                return []
            }
            state = .edgeSlider(side: .left, mode: .oneFinger(id: touch.id, lastY: touch.position.y))
            return [.interactionBegan(.leftEdge)]

        case .rightEdge:
            guard config.sliders.volumeEnabled || config.sliders.mediaScrubEnabled else {
                state = .ignoredUntilLift
                return []
            }
            state = .edgeSlider(side: .right, mode: .oneFinger(id: touch.id, lastY: touch.position.y))
            return [.interactionBegan(.rightEdge)]

        case .topButton(let index):
            let pressure = sanitizedPressure(touch.pressure)
            let forceFired = pressure >= config.engine.forcePressPressureThreshold
            state = .topButton(
                index: index,
                touchId: touch.id,
                startPos: touch.position,
                startTime: timestamp,
                maxTravel: 0,
                forcePressFired: forceFired
            )
            if forceFired {
                return [.interactionBegan(.topButton(index)), .buttonForcePress(index: index)]
            }
            return [.interactionBegan(.topButton(index))]

        case .corner(let position):
            state = .corner(
                position: position,
                touchId: touch.id,
                startPos: touch.position,
                startTime: timestamp,
                maxTravel: 0
            )
            return [.interactionBegan(.corner(position))]

        case .center:
            guard config.gestures.enabled else {
                state = .ignoredUntilLift
                return []
            }
            state = .centerStroke(touchId: touch.id, points: [touch.position], totalLength: 0)
            return [.interactionBegan(.center)]
        }
    }

    private func handleEdgeSliderLocked(
        side: EdgeSide,
        mode: EdgeMode,
        contacts: [Touch],
        config: MagicTrackConfig
    ) -> [EngineEvent] {
        if contacts.isEmpty {
            state = .idle
            return [.interactionEnded]
        }

        if contacts.count == 1 {
            let touch = contacts[0]
            switch mode {
            case .oneFinger(let trackedId, let lastY):
                if touch.id == trackedId {
                    let delta = touch.position.y - lastY
                    state = .edgeSlider(side: side, mode: .oneFinger(id: trackedId, lastY: touch.position.y))
                    let enabled = (side == .left) ? config.sliders.brightnessEnabled : config.sliders.volumeEnabled
                    if enabled && abs(delta) > 1e-9 {
                        return [.sliderDelta(edge: side, delta: delta)]
                    }
                    return []
                } else {
                    state = .edgeSlider(side: side, mode: .oneFinger(id: touch.id, lastY: touch.position.y))
                    return []
                }

            case .twoFinger:
                // Smoothly drop back to 1-finger mode without delta jump.
                state = .edgeSlider(side: side, mode: .oneFinger(id: touch.id, lastY: touch.position.y))
                return []
            }
        }

        if contacts.count == 2 {
            let ids: Set<Int> = [contacts[0].id, contacts[1].id]
            let avgY = (contacts[0].position.y + contacts[1].position.y) * 0.5
            switch mode {
            case .twoFinger(let trackedIds, let lastAvgY):
                if ids == trackedIds {
                    let delta = avgY - lastAvgY
                    state = .edgeSlider(side: side, mode: .twoFinger(ids: trackedIds, lastAvgY: avgY))
                    let enabled = (side == .left) ? config.sliders.keyboardBacklightEnabled : config.sliders.mediaScrubEnabled
                    if enabled && abs(delta) > 1e-9 {
                        return [.twoFingerSlide(edge: side, delta: delta)]
                    }
                    return []
                } else {
                    state = .edgeSlider(side: side, mode: .twoFinger(ids: ids, lastAvgY: avgY))
                    return []
                }

            case .oneFinger:
                // Smoothly promote to 2-finger mode on the same edge without delta jump.
                state = .edgeSlider(side: side, mode: .twoFinger(ids: ids, lastAvgY: avgY))
                return []
            }
        }

        // 3+ fingers cancels edge interaction cleanly.
        state = .ignoredUntilLift
        return [.interactionEnded]
    }

    private func handleTopButtonLocked(
        index: Int,
        touchId: Int,
        startPos: Point2D,
        startTime: Double,
        maxTravel: Double,
        forcePressFired: Bool,
        contacts: [Touch],
        timestamp: Double,
        layout: ZoneLayout,
        config: MagicTrackConfig
    ) -> [EngineEvent] {
        if contacts.count > 1 {
            state = .ignoredUntilLift
            return [.interactionEnded]
        }

        if let touch = contacts.first(where: { $0.id == touchId }) {
            let updatedTravel = max(maxTravel, touch.position.distance(to: startPos))
            let pressure = sanitizedPressure(touch.pressure)

            if !forcePressFired
                && pressure >= config.engine.forcePressPressureThreshold
                && layout.zone(at: touch.position) == .topButton(index)
            {
                state = .topButton(
                    index: index,
                    touchId: touchId,
                    startPos: startPos,
                    startTime: startTime,
                    maxTravel: updatedTravel,
                    forcePressFired: true
                )
                return [.buttonForcePress(index: index)]
            }

            state = .topButton(
                index: index,
                touchId: touchId,
                startPos: startPos,
                startTime: startTime,
                maxTravel: updatedTravel,
                forcePressFired: forcePressFired
            )
            return []
        }

        // Tracked touch lifted.
        let duration = timestamp - startTime
        let isQuickTap = !forcePressFired
            && duration >= 0
            && duration <= config.engine.tapMaxDuration
            && maxTravel <= config.engine.tapMaxMovement

        state = contacts.isEmpty ? .idle : .ignoredUntilLift
        if isQuickTap {
            return [.buttonTap(index: index), .interactionEnded]
        }
        return [.interactionEnded]
    }

    private func handleCornerLocked(
        position: CornerPosition,
        touchId: Int,
        startPos: Point2D,
        startTime: Double,
        maxTravel: Double,
        contacts: [Touch],
        timestamp: Double,
        config: MagicTrackConfig
    ) -> [EngineEvent] {
        if contacts.count > 1 {
            state = .ignoredUntilLift
            return [.interactionEnded]
        }

        if let touch = contacts.first(where: { $0.id == touchId }) {
            let updatedTravel = max(maxTravel, touch.position.distance(to: startPos))
            state = .corner(
                position: position,
                touchId: touchId,
                startPos: startPos,
                startTime: startTime,
                maxTravel: updatedTravel
            )
            return []
        }

        // Tracked touch lifted.
        let duration = timestamp - startTime
        let isQuickTap = duration >= 0
            && duration <= config.engine.tapMaxDuration
            && maxTravel <= config.engine.tapMaxMovement

        state = contacts.isEmpty ? .idle : .ignoredUntilLift
        if isQuickTap {
            return [.cornerTap(position), .interactionEnded]
        }
        return [.interactionEnded]
    }

    private func handleCenterStrokeLocked(
        touchId: Int,
        points: [Point2D],
        totalLength: Double,
        contacts: [Touch],
        config: MagicTrackConfig
    ) -> [EngineEvent] {
        if contacts.count > 1 {
            state = .ignoredUntilLift
            return [.interactionEnded]
        }

        if let touch = contacts.first(where: { $0.id == touchId }) {
            var updatedPoints = points
            var updatedLength = totalLength
            if let last = updatedPoints.last {
                let dist = last.distance(to: touch.position)
                if dist >= Self.minStrokePointSpacing && updatedPoints.count < Self.maxStrokePoints {
                    updatedPoints.append(touch.position)
                    updatedLength += dist
                }
            } else {
                updatedPoints.append(touch.position)
            }
            state = .centerStroke(touchId: touchId, points: updatedPoints, totalLength: updatedLength)
            return []
        }

        // Tracked touch lifted: emit completed stroke only if it exceeds tiny accidental tap movement.
        let minTravel = max(Self.minStrokeTravel, config.engine.tapMaxMovement)
        state = contacts.isEmpty ? .idle : .ignoredUntilLift
        if points.count >= 2 && totalLength >= minTravel {
            return [.strokeCompleted(points), .interactionEnded]
        }
        return [.interactionEnded]
    }

    private func sanitizedPressure(_ raw: Double) -> Double {
        guard raw.isFinite else { return 0.0 }
        return min(1.0, max(0.0, raw))
    }
}
