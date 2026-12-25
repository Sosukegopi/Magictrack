import CoreGraphics
import Foundation
import IOKit
import MagicTrackCore
import os

#if arch(x86_64)
import IOKit.i2c
#endif

/// Pure DDC/CI packet framing and VCP reply parsing helpers.
public enum DDCPacket: Sendable {
    public static let vcpBrightness: UInt8 = 0x10
    public static let slaveAddress: UInt32 = 0x37
    public static let hostAddress: UInt32 = 0x51
    public static let sourceWriteByte: UInt8 = 0x6E // (0x37 << 1)
    public static let hostByte: UInt8 = 0x51
    public static let replyDestByte: UInt8 = 0x50

    public struct VCPReading: Equatable, Sendable {
        public let current: UInt16
        public let maximum: UInt16

        public init(current: UInt16, maximum: UInt16) {
            self.current = current
            self.maximum = maximum
        }

        public var normalized: Double {
            guard maximum > 0 else { return 0 }
            return min(max(Double(current) / Double(maximum), 0), 1)
        }
    }

    /// Encodes a DDC/CI Set VCP Feature payload (bytes written after slave + host address).
    public static func setVCPPayload(code: UInt8, value: UInt16) -> [UInt8] {
        let high = UInt8((value >> 8) & 0xFF)
        let low = UInt8(value & 0xFF)
        var packet: [UInt8] = [0x84, 0x03, code, high, low]
        var checksum: UInt8 = sourceWriteByte ^ hostByte
        for byte in packet {
            checksum ^= byte
        }
        packet.append(checksum)
        return packet
    }

    /// Encodes a DDC/CI Get VCP Feature payload (bytes written after slave + host address).
    public static func getVCPPayload(code: UInt8) -> [UInt8] {
        var packet: [UInt8] = [0x82, 0x01, code]
        var checksum: UInt8 = sourceWriteByte ^ hostByte
        for byte in packet {
            checksum ^= byte
        }
        packet.append(checksum)
        return packet
    }

    /// Parses an 11+ byte DDC/CI VCP Feature Reply packet and validates its checksum.
    public static func parseVCPReply(_ bytes: [UInt8], expectedCode: UInt8) -> VCPReading? {
        guard bytes.count >= 11 else { return nil }
        guard bytes[0] == sourceWriteByte else { return nil }
        guard (bytes[1] & 0x7F) >= 8 else { return nil }
        guard bytes[2] == 0x02 else { return nil }
        guard bytes[3] == 0x00 else { return nil }
        guard bytes[4] == expectedCode else { return nil }

        var expectedChecksum: UInt8 = replyDestByte
        for index in 0..<10 {
            expectedChecksum ^= bytes[index]
        }
        guard expectedChecksum == bytes[10] else { return nil }

        let maximum = (UInt16(bytes[6]) << 8) | UInt16(bytes[7])
        let current = (UInt16(bytes[8]) << 8) | UInt16(bytes[9])
        guard maximum > 0 else { return nil }
        return VCPReading(current: min(current, maximum), maximum: maximum)
    }

    /// Converts a normalized 0...1 brightness value into a raw VCP value for `maximum`.
    public static func rawValue(forNormalized value: Double, maximum: UInt16 = 100) -> UInt16 {
        guard maximum > 0, value.isFinite else { return 0 }
        let clamped = min(max(value, 0.0), 1.0)
        return UInt16((clamped * Double(maximum)).rounded())
    }
}

/// Abstraction over hardware DDC/CI transport for testability.
public protocol DDCTransporting: Sendable {
    var isAvailable: Bool { get }
    func displayIdentifiers() -> [String]
    func readBrightness(displayId: String) -> DDCPacket.VCPReading?
    func writeBrightness(displayId: String, rawValue: UInt16) -> Bool
}

/// Controls external display brightness via DDC/CI (VCP code 0x10).
///
/// - On Apple Silicon (`arm64`): dynamically loads `IOAVServiceCreateWithService`,
///   `IOAVServiceReadI2C`, and `IOAVServiceWriteI2C` from IOKit via `dlopen`/`dlsym`.
/// - On Intel (`x86_64`): uses `IOFramebuffer` I2C (`IOI2CSendRequest`).
public final class DDCController: DDCControlling, @unchecked Sendable {
    private static let logger = Logger(subsystem: "io.magictrack.MagicTrack", category: "DDCController")

    private let transport: DDCTransporting
    private let lock = NSLock()
    private var cachedLevels: [String: (level: Double, maximum: UInt16)] = [:]

    public convenience init() {
        #if arch(arm64)
        self.init(transport: Arm64DDCTransport())
        #elseif arch(x86_64)
        self.init(transport: IntelDDCTransport())
        #else
        self.init(transport: UnavailableDDCTransport())
        #endif
    }

