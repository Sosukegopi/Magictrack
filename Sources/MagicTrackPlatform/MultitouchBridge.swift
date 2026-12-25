import CoreFoundation
import Darwin
import Dispatch
import Foundation
import MagicTrackCore
import os

/// Raw C callback signature for `MultitouchSupport.framework`.
private typealias MTContactCallback = @convention(c) (
    UnsafeMutableRawPointer?,
    UnsafeRawPointer?,
    Int32,
    Double,
    Int32
) -> Int32

private typealias MTDeviceCreateListFn = @convention(c) () -> Unmanaged<CFArray>?
private typealias MTRegisterCallbackFn = @convention(c) (UnsafeMutableRawPointer, MTContactCallback) -> Void
private typealias MTUnregisterCallbackFn = @convention(c) (UnsafeMutableRawPointer, MTContactCallback) -> Void
private typealias MTDeviceStartFn = @convention(c) (UnsafeMutableRawPointer, Int32) -> Void
private typealias MTDeviceStopFn = @convention(c) (UnsafeMutableRawPointer) -> Void

/// Routes C multitouch callbacks to per-device serial queues without capturing Swift context.
private final class MultitouchCallbackHub: @unchecked Sendable {
    static let shared = MultitouchCallbackHub()

    struct Target {
        let queue: DispatchQueue
        let handler: @Sendable (TouchFrame) -> Void
        var lastWasEmpty: Bool = false
    }

    private let lock = NSLock()
    private var targets: [UInt: Target] = [:]

    func register(deviceKey: UInt, queue: DispatchQueue, handler: @escaping @Sendable (TouchFrame) -> Void) {
        lock.lock()
        targets[deviceKey] = Target(queue: queue, handler: handler, lastWasEmpty: false)
        lock.unlock()
    }

    func unregister(deviceKey: UInt) {
        lock.lock()
        targets.removeValue(forKey: deviceKey)
        lock.unlock()
    }

    /// Returns the delivery target if this frame should be dispatched, deduplicating consecutive
    /// zero-contact idle frames so idle hardware never floods the delivery queue.
    func targetForDispatch(deviceKey: UInt, isEmptyFrame: Bool) -> (queue: DispatchQueue, handler: @Sendable (TouchFrame) -> Void)? {
        lock.lock()
        guard var target = targets[deviceKey] else {
            lock.unlock()
            return nil
        }
        if isEmptyFrame && target.lastWasEmpty {
            lock.unlock()
            return nil
        }
        target.lastWasEmpty = isEmptyFrame
        targets[deviceKey] = target
        lock.unlock()
        return (target.queue, target.handler)
    }
}

private let mtContactCallbackTrampoline: MTContactCallback = { device, data, numFingers, timestamp, _ in
    guard let device else { return 0 }
    let key = UInt(bitPattern: device)
    let isEmpty = numFingers <= 0 || data == nil
    guard let target = MultitouchCallbackHub.shared.targetForDispatch(deviceKey: key, isEmptyFrame: isEmpty) else {
        return 0
    }

    let touches = isEmpty
        ? []
        : MultitouchBridge.parseContacts(rawPointer: data, count: Int(numFingers))
    let frame = TouchFrame(
        timestamp: timestamp.isFinite ? timestamp : 0,
        deviceId: UInt64(key),
        touches: touches
    )

    target.queue.async {
        target.handler(frame)
    }
    return 0
}

/// Bridges Apple's private `MultitouchSupport.framework` purely via `dlopen`/`dlsym`.
///
/// - Never links `MultitouchSupport.framework` at build time.
/// - Fails gracefully (`isSupported == false`, `start` returns `false`) if symbols or devices are unavailable.
/// - Preserves native bottom-left normalized coordinates (`y` pointing UP — never flipped).
/// - Normalizes pressure into `0...1` and never logs touch data.
public final class MultitouchBridge: MultitouchProviding, @unchecked Sendable {
    public static let defaultFrameworkPath =
        "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"

