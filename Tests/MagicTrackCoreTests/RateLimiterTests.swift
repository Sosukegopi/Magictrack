import Foundation
import MagicTrackCore
import MagicTrackTestKit

private final class FakeClock: ClockProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Double

    init(_ start: Double = 100.0) {
        self.current = start
    }

    func now() -> Double {
        lock.lock()
        let t = current
        lock.unlock()
        return t
    }

    func advance(by seconds: Double) {
        lock.lock()
        current += seconds
        lock.unlock()
    }
}

public enum RateLimiterTests {
    public static func suites() -> [TestSuite] {
        [
            TestSuite("RateLimiter", cases: [
                TestCase("perKeyCooldownBlocksUntilElapsed") {
                    let clock = FakeClock(10.0)
                    let limiter = RateLimiter(cooldownMs: 200, maxActionsPerSecond: 10, clock: clock)

                    try expect(limiter.allow(key: "btn.0"))
                    clock.advance(by: 0.10)
                    try expect(!limiter.allow(key: "btn.0"), "Should block within cooldown")
                    clock.advance(by: 0.09)
                    try expect(!limiter.allow(key: "btn.0"), "Should block just before cooldown")
                    clock.advance(by: 0.02)
                    try expect(limiter.allow(key: "btn.0"), "Should allow after cooldown")
                },
                TestCase("cooldownRejectionDoesNotConsumeGlobalTokens") {
                    let clock = FakeClock(10.0)
                    let limiter = RateLimiter(cooldownMs: 500, maxActionsPerSecond: 2, clock: clock)

                    try expect(limiter.allow(key: "a"))
                    // Repeated rejected calls to "a" must not drain the 2nd global token
                    for _ in 0..<5 {
                        try expect(!limiter.allow(key: "a"))
                    }
                    try expect(limiter.allow(key: "b"), "Global token must still be available for another key")
                    try expect(!limiter.allow(key: "c"), "Global bucket should now be exhausted")
                },
                TestCase("globalTokenBucketCapsAndRefills") {
                    let clock = FakeClock(50.0)
                    let limiter = RateLimiter(cooldownMs: 0, maxActionsPerSecond: 3, clock: clock)

                    try expect(limiter.allow(key: "k1"))
                    try expect(limiter.allow(key: "k2"))
                    try expect(limiter.allow(key: "k3"))
                    try expect(!limiter.allow(key: "k4"), "4th immediate call should be rate-limited")

                    // Advance 0.34s -> refills ~1.02 tokens (rate = 3/sec)
                    clock.advance(by: 0.34)
                    try expect(limiter.allow(key: "k4"), "Should refill 1 token after ~1/3 sec")
                    try expect(!limiter.allow(key: "k5"))

                    // Full refill after 2 seconds caps at capacity (3)
                    clock.advance(by: 2.0)
                    try expect(limiter.allow(key: "k5"))
                    try expect(limiter.allow(key: "k6"))
                    try expect(limiter.allow(key: "k7"))
                    try expect(!limiter.allow(key: "k8"))
                },
                TestCase("updateLimitsAndOverrideAndReset") {
                    let clock = FakeClock(1.0)
                    let limiter = RateLimiter(cooldownMs: 100, maxActionsPerSecond: 1, clock: clock)

                    try expect(limiter.allow(key: "x"))
                    try expect(!limiter.allow(key: "y"))

                    limiter.updateLimits(cooldownMs: 50, maxActionsPerSecond: 5)
                    clock.advance(by: 0.5)
                    try expect(limiter.allow(key: "x"))
                    try expect(!limiter.allow(key: "x", cooldownMs: 500, maxActionsPerSecond: 5))

                    limiter.reset()
                    try expect(limiter.allow(key: "x"))
                },
                TestCase("manyKeysPruneCleanly") {
                    let clock = FakeClock(0.0)
                    let limiter = RateLimiter(cooldownMs: 10, maxActionsPerSecond: 50, clock: clock)
                    for i in 0..<300 {
                        clock.advance(by: 0.05)
                        try expect(limiter.allow(key: "key.\(i)"))
                    }
                },
            ])
        ]
    }
}
