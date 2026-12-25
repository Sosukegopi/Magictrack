import CoreGraphics
import Dispatch
import Foundation
import MagicTrackCore
import MagicTrackPlatform
import MagicTrackTestKit
import os

// MARK: - Fake Tap Backend for deterministic PointerSuppressor testing

private final class FakeTapHandle: PointerTapHandle, @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: (reenableCount: 0, invalidateCount: 0))

    var reenableCount: Int { lock.withLock { $0.reenableCount } }
    var invalidateCount: Int { lock.withLock { $0.invalidateCount } }

    func reenable() {
        lock.withLock { $0.reenableCount += 1 }
    }

    func invalidate() {
        lock.withLock { $0.invalidateCount += 1 }
    }
}

private final class FakeTapBackend: PointerTapBackend, @unchecked Sendable {
    struct State {
        var shouldSucceed: Bool
        var createCount: Int = 0
        var lastMask: CGEventMask = 0
        var lastFallbackMask: CGEventMask = 0
        var lastHandle: FakeTapHandle?
        var lastHandler: (@Sendable (UInt32) -> PointerTapDecision)?
    }

    private let state: OSAllocatedUnfairLock<State>

    init(shouldSucceed: Bool = true) {
        self.state = OSAllocatedUnfairLock(initialState: State(shouldSucceed: shouldSucceed))
    }

    var createCount: Int { state.withLock { $0.createCount } }
    var lastMask: CGEventMask { state.withLock { $0.lastMask } }
    var lastFallbackMask: CGEventMask { state.withLock { $0.lastFallbackMask } }
    var lastHandle: FakeTapHandle? { state.withLock { $0.lastHandle } }

    func setShouldSucceed(_ value: Bool) {
        state.withLock { $0.shouldSucceed = value }
    }

    func simulateEvent(rawType: UInt32) -> PointerTapDecision? {
        let handler = state.withLock { $0.lastHandler }
        return handler?(rawType)
    }

    func createTap(
        mask: CGEventMask,
        fallbackMask: CGEventMask,
        handler: @escaping @Sendable (UInt32) -> PointerTapDecision
    ) -> (any PointerTapHandle)? {
        state.withLock { s in
            s.createCount += 1
            s.lastMask = mask
            s.lastFallbackMask = fallbackMask
            s.lastHandler = handler
            guard s.shouldSucceed else {
                return nil
            }
            let handle = FakeTapHandle()
            s.lastHandle = handle
            return handle
        }
    }
}

// MARK: - Test Suites

public enum SecurityPlatformTests {
    public static func suites() -> [TestSuite] {
        [
            policyMaskSuite(),
            policyDecisionSuite(),
            suppressorLifecycleSuite(),
        ]
    }

    private static func policyMaskSuite() -> TestSuite {
        TestSuite("PointerSuppressionPolicy.Mask", cases: [
            TestCase("maskContainsAllExpectedPointerScrollAndGestureEvents") {
                let expected: [UInt32] = [
                    CGEventType.leftMouseDown.rawValue,
                    CGEventType.leftMouseUp.rawValue,
                    CGEventType.rightMouseDown.rawValue,
                    CGEventType.rightMouseUp.rawValue,
                    CGEventType.mouseMoved.rawValue,
                    CGEventType.leftMouseDragged.rawValue,
                    CGEventType.rightMouseDragged.rawValue,
                    CGEventType.scrollWheel.rawValue,
                    CGEventType.otherMouseDown.rawValue,
                    CGEventType.otherMouseUp.rawValue,
                    CGEventType.otherMouseDragged.rawValue,
                    29, // NSEventTypeGesture
                    30, // NSEventTypeMagnify
                ]

                let mask = PointerSuppressionPolicy.eventMask
                for raw in expected {
                    let bit = CGEventMask(1) << CGEventMask(raw)
                    try expect((mask & bit) != 0, "Expected event rawValue \(raw) to be present in eventMask")
                }
                try expectEqual(PointerSuppressionPolicy.allowedEventTypeRawValues.count, expected.count)
            },

            TestCase("maskHasZeroKeyboardEventBits") {
                let forbiddenKeyboardTypes: [UInt32] = [
                    CGEventType.keyDown.rawValue,        // 10
                    CGEventType.keyUp.rawValue,          // 11
                    CGEventType.flagsChanged.rawValue,   // 12
                    14,                                  // NSSystemDefined (media/special keys)
                ]

                for mask in [PointerSuppressionPolicy.eventMask, PointerSuppressionPolicy.basePointerEventMask] {
                    for raw in forbiddenKeyboardTypes {
                        let bit = CGEventMask(1) << CGEventMask(raw)
                        try expectEqual(mask & bit, 0, "Forbidden keyboard/system bit \(raw) must NEVER be in eventMask")
                    }
                }
            },

            TestCase("exhaustive64BitMaskMatchesExactAllowedSet") {
                let mask = PointerSuppressionPolicy.eventMask
                let allowed = PointerSuppressionPolicy.allowedEventTypeRawValues
                for raw in UInt32(0)..<UInt32(64) {
                    let bitSet = (mask & (CGEventMask(1) << CGEventMask(raw))) != 0
                    try expectEqual(
                        bitSet,
                        allowed.contains(raw),
                        "Bit \(raw) presence mismatch in PointerSuppressionPolicy.eventMask"
                    )
                }
            },
        ])
    }

