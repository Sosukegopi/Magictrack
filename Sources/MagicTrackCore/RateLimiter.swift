import Foundation

/// Thread-safe per-key cooldown and global token-bucket rate limiter.
public final class RateLimiter: @unchecked Sendable {
    private let lock = NSLock()
    private let clock: ClockProviding

    private var cooldownMs: Int
    private var maxActionsPerSecond: Int
    private var tokens: Double
    private var lastRefillTime: Double?
    private var lastAllowedByKey: [String: Double] = [:]

    private static let maxTrackedKeys = 256

    public init(
        cooldownMs: Int = 150,
        maxActionsPerSecond: Int = 10,
        clock: ClockProviding = SystemClock()
    ) {
        self.cooldownMs = max(0, cooldownMs)
        self.maxActionsPerSecond = max(1, maxActionsPerSecond)
        self.tokens = Double(max(1, maxActionsPerSecond))
        self.clock = clock
    }

    /// Updates cooldown and global throughput limits dynamically (e.g. after config edits).
    public func updateLimits(cooldownMs: Int, maxActionsPerSecond: Int) {
        lock.lock()
        defer { lock.unlock() }
        self.cooldownMs = max(0, cooldownMs)
        self.maxActionsPerSecond = max(1, maxActionsPerSecond)
        self.tokens = min(self.tokens, Double(self.maxActionsPerSecond))
    }

    /// Returns `true` if an action for `key` is permitted now; consumes a global token and
    /// records the key timestamp only when both limits allow the action.
    public func allow(key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return evaluateLocked(key: key, cooldownMs: cooldownMs, maxActionsPerSecond: maxActionsPerSecond)
    }

    /// Evaluates rate limiting using explicit per-call limits without mutating the defaults.
    public func allow(key: String, cooldownMs overrideCooldownMs: Int, maxActionsPerSecond overrideMaxPerSec: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return evaluateLocked(
            key: key,
            cooldownMs: max(0, overrideCooldownMs),
            maxActionsPerSecond: max(1, overrideMaxPerSec)
        )
    }

    /// Clears all recorded cooldown timestamps and refills the token bucket.
    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        lastAllowedByKey.removeAll()
        lastRefillTime = nil
        tokens = Double(maxActionsPerSecond)
    }

    private func evaluateLocked(key: String, cooldownMs effectiveCooldown: Int, maxActionsPerSecond effectiveRate: Int) -> Bool {
        let now = clock.now()
        let capacity = Double(effectiveRate)

        if let lastRefill = lastRefillTime {
            let elapsed = max(0.0, now - lastRefill)
            tokens = min(capacity, tokens + elapsed * capacity)
            lastRefillTime = now
        } else {
            tokens = capacity
            lastRefillTime = now
        }

        // Check per-key cooldown first without mutating token bucket.
        if effectiveCooldown > 0, let lastForKey = lastAllowedByKey[key] {
            let cooldownSeconds = Double(effectiveCooldown) / 1000.0
            let elapsedForKey = now - lastForKey
            if elapsedForKey < cooldownSeconds - 1e-9 {
                return false
            }
        }

        // Check global token bucket.
        guard tokens >= 1.0 - 1e-9 else {
            return false
        }

        // Both checks passed: commit consumption.
        tokens = max(0.0, tokens - 1.0)
        lastAllowedByKey[key] = now

        if lastAllowedByKey.count > Self.maxTrackedKeys {
            pruneStaleKeysLocked(now: now, cooldownSeconds: Double(effectiveCooldown) / 1000.0)
        }
        return true
    }

    private func pruneStaleKeysLocked(now: Double, cooldownSeconds: Double) {
        let cutoff = now - max(cooldownSeconds, 5.0)
        lastAllowedByKey = lastAllowedByKey.filter { $0.value >= cutoff }
    }
}
