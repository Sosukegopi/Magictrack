import CoreGraphics
import Foundation
import MagicTrackCore
import os

/// Abstraction over built-in display brightness access for deterministic testing.
public protocol BuiltInBrightnessBackend: Sendable {
    var isAvailable: Bool { get }
    func getBrightness() -> Double?
    func setBrightness(_ value: Double) -> Bool
}

/// Controls built-in display brightness via dynamically loaded `DisplayServices.framework`,
/// external monitor brightness via `DDCControlling`, and falls back to brightness media keys.
public final class BrightnessController: BrightnessControlling, @unchecked Sendable {
    private static let logger = Logger(subsystem: "io.magictrack.MagicTrack", category: "BrightnessController")

    private let builtInBackend: BuiltInBrightnessBackend
    private let ddc: DDCControlling
    private let fallbackKeyPoster: @Sendable (Bool) -> Bool
    private let fallbackAvailable: Bool

    private let lock = NSLock()
    private var _externalDDCEnabled: Bool
    private var estimatedFallbackLevel: Double = 0.5
    private let asyncExternalDDC: Bool
    private let ddcQueue = DispatchQueue(label: "io.magictrack.MagicTrack.ddc", qos: .userInitiated)
    private var pendingDDCDelta: Double = 0
    private var ddcFlushScheduled: Bool = false

    public convenience init(
        ddc: DDCControlling = DDCController(),
        mediaKeySender: MediaKeySender = MediaKeySender(),
        externalDDCEnabled: Bool = true
    ) {
        self.init(
            builtInBackend: DisplayServicesBackend(),
            ddc: ddc,
            externalDDCEnabled: externalDDCEnabled,
            fallbackAvailable: mediaKeySender.isSupported,
            asyncExternalDDC: true,
            fallbackKeyPoster: { isUp in
                mediaKeySender.sendNXKey(isUp ? MediaKeySender.nxKeyBrightnessUp : MediaKeySender.nxKeyBrightnessDown)
            }
        )
    }

    public init(
        builtInBackend: BuiltInBrightnessBackend,
        ddc: DDCControlling,
        externalDDCEnabled: Bool = true,
        fallbackAvailable: Bool = true,
        asyncExternalDDC: Bool = false,
        fallbackKeyPoster: @escaping @Sendable (Bool) -> Bool = { _ in false }
    ) {
        self.builtInBackend = builtInBackend
        self.ddc = ddc
        self._externalDDCEnabled = externalDDCEnabled
        self.fallbackAvailable = fallbackAvailable
        self.asyncExternalDDC = asyncExternalDDC
        self.fallbackKeyPoster = fallbackKeyPoster
    }

    public var externalDDCEnabled: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _externalDDCEnabled
        }
        set {
            lock.lock()
            _externalDDCEnabled = newValue
            lock.unlock()
        }
    }

    public var isSupported: Bool {
        builtInBackend.isAvailable || (externalDDCEnabled && ddc.isSupported) || fallbackAvailable
    }

    public var externalDDCSupported: Bool {
        ddc.isSupported
    }

    public func currentBrightness() -> Double? {
        if builtInBackend.isAvailable, let value = builtInBackend.getBrightness() {
            return min(max(value, 0.0), 1.0)
        }
        return nil
    }

    @discardableResult
    public func setBrightness(_ value: Double) -> Bool {
        guard value.isFinite else { return false }
        let clamped = min(max(value, 0.0), 1.0)
        if builtInBackend.isAvailable {
            return builtInBackend.setBrightness(clamped)
        }
        return false
    }

    @discardableResult
    public func adjustBrightness(delta: Double) -> Double? {
        guard delta.isFinite else { return nil }

        var builtInResult: Double?
        if builtInBackend.isAvailable, let current = builtInBackend.getBrightness() {
            let target = min(max(current + delta, 0.0), 1.0)
            if builtInBackend.setBrightness(target) {
                builtInResult = target
            }
        }

        var ddcResult: Double?
        if externalDDCEnabled && ddc.isSupported {
            if asyncExternalDDC && builtInResult != nil {
                enqueueCoalescedDDC(delta: delta)
            } else {
                ddcResult = ddc.adjustExternalBrightness(delta: delta)
            }
        }

        if let builtInResult {
            return builtInResult
        }
        if let ddcResult {
            return ddcResult
        }

        guard fallbackAvailable else { return nil }
        if delta == 0 {
            lock.lock()
            let level = estimatedFallbackLevel
            lock.unlock()
            return level
        }

        guard fallbackKeyPoster(delta > 0) else {
            Self.logger.debug("Brightness fallback key post failed")
            return nil
        }
        lock.lock()
        estimatedFallbackLevel = min(max(estimatedFallbackLevel + delta, 0.0), 1.0)
        let updated = estimatedFallbackLevel
        lock.unlock()
        return updated
    }

    /// Coalesces rapid 120 Hz brightness deltas onto a background DDC queue so slow I2C writes
    /// never stall the multitouch serial queue.
    private func enqueueCoalescedDDC(delta: Double) {
        lock.lock()
        pendingDDCDelta += delta
        let shouldSchedule = !ddcFlushScheduled
        if shouldSchedule {
            ddcFlushScheduled = true
        }
        lock.unlock()

        guard shouldSchedule else { return }
        ddcQueue.async { [weak self] in
            guard let self else { return }
            while true {
                self.lock.lock()
                let batch = self.pendingDDCDelta
                self.pendingDDCDelta = 0
                if abs(batch) <= 1e-9 {
                    self.ddcFlushScheduled = false
                    self.lock.unlock()
                    return
                }
                self.lock.unlock()
                _ = self.ddc.adjustExternalBrightness(delta: batch)
            }
        }
    }
}