    private static func policyDecisionSuite() -> TestSuite {
        TestSuite("PointerSuppressionPolicy.Decision", cases: [
            TestCase("shouldSwallowRequiresEnabledAndSuppressingAndActive") {
                let move = CGEventType.mouseMoved.rawValue
                let scroll = CGEventType.scrollWheel.rawValue
                let gesture: UInt32 = 29

                for raw in [move, scroll, gesture] {
                    try expectEqual(
                        PointerSuppressionPolicy.shouldSwallow(eventTypeRawValue: raw, isEnabled: true, isSuppressing: true),
                        true
                    )
                    try expectEqual(
                        PointerSuppressionPolicy.shouldSwallow(eventTypeRawValue: raw, isEnabled: false, isSuppressing: true),
                        false
                    )
                    try expectEqual(
                        PointerSuppressionPolicy.shouldSwallow(eventTypeRawValue: raw, isEnabled: true, isSuppressing: false),
                        false
                    )
                    try expectEqual(
                        PointerSuppressionPolicy.shouldSwallow(eventTypeRawValue: raw, isEnabled: false, isSuppressing: false),
                        false
                    )
                    try expectEqual(
                        PointerSuppressionPolicy.shouldSwallow(eventTypeRawValue: raw, isEnabled: true, isSuppressing: true, isTapActive: false),
                        false
                    )
                }
            },

            TestCase("shouldSwallowNeverSwallowsKeyboardOrTapDisabledEvents") {
                let neverSwallow: [UInt32] = [
                    CGEventType.null.rawValue,
                    CGEventType.keyDown.rawValue,
                    CGEventType.keyUp.rawValue,
                    CGEventType.flagsChanged.rawValue,
                    CGEventType.tapDisabledByTimeout.rawValue,
                    CGEventType.tapDisabledByUserInput.rawValue,
                    14,
                    63,
                ]

                for raw in neverSwallow {
                    try expectEqual(
                        PointerSuppressionPolicy.shouldSwallow(eventTypeRawValue: raw, isEnabled: true, isSuppressing: true),
                        false,
                        "Event rawValue \(raw) must NEVER be swallowed"
                    )
                }
            },

            TestCase("shouldReenableTapOnlyForTapDisabledWhileEnabled") {
                let timeout = CGEventType.tapDisabledByTimeout.rawValue
                let userInput = CGEventType.tapDisabledByUserInput.rawValue
                let move = CGEventType.mouseMoved.rawValue

                try expectEqual(PointerSuppressionPolicy.shouldReenableTap(eventTypeRawValue: timeout, isEnabled: true), true)
                try expectEqual(PointerSuppressionPolicy.shouldReenableTap(eventTypeRawValue: userInput, isEnabled: true), true)
                try expectEqual(PointerSuppressionPolicy.shouldReenableTap(eventTypeRawValue: timeout, isEnabled: false), false)
                try expectEqual(PointerSuppressionPolicy.shouldReenableTap(eventTypeRawValue: userInput, isEnabled: false), false)
                try expectEqual(PointerSuppressionPolicy.shouldReenableTap(eventTypeRawValue: move, isEnabled: true), false)
            },
        ])
    }

