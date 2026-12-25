import Foundation
import IOKit
import MagicTrackCore
import ObjectiveC.runtime
import os

/// Abstraction over keyboard backlight hardware access for unit testing.
public protocol KeyboardBacklightBackend: Sendable {
    var isAvailable: Bool { get }
    func getLevel() -> Double?
    func setLevel(_ value: Double) -> Bool
}

/// Best-effort keyboard backlight controller.
///
/// Uses dynamically loaded `CoreBrightness.framework` (`KeyboardBrightnessClient`) first,
/// falling back to IOKit `AppleLMUController`. Reports `isSupported == false` cleanly on
/// Macs without a built-in backlit keyboard or when private interfaces are unavailable.
public final class KeyboardBacklightController: KeyboardBacklightControlling, @unchecked Sendable {
    private let backend: KeyboardBacklightBackend

    public convenience init() {
        let coreBrightness = CoreBrightnessKeyboardBackend()
        if coreBrightness.isAvailable {
            self.init(backend: coreBrightness)
        } else {
            self.init(backend: AppleLMUKeyboardBackend())
        }
    }

    public init(backend: KeyboardBacklightBackend) {
        self.backend = backend
    }

    public var isSupported: Bool {
        backend.isAvailable
    }

    public func currentLevel() -> Double? {
        guard backend.isAvailable, let level = backend.getLevel(), level.isFinite else {
            return nil
        }
        return min(max(level, 0.0), 1.0)
    }

    @discardableResult
    public func adjustLevel(delta: Double) -> Double? {
        guard backend.isAvailable, delta.isFinite else { return nil }
        guard let current = backend.getLevel(), current.isFinite else { return nil }
        let target = min(max(current + delta, 0.0), 1.0)
        guard backend.setLevel(target) else { return nil }
        return target
    }
}

private final class CoreBrightnessKeyboardBackend: KeyboardBacklightBackend, @unchecked Sendable {
    private typealias CopyIDsIMP = @convention(c) (AnyObject, Selector) -> Unmanaged<NSArray>?
    private typealias GetBrightnessIMP = @convention(c) (AnyObject, Selector, UInt64) -> Float
    private typealias SetBrightnessIMP = @convention(c) (AnyObject, Selector, Float, UInt64) -> ObjCBool

    private static let logger = Logger(subsystem: "io.magictrack.MagicTrack", category: "CoreBrightnessKeyboardBackend")

    private let lock = NSLock()
    private let handle: UnsafeMutableRawPointer?
    private let client: NSObject?
    private let keyboardId: UInt64?
    private let getBrightnessImp: GetBrightnessIMP?
    private let setBrightnessImp: SetBrightnessIMP?

    private static let copyIDsSelector = NSSelectorFromString("copyKeyboardBacklightIDs")
    private static let getSelector = NSSelectorFromString("brightnessForKeyboard:")
    private static let setSelector = NSSelectorFromString("setBrightness:forKeyboard:")

    init() {
        let dl = dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY)
        self.handle = dl

        guard dl != nil,
              let cls = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type
        else {
            self.client = nil
            self.keyboardId = nil
            self.getBrightnessImp = nil
            self.setBrightnessImp = nil
            return
        }

        let instance = cls.init()
        guard instance.responds(to: Self.getSelector),
              instance.responds(to: Self.setSelector),
              let getMethod = class_getInstanceMethod(cls, Self.getSelector),
              let setMethod = class_getInstanceMethod(cls, Self.setSelector)
        else {
            self.client = nil
            self.keyboardId = nil
            self.getBrightnessImp = nil
            self.setBrightnessImp = nil
            return
        }

        let getImp = unsafeBitCast(method_getImplementation(getMethod), to: GetBrightnessIMP.self)
        let setImp = unsafeBitCast(method_getImplementation(setMethod), to: SetBrightnessIMP.self)

        var detectedId: UInt64?
        if instance.responds(to: Self.copyIDsSelector),
           let copyMethod = class_getInstanceMethod(cls, Self.copyIDsSelector)
        {
            let copyImp = unsafeBitCast(method_getImplementation(copyMethod), to: CopyIDsIMP.self)
            if let ids = copyImp(instance, Self.copyIDsSelector)?.takeRetainedValue() as? [NSNumber],
               let first = ids.first
            {
                detectedId = first.uint64Value
            }
        }

        if let kbId = detectedId {
            let probe = getImp(instance, Self.getSelector, kbId)
            if probe.isFinite && probe >= 0 {
                self.client = instance
                self.keyboardId = kbId
                self.getBrightnessImp = getImp
                self.setBrightnessImp = setImp
                return
            }
        }

        Self.logger.info("No backlit keyboard detected via CoreBrightness")
        self.client = nil
        self.keyboardId = nil
        self.getBrightnessImp = nil
        self.setBrightnessImp = nil
    }

    deinit {
        if let handle {
            dlclose(handle)
        }
    }

    var isAvailable: Bool {
        client != nil && keyboardId != nil && getBrightnessImp != nil && setBrightnessImp != nil
    }

    func getLevel() -> Double? {
        lock.lock()
        defer { lock.unlock() }
        guard let client, let keyboardId, let getBrightnessImp else { return nil }
        let value = getBrightnessImp(client, Self.getSelector, keyboardId)
        guard value.isFinite, value >= 0 else { return nil }
        return min(max(Double(value), 0.0), 1.0)
    }

    func setLevel(_ value: Double) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let client, let keyboardId, let setBrightnessImp, value.isFinite else { return false }
        let clamped = Float(min(max(value, 0.0), 1.0))
        return setBrightnessImp(client, Self.setSelector, clamped, keyboardId).boolValue
    }
}

private final class AppleLMUKeyboardBackend: KeyboardBacklightBackend, @unchecked Sendable {
    private static let kGetLEDBrightnessID: UInt32 = 1
    private static let kSetLEDBrightnessID: UInt32 = 2
    private static let maxRawLevel: Double = 0xFFF

    private let lock = NSLock()
    private let connect: io_connect_t

    init() {
        guard let matching = IOServiceMatching("AppleLMUController") else {
            self.connect = 0
            return
        }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else {
            self.connect = 0
            return
        }
        defer { IOObjectRelease(service) }

        var opened: io_connect_t = 0
        if IOServiceOpen(service, mach_task_self_, 0, &opened) == KERN_SUCCESS {
            self.connect = opened
        } else {
            self.connect = 0
        }
    }

    deinit {
        if connect != 0 {
            IOServiceClose(connect)
        }
    }

    var isAvailable: Bool {
        connect != 0
    }

    func getLevel() -> Double? {
        lock.lock()
        defer { lock.unlock() }
        guard connect != 0 else { return nil }

        var output: UInt64 = 0
        var outputCount: UInt32 = 1
        let input: UInt64 = 0
        let status = IOConnectCallScalarMethod(
            connect,
            Self.kGetLEDBrightnessID,
            [input],
            1,
            &output,
            &outputCount
        )
        guard status == KERN_SUCCESS else { return nil }
        return min(max(Double(output) / Self.maxRawLevel, 0.0), 1.0)
    }

    func setLevel(_ value: Double) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard connect != 0, value.isFinite else { return false }

        let raw = UInt64((min(max(value, 0.0), 1.0) * Self.maxRawLevel).rounded())
        var output: UInt64 = 0
        var outputCount: UInt32 = 1
        let inputs: [UInt64] = [0, raw]
        let status = IOConnectCallScalarMethod(
            connect,
            Self.kSetLEDBrightnessID,
            inputs,
            UInt32(inputs.count),
            &output,
            &outputCount
        )
        return status == KERN_SUCCESS
    }
}