/// Loads `DisplayServicesGetBrightness` and `DisplayServicesSetBrightness` strictly via `dlopen`/`dlsym`.
private final class DisplayServicesBackend: BuiltInBrightnessBackend, @unchecked Sendable {
    private typealias GetBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightnessFn = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let logger = Logger(subsystem: "io.magictrack.MagicTrack", category: "DisplayServicesBackend")

    private let handle: UnsafeMutableRawPointer?
    private let getFn: GetBrightnessFn?
    private let setFn: SetBrightnessFn?
    private let cacheLock = NSLock()
    private var cachedDisplayId: CGDirectDisplayID?

    init() {
        let dl = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
        self.handle = dl
        if let dl {
            let getSym = dlsym(dl, "DisplayServicesGetBrightness")
            let setSym = dlsym(dl, "DisplayServicesSetBrightness")
            self.getFn = getSym.map { unsafeBitCast($0, to: GetBrightnessFn.self) }
            self.setFn = setSym.map { unsafeBitCast($0, to: SetBrightnessFn.self) }
        } else {
            self.getFn = nil
            self.setFn = nil
            Self.logger.info("DisplayServices.framework unavailable")
        }
    }

    deinit {
        if let handle {
            dlclose(handle)
        }
    }

    var isAvailable: Bool {
        guard let getFn, setFn != nil, let displayId = cachedOrDiscoveredBuiltInDisplayId() else { return false }
        var value: Float = 0
        if getFn(displayId, &value) == 0 {
            return true
        }
        invalidateDisplayCache()
        guard let refreshed = cachedOrDiscoveredBuiltInDisplayId() else { return false }
        return getFn(refreshed, &value) == 0
    }

    func getBrightness() -> Double? {
        guard let getFn, let displayId = cachedOrDiscoveredBuiltInDisplayId() else { return nil }
        var value: Float = 0
        if getFn(displayId, &value) == 0, value.isFinite {
            return min(max(Double(value), 0.0), 1.0)
        }
        invalidateDisplayCache()
        guard let refreshed = cachedOrDiscoveredBuiltInDisplayId(),
              getFn(refreshed, &value) == 0,
              value.isFinite
        else {
            return nil
        }
        return min(max(Double(value), 0.0), 1.0)
    }

    func setBrightness(_ value: Double) -> Bool {
        guard let setFn, value.isFinite, let displayId = cachedOrDiscoveredBuiltInDisplayId() else { return false }
        let clamped = Float(min(max(value, 0.0), 1.0))
        if setFn(displayId, clamped) == 0 {
            return true
        }
        invalidateDisplayCache()
        guard let refreshed = cachedOrDiscoveredBuiltInDisplayId() else { return false }
        return setFn(refreshed, clamped) == 0
    }

    private func cachedOrDiscoveredBuiltInDisplayId() -> CGDirectDisplayID? {
        cacheLock.lock()
        if let cached = cachedDisplayId {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        let discovered = discoverBuiltInDisplayId()
        cacheLock.lock()
        cachedDisplayId = discovered
        cacheLock.unlock()
        return discovered
    }

    private func invalidateDisplayCache() {
        cacheLock.lock()
        cachedDisplayId = nil
        cacheLock.unlock()
    }

    private func discoverBuiltInDisplayId() -> CGDirectDisplayID? {
        var displayCount: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &displayCount) == .success, displayCount > 0 else {
            return nil
        }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        guard CGGetOnlineDisplayList(displayCount, &displays, &displayCount) == .success else {
            return nil
        }
        for displayId in displays.prefix(Int(displayCount)) where CGDisplayIsBuiltin(displayId) != 0 {
            return displayId
        }
        return nil
    }
}