    private static func suppressorLifecycleSuite() -> TestSuite {
        TestSuite("PointerSuppressor.Lifecycle", cases: [
            TestCase("failsOpenWhenAccessibilityUntrusted") {
                let backend = FakeTapBackend(shouldSucceed: true)
                let suppressor = PointerSuppressor(
                    accessibilityTrustedProvider: { false },
                    tapBackend: backend
                )

                try expectEqual(suppressor.isSupported, false)
                try expectEqual(suppressor.isEnabled, false)

                suppressor.setEnabled(true)
                suppressor.setSuppressing(true)

                try expectEqual(suppressor.isEnabled, false)
                try expectEqual(backend.createCount, 0, "Must not attempt tap creation without Accessibility trust")
                try expectEqual(
                    suppressor.handleIncomingEvent(rawType: CGEventType.mouseMoved.rawValue),
                    .passThrough
                )
            },

            TestCase("failsOpenWhenTapCreationFails") {
                let backend = FakeTapBackend(shouldSucceed: false)
                let suppressor = PointerSuppressor(
                    accessibilityTrustedProvider: { true },
                    tapBackend: backend
                )

                suppressor.setEnabled(true)
                suppressor.setSuppressing(true)

                try expectEqual(backend.createCount, 1)
                try expectEqual(suppressor.isSupported, false)
                try expectEqual(suppressor.isEnabled, false)
                try expectEqual(
                    suppressor.handleIncomingEvent(rawType: CGEventType.leftMouseDown.rawValue),
                    .passThrough
                )
            },

            TestCase("swallowsOnlyAllowedEventsWhenEnabledAndSuppressingAndTearsDownCleanly") {
                let backend = FakeTapBackend(shouldSucceed: true)
                let suppressor = PointerSuppressor(
                    accessibilityTrustedProvider: { true },
                    tapBackend: backend
                )

                try expectEqual(suppressor.isSupported, true)
                try expectEqual(suppressor.isEnabled, false)

                suppressor.setEnabled(true)
                try expectEqual(suppressor.isEnabled, true)
                try expectEqual(backend.createCount, 1)
                try expectEqual(backend.lastMask, PointerSuppressionPolicy.eventMask)
                let handle = try expectNotNil(backend.lastHandle)

                // Enabled, not suppressing -> pass through
                try expectEqual(backend.simulateEvent(rawType: CGEventType.mouseMoved.rawValue), .passThrough)

                // Enabled + suppressing -> swallow pointer/scroll/gesture, pass keyboard
                suppressor.setSuppressing(true)
                try expectEqual(backend.simulateEvent(rawType: CGEventType.mouseMoved.rawValue), .swallow)
                try expectEqual(backend.simulateEvent(rawType: CGEventType.scrollWheel.rawValue), .swallow)
                try expectEqual(backend.simulateEvent(rawType: 29), .swallow)
                try expectEqual(backend.simulateEvent(rawType: CGEventType.keyDown.rawValue), .passThrough)
                try expectEqual(backend.simulateEvent(rawType: CGEventType.keyUp.rawValue), .passThrough)
                try expectEqual(backend.simulateEvent(rawType: CGEventType.flagsChanged.rawValue), .passThrough)

                // Timeout / user-disabled -> reenable AND pass through (fail open)
                try expectEqual(
                    backend.simulateEvent(rawType: CGEventType.tapDisabledByTimeout.rawValue),
                    .reenableAndPassThrough
                )
                try expectEqual(
                    backend.simulateEvent(rawType: CGEventType.tapDisabledByUserInput.rawValue),
                    .reenableAndPassThrough
                )

                // Stop suppressing -> pass through
                suppressor.setSuppressing(false)
                try expectEqual(backend.simulateEvent(rawType: CGEventType.leftMouseDown.rawValue), .passThrough)

                // Settings toggle off -> tears down tap immediately and passes through
                suppressor.setSuppressing(true)
                suppressor.setEnabled(false)
                try expectEqual(suppressor.isEnabled, false)
                try expectEqual(handle.invalidateCount, 1)
                try expectEqual(backend.simulateEvent(rawType: CGEventType.mouseMoved.rawValue), .passThrough)
                try expectEqual(
                    backend.simulateEvent(rawType: CGEventType.tapDisabledByTimeout.rawValue),
                    .passThrough
                )
            },

            TestCase("concurrentStateTogglingAndEventEvaluationIsThreadSafe") {
                let backend = FakeTapBackend(shouldSucceed: true)
                let suppressor = PointerSuppressor(
                    accessibilityTrustedProvider: { true },
                    tapBackend: backend
                )
                suppressor.setEnabled(true)

                let group = DispatchGroup()
                let queue = DispatchQueue(label: "security.test.concurrent", attributes: .concurrent)
                let sawKeyboardSwallow = OSAllocatedUnfairLock(initialState: false)

                for i in 0..<8 {
                    group.enter()
                    queue.async {
                        for j in 0..<500 {
                            suppressor.setSuppressing((i + j) % 2 == 0)
                            _ = suppressor.handleIncomingEvent(rawType: CGEventType.mouseMoved.rawValue)
                            let kbd = suppressor.handleIncomingEvent(rawType: CGEventType.keyDown.rawValue)
                            if kbd == .swallow {
                                sawKeyboardSwallow.withLock { $0 = true }
                            }
                        }
                        group.leave()
                    }
                }
                group.wait()

                suppressor.setEnabled(false)
                try expectEqual(sawKeyboardSwallow.withLock { $0 }, false)
                try expectEqual(suppressor.isEnabled, false)
            },
        ])
    }
}