    /// Exact byte stride of the 64-bit `MTTouch` C struct in `MultitouchSupport.framework`.
    public static let rawContactStride = 96
    private static let maxContactsPerFrame = 64
    private static let pressureNormalizationDivisor = 2.5

    private struct ResolvedSymbols {
        let createList: MTDeviceCreateListFn
        let registerCallback: MTRegisterCallbackFn
        let unregisterCallback: MTUnregisterCallbackFn
        let deviceStart: MTDeviceStartFn
        let deviceStop: MTDeviceStopFn
    }

    private let logger = Logger(subsystem: "io.magictrack.MagicTrack", category: "MultitouchBridge")
    private let lock = NSLock()
    private let deliveryQueue: DispatchQueue
    private let dlHandle: UnsafeMutableRawPointer?
    private let symbols: ResolvedSymbols?

    private var retainedDeviceArray: CFArray?
    private var activeDevices: [UnsafeMutableRawPointer] = []
    private var running = false

    public init(
        frameworkPath: String = MultitouchBridge.defaultFrameworkPath,
        queueLabel: String = "io.magictrack.MagicTrack.multitouch"
    ) {
        self.deliveryQueue = DispatchQueue(label: queueLabel, qos: .userInteractive)

        guard let handle = dlopen(frameworkPath, RTLD_LAZY | RTLD_LOCAL) else {
            self.dlHandle = nil
            self.symbols = nil
            logger.info("MultitouchSupport unavailable at path: \(frameworkPath, privacy: .private)")
            return
        }

        let sCreate = dlsym(handle, "MTDeviceCreateList")
        let sReg = dlsym(handle, "MTRegisterContactFrameCallback")
        let sUnreg = dlsym(handle, "MTUnregisterContactFrameCallback")
        let sStart = dlsym(handle, "MTDeviceStart")
        let sStop = dlsym(handle, "MTDeviceStop")

        guard let sCreate, let sReg, let sUnreg, let sStart, let sStop else {
            dlclose(handle)
            self.dlHandle = nil
            self.symbols = nil
            logger.error("MultitouchSupport missing required symbols; disabling bridge")
            return
        }

        self.dlHandle = handle
        self.symbols = ResolvedSymbols(
            createList: unsafeBitCast(sCreate, to: MTDeviceCreateListFn.self),
            registerCallback: unsafeBitCast(sReg, to: MTRegisterCallbackFn.self),
            unregisterCallback: unsafeBitCast(sUnreg, to: MTUnregisterCallbackFn.self),
            deviceStart: unsafeBitCast(sStart, to: MTDeviceStartFn.self),
            deviceStop: unsafeBitCast(sStop, to: MTDeviceStopFn.self)
        )
    }

    deinit {
        stop()
        if let handle = dlHandle {
            dlclose(handle)
        }
    }

    /// True if all `MultitouchSupport` symbols resolved via `dlsym`.
    public var symbolsLoaded: Bool {
        symbols != nil
    }

    public var isSupported: Bool {
        lock.lock()
        if running && !activeDevices.isEmpty {
            lock.unlock()
            return true
        }
        let resolved = symbols
        lock.unlock()

        guard let resolved else { return false }
        guard let list = resolved.createList()?.takeRetainedValue() else { return false }
        return CFArrayGetCount(list) > 0
    }

    public var isRunning: Bool {
        lock.lock()
        let value = running
        lock.unlock()
        return value
    }

    @discardableResult
    public func start(handler: @escaping @Sendable (TouchFrame) -> Void) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        guard let resolved = symbols else {
            logger.info("Cannot start MultitouchBridge: symbols unavailable")
            return false
        }

        if running {
            stopLocked()
        }

        guard let list = resolved.createList()?.takeRetainedValue() else {
            logger.info("Cannot start MultitouchBridge: MTDeviceCreateList returned nil")
            return false
        }

        let count = CFArrayGetCount(list)
        guard count > 0 else {
            logger.info("Cannot start MultitouchBridge: no multitouch devices detected")
            return false
        }