    public init(transport: DDCTransporting) {
        self.transport = transport
    }

    public var isSupported: Bool {
        transport.isAvailable && !transport.displayIdentifiers().isEmpty
    }

    public func connectedDisplayCount() -> Int {
        guard transport.isAvailable else { return 0 }
        return transport.displayIdentifiers().count
    }

    @discardableResult
    public func adjustExternalBrightness(delta: Double) -> Double? {
        guard delta.isFinite, transport.isAvailable else { return nil }
        let ids = transport.displayIdentifiers()
        guard !ids.isEmpty else { return nil }

        var firstResult: Double?
        for displayId in ids {
            let baseline = currentOrCachedReading(for: displayId)
            let targetLevel = min(max(baseline.level + delta, 0.0), 1.0)
            let raw = DDCPacket.rawValue(forNormalized: targetLevel, maximum: baseline.maximum)

            if transport.writeBrightness(displayId: displayId, rawValue: raw) {
                lock.lock()
                cachedLevels[displayId] = (level: targetLevel, maximum: baseline.maximum)
                lock.unlock()
                if firstResult == nil {
                    firstResult = targetLevel
                }
            } else {
                Self.logger.debug("DDC write failed for external display \(displayId, privacy: .private)")
            }
        }
        return firstResult
    }

    private func currentOrCachedReading(for displayId: String) -> (level: Double, maximum: UInt16) {
        lock.lock()
        let cached = cachedLevels[displayId]
        lock.unlock()

        if let cached {
            return cached
        }
        if let reading = transport.readBrightness(displayId: displayId) {
            let entry = (level: reading.normalized, maximum: reading.maximum)
            lock.lock()
            cachedLevels[displayId] = entry
            lock.unlock()
            return entry
        }
        return (level: 0.5, maximum: 100)
    }
}

private struct UnavailableDDCTransport: DDCTransporting {
    var isAvailable: Bool { false }
    func displayIdentifiers() -> [String] { [] }
    func readBrightness(displayId: String) -> DDCPacket.VCPReading? { nil }
    func writeBrightness(displayId: String, rawValue: UInt16) -> Bool { false }
}