        var devices: [UnsafeMutableRawPointer] = []
        devices.reserveCapacity(count)
        for index in 0..<count {
            if let raw = CFArrayGetValueAtIndex(list, index) {
                let devicePtr = UnsafeMutableRawPointer(mutating: raw)
                devices.append(devicePtr)
            }
        }

        guard !devices.isEmpty else {
            return false
        }

        retainedDeviceArray = list
        activeDevices = devices
        running = true

        for device in devices {
            let key = UInt(bitPattern: device)
            MultitouchCallbackHub.shared.register(deviceKey: key, queue: deliveryQueue, handler: handler)
            resolved.registerCallback(device, mtContactCallbackTrampoline)
            resolved.deviceStart(device, 0)
        }

        logger.info("MultitouchBridge started with \(devices.count, privacy: .private) device(s)")
        return true
    }

    public func stop() {
        lock.lock()
        defer { lock.unlock() }
        stopLocked()
    }

    private func stopLocked() {
        guard running else { return }
        if let resolved = symbols {
            for device in activeDevices {
                resolved.unregisterCallback(device, mtContactCallbackTrampoline)
                resolved.deviceStop(device)
                MultitouchCallbackHub.shared.unregister(deviceKey: UInt(bitPattern: device))
            }
        } else {
            for device in activeDevices {
                MultitouchCallbackHub.shared.unregister(deviceKey: UInt(bitPattern: device))
            }
        }
        let stoppedCount = activeDevices.count
        activeDevices.removeAll()
        retainedDeviceArray = nil
        running = false
        logger.info("MultitouchBridge stopped (\(stoppedCount, privacy: .private) device(s))")
    }

    // MARK: - Raw Contact Parsing (Unit-Testable)

    /// Parses a contiguous array of 96-byte `MTTouch` structs without flipping `y`.
    public static func parseContacts(rawPointer: UnsafeRawPointer?, count: Int) -> [Touch] {
        guard let rawPointer, count > 0 else { return [] }
        let safeCount = min(count, maxContactsPerFrame)
        var touches: [Touch] = []
        touches.reserveCapacity(safeCount)

        for idx in 0..<safeCount {
            let base = rawPointer.advanced(by: idx * rawContactStride)
            let identifier = Int(base.loadUnaligned(fromByteOffset: 16, as: Int32.self))
            let rawState = Int(base.loadUnaligned(fromByteOffset: 20, as: Int32.self))
            let posX = base.loadUnaligned(fromByteOffset: 32, as: Float.self)
            let posY = base.loadUnaligned(fromByteOffset: 36, as: Float.self)
            let velX = base.loadUnaligned(fromByteOffset: 40, as: Float.self)
            let velY = base.loadUnaligned(fromByteOffset: 44, as: Float.self)
            let size = base.loadUnaligned(fromByteOffset: 48, as: Float.self)
            let density = base.loadUnaligned(fromByteOffset: 92, as: Float.self)

            let state = TouchState(multitouchState: rawState) ?? .notTouching
            let position = Point2D(
                x: posX.isFinite ? Double(posX) : 0,
                y: posY.isFinite ? Double(posY) : 0
            )
            let velocity = Point2D(
                x: velX.isFinite ? Double(velX) : 0,
                y: velY.isFinite ? Double(velY) : 0
            )
            let normalizedSize = size.isFinite ? max(0.0, Double(size)) : 0.0
            let pressure = normalizePressure(density: density, size: size)

            touches.append(
                Touch(
                    id: identifier,
                    position: position,
                    velocity: velocity,
                    pressure: pressure,
                    size: normalizedSize,
                    state: state
                )
            )
        }
        return touches
    }

    /// Normalizes raw `MultitouchSupport` density/size into `0...1`.
    public static func normalizePressure(density: Float, size: Float) -> Double {
        let raw: Double
        if density.isFinite && density > 0 {
            raw = Double(density)
        } else if size.isFinite && size > 0 {
            raw = Double(size)
        } else {
            return 0.0
        }
        return min(1.0, max(0.0, raw / pressureNormalizationDivisor))
    }
}