#if arch(arm64)
private final class Arm64DDCTransport: DDCTransporting, @unchecked Sendable {
    private typealias CreateWithServiceFn = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<AnyObject>?
    private typealias ReadI2CFn = @convention(c) (AnyObject, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn
    private typealias WriteI2CFn = @convention(c) (AnyObject, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn

    private static let logger = Logger(subsystem: "io.magictrack.MagicTrack", category: "Arm64DDCTransport")

    private let handle: UnsafeMutableRawPointer?
    private let createWithService: CreateWithServiceFn?
    private let readI2C: ReadI2CFn?
    private let writeI2C: WriteI2CFn?
    private let ioLock = NSLock()
    private var cachedServices: [(id: String, avService: AnyObject)] = []
    private var lastEnumerationTime: TimeInterval = 0
    private static let cacheTTL: TimeInterval = 2.0

    init() {
        let dl = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY)
        self.handle = dl
        if let dl {
            let createSym = dlsym(dl, "IOAVServiceCreateWithService")
            let readSym = dlsym(dl, "IOAVServiceReadI2C")
            let writeSym = dlsym(dl, "IOAVServiceWriteI2C")
            self.createWithService = createSym.map { unsafeBitCast($0, to: CreateWithServiceFn.self) }
            self.readI2C = readSym.map { unsafeBitCast($0, to: ReadI2CFn.self) }
            self.writeI2C = writeSym.map { unsafeBitCast($0, to: WriteI2CFn.self) }
        } else {
            self.createWithService = nil
            self.readI2C = nil
            self.writeI2C = nil
        }

        if !isAvailable {
            Self.logger.info("IOAVService DDC symbols unavailable on this host")
        }
    }

    deinit {
        if let handle {
            dlclose(handle)
        }
    }

    var isAvailable: Bool {
        createWithService != nil && readI2C != nil && writeI2C != nil
    }

    func displayIdentifiers() -> [String] {
        guard isAvailable else { return [] }
        ioLock.lock()
        defer { ioLock.unlock() }
        return cachedOrEnumeratedServicesLocked().map(\.id)
    }

    func readBrightness(displayId: String) -> DDCPacket.VCPReading? {
        guard let readI2C, let writeI2C else { return nil }
        ioLock.lock()
        defer { ioLock.unlock() }

        guard let service = serviceForIdentifierLocked(displayId) else { return nil }
        var request = DDCPacket.getVCPPayload(code: DDCPacket.vcpBrightness)
        let writeStatus = request.withUnsafeMutableBytes { buf -> IOReturn in
            guard let base = buf.baseAddress else { return kIOReturnBadArgument }
            return writeI2C(service, DDCPacket.slaveAddress, DDCPacket.hostAddress, base, UInt32(buf.count))
        }
        guard writeStatus == kIOReturnSuccess else {
            lastEnumerationTime = 0
            return nil
        }

        usleep(40_000)

        var reply = [UInt8](repeating: 0, count: 12)
        let readStatus = reply.withUnsafeMutableBytes { buf -> IOReturn in
            guard let base = buf.baseAddress else { return kIOReturnBadArgument }
            return readI2C(service, DDCPacket.slaveAddress, 0, base, UInt32(buf.count))
        }
        guard readStatus == kIOReturnSuccess else {
            lastEnumerationTime = 0
            return nil
        }
        return DDCPacket.parseVCPReply(reply, expectedCode: DDCPacket.vcpBrightness)
    }

    func writeBrightness(displayId: String, rawValue: UInt16) -> Bool {
        guard let writeI2C else { return false }
        ioLock.lock()
        defer { ioLock.unlock() }

        guard let service = serviceForIdentifierLocked(displayId) else { return false }
        var payload = DDCPacket.setVCPPayload(code: DDCPacket.vcpBrightness, value: rawValue)
        for attempt in 0..<2 {
            let status = payload.withUnsafeMutableBytes { buf -> IOReturn in
                guard let base = buf.baseAddress else { return kIOReturnBadArgument }
                return writeI2C(service, DDCPacket.slaveAddress, DDCPacket.hostAddress, base, UInt32(buf.count))
            }
            if status == kIOReturnSuccess {
                usleep(10_000)
                return true
            }
            if attempt == 0 {
                usleep(20_000)
            }
        }
        lastEnumerationTime = 0
        return false
    }

    private func serviceForIdentifierLocked(_ displayId: String) -> AnyObject? {
        cachedOrEnumeratedServicesLocked().first(where: { $0.id == displayId })?.avService
    }

    private func cachedOrEnumeratedServicesLocked() -> [(id: String, avService: AnyObject)] {
        let now = ProcessInfo.processInfo.systemUptime
        if lastEnumerationTime > 0 && (now - lastEnumerationTime) < Self.cacheTTL {
            return cachedServices
        }
        let fresh = enumerateExternalServices()
        cachedServices = fresh
        lastEnumerationTime = now
        return fresh
    }

    private func enumerateExternalServices() -> [(id: String, avService: AnyObject)] {
        guard let createWithService else { return [] }
        guard let matching = IOServiceMatching("DCPAVServiceProxy") else { return [] }

        var iterator: io_iterator_t = 0
        let status = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)
        guard status == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }

        var results: [(id: String, avService: AnyObject)] = []
        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            defer {
                IOObjectRelease(entry)
                entry = IOIteratorNext(iterator)
            }

            let locationRef = IORegistryEntryCreateCFProperty(
                entry,
                "Location" as CFString,
                kCFAllocatorDefault,
                0
            )
            if let location = locationRef?.takeRetainedValue() as? String, location == "Embedded" {
                continue
            }

            var registryId: UInt64 = 0
            IORegistryEntryGetRegistryEntryID(entry, &registryId)

            if let unmanaged = createWithService(kCFAllocatorDefault, entry) {
                let avService = unmanaged.takeRetainedValue()
                results.append((id: "av-\(registryId)", avService: avService))
            }
        }
        return results
    }
}
#elseif arch(x86_64)
private final class IntelDDCTransport: DDCTransporting, @unchecked Sendable {
    private static let logger = Logger(subsystem: "io.magictrack.MagicTrack", category: "IntelDDCTransport")
    private let ioLock = NSLock()

    var isAvailable: Bool { true }

    func displayIdentifiers() -> [String] {
        enumerateExternalFramebuffers().map(\.id)
    }

    func readBrightness(displayId: String) -> DDCPacket.VCPReading? {
        ioLock.lock()
        defer { ioLock.unlock() }

        guard let target = findFramebuffer(id: displayId) else { return nil }
        defer { IOObjectRelease(target) }

        return withI2CConnect(framebuffer: target) { connect in
            var sendBuf = [DDCPacket.hostByte] + DDCPacket.getVCPPayload(code: DDCPacket.vcpBrightness)
            var replyBuf = [UInt8](repeating: 0, count: 12)
            var request = IOI2CRequest()
            request.commFlags = 0
            request.sendAddress = UInt32(DDCPacket.sourceWriteByte)
            request.sendTransactionType = IOOptionBits(kIOI2CSimpleTransactionType)
            request.replyAddress = UInt32(DDCPacket.sourceWriteByte | 0x01)
            request.replyTransactionType = IOOptionBits(kIOI2CDDCciReplyTransactionType)
            request.minReplyDelay = 40_000_000 // 40ms in nanoseconds

            let ok = sendBuf.withUnsafeMutableBytes { sendPtr in
                replyBuf.withUnsafeMutableBytes { replyPtr in
                    guard let sBase = sendPtr.baseAddress, let rBase = replyPtr.baseAddress else { return false }
                    request.sendBuffer = vm_address_t(UInt(bitPattern: sBase))
                    request.sendBytes = UInt32(sendPtr.count)
                    request.replyBuffer = vm_address_t(UInt(bitPattern: rBase))
                    request.replyBytes = UInt32(replyPtr.count)
                    return IOI2CSendRequest(connect, IOOptionBits(0), &request) == kIOReturnSuccess
                        && request.result == kIOReturnSuccess
                }
            }
            guard ok else { return nil }
            return DDCPacket.parseVCPReply(replyBuf, expectedCode: DDCPacket.vcpBrightness)
        }
    }

    func writeBrightness(displayId: String, rawValue: UInt16) -> Bool {
        ioLock.lock()
        defer { ioLock.unlock() }

        guard let target = findFramebuffer(id: displayId) else { return false }
        defer { IOObjectRelease(target) }

        return withI2CConnect(framebuffer: target) { connect in
            var sendBuf = [DDCPacket.hostByte] + DDCPacket.setVCPPayload(code: DDCPacket.vcpBrightness, value: rawValue)
            var request = IOI2CRequest()
            request.commFlags = 0
            request.sendAddress = UInt32(DDCPacket.sourceWriteByte)
            request.sendTransactionType = IOOptionBits(kIOI2CSimpleTransactionType)
            request.replyTransactionType = IOOptionBits(kIOI2CNoTransactionType)

            return sendBuf.withUnsafeMutableBytes { sendPtr in
                guard let sBase = sendPtr.baseAddress else { return false }
                request.sendBuffer = vm_address_t(UInt(bitPattern: sBase))
                request.sendBytes = UInt32(sendPtr.count)
                return IOI2CSendRequest(connect, IOOptionBits(0), &request) == kIOReturnSuccess
                    && request.result == kIOReturnSuccess
            }
        } ?? false
    }

    private func withI2CConnect<T>(framebuffer: io_service_t, body: (IOI2CConnectRef) -> T?) -> T? {
        var busCount: IOItemCount = 0
        guard IOFBGetI2CInterfaceCount(framebuffer, &busCount) == kIOReturnSuccess, busCount > 0 else {
            return nil
        }
        var interface: io_service_t = 0
        guard IOFBCopyI2CInterfaceForBus(framebuffer, 0, &interface) == kIOReturnSuccess, interface != 0 else {
            return nil
        }
        defer { IOObjectRelease(interface) }

        var connect: IOI2CConnectRef?
        guard IOI2CInterfaceOpen(interface, IOOptionBits(0), &connect) == kIOReturnSuccess,
              let connect
        else {
            return nil
        }
        defer { IOI2CInterfaceClose(connect, IOOptionBits(0)) }
        return body(connect)
    }

    private func findFramebuffer(id: String) -> io_service_t? {
        guard let matching = IOServiceMatching("IOFramebuffer") else { return nil }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }

        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            var registryId: UInt64 = 0
            IORegistryEntryGetRegistryEntryID(entry, &registryId)
            if "fb-\(registryId)" == id {
                return entry
            }
            IOObjectRelease(entry)
            entry = IOIteratorNext(iterator)
        }
        return nil
    }

    private func enumerateExternalFramebuffers() -> [(id: String, registryId: UInt64)] {
        guard let matching = IOServiceMatching("IOFramebuffer") else { return [] }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return []
        }
        defer { IOObjectRelease(iterator) }

        var results: [(id: String, registryId: UInt64)] = []
        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            defer {
                IOObjectRelease(entry)
                entry = IOIteratorNext(iterator)
            }
            var busCount: IOItemCount = 0
            guard IOFBGetI2CInterfaceCount(entry, &busCount) == kIOReturnSuccess, busCount > 0 else {
                continue
            }
            let builtInRef = IORegistryEntryCreateCFProperty(
                entry,
                "IOBuiltin" as CFString,
                kCFAllocatorDefault,
                0
            )
            if let isBuiltIn = builtInRef?.takeRetainedValue() as? Bool, isBuiltIn {
                continue
            }
            var registryId: UInt64 = 0
            IORegistryEntryGetRegistryEntryID(entry, &registryId)
            results.append((id: "fb-\(registryId)", registryId: registryId))
        }
        return results
    }
}
#endif
