import AudioToolbox
import CoreAudio
import Foundation
import MagicTrackCore
import os

/// Abstraction over CoreAudio volume/mute operations for deterministic unit testing.
public protocol CoreAudioVolumeBackend: Sendable {
    var hasScalarVolumeControl: Bool { get }
    func getVolume() -> Double?
    func setVolume(_ value: Double) -> Bool
    func isMuted() -> Bool?
    func setMuted(_ muted: Bool) -> Bool
}

/// Controls system output volume via CoreAudio (`kAudioHardwareServiceDeviceProperty_VirtualMainVolume`
/// / `kAudioDevicePropertyVolumeScalar`) with fallback to volume media keys when the active output
/// device does not expose scalar volume control.
public final class VolumeController: VolumeControlling, @unchecked Sendable {
    private static let logger = Logger(subsystem: "io.magictrack.MagicTrack", category: "VolumeController")

    private let backend: CoreAudioVolumeBackend
    private let mediaKeySender: MediaKeySending

    private let lock = NSLock()
    private var estimatedFallbackLevel: Double = 0.5

    public convenience init(mediaKeySender: MediaKeySending = MediaKeySender()) {
        self.init(backend: LiveCoreAudioVolumeBackend(), mediaKeySender: mediaKeySender)
    }

    public init(backend: CoreAudioVolumeBackend, mediaKeySender: MediaKeySending) {
        self.backend = backend
        self.mediaKeySender = mediaKeySender
    }

    public var isSupported: Bool {
        backend.hasScalarVolumeControl || mediaKeySender.isSupported
    }

    public func currentVolume() -> Double? {
        guard backend.hasScalarVolumeControl, let level = backend.getVolume(), level.isFinite else {
            return nil
        }
        return min(max(level, 0.0), 1.0)
    }

    @discardableResult
    public func setVolume(_ value: Double) -> Bool {
        guard value.isFinite else { return false }
        let clamped = min(max(value, 0.0), 1.0)
        guard backend.hasScalarVolumeControl else { return false }

        if clamped > 0, backend.isMuted() == true {
            _ = backend.setMuted(false)
        }
        return backend.setVolume(clamped)
    }

    @discardableResult
    public func adjustVolume(delta: Double) -> Double? {
        guard delta.isFinite else { return nil }

        if backend.hasScalarVolumeControl, let current = backend.getVolume(), current.isFinite {
            let target = min(max(current + delta, 0.0), 1.0)
            if setVolume(target) {
                return target
            }
        }

        // Fallback to volume media keys when the active output device lacks scalar volume control.
        guard mediaKeySender.isSupported else { return nil }
        if delta == 0 {
            lock.lock()
            let level = estimatedFallbackLevel
            lock.unlock()
            return level
        }

        let key: MediaKeyAction = delta > 0 ? .volumeUp : .volumeDown
        guard mediaKeySender.send(key) else {
            Self.logger.debug("Volume fallback media key send failed")
            return nil
        }
        lock.lock()
        estimatedFallbackLevel = min(max(estimatedFallbackLevel + delta, 0.0), 1.0)
        let updated = estimatedFallbackLevel
        lock.unlock()
        return updated
    }

    @discardableResult
    public func toggleMute() -> Bool {
        if let muted = backend.isMuted(), backend.setMuted(!muted) {
            return true
        }
        if mediaKeySender.isSupported {
            return mediaKeySender.send(.mute)
        }
        return false
    }
}

private final class LiveCoreAudioVolumeBackend: CoreAudioVolumeBackend, @unchecked Sendable {
    private static let logger = Logger(subsystem: "io.magictrack.MagicTrack", category: "LiveCoreAudioVolumeBackend")
    private static let deviceCacheTTL: TimeInterval = 1.0

    private let cacheLock = NSLock()
    private var cachedDeviceId: AudioDeviceID?
    private var cachedHasScalar: Bool = false
    private var cachedDeviceTimestamp: TimeInterval = 0

    var hasScalarVolumeControl: Bool {
        guard let device = defaultOutputDevice() else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        cacheLock.lock()
        if cachedDeviceId == device && cachedDeviceTimestamp > 0 && (now - cachedDeviceTimestamp) < Self.deviceCacheTTL {
            let result = cachedHasScalar
            cacheLock.unlock()
            return result
        }
        cacheLock.unlock()

        let settable = isPropertySettable(device: device, selector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume, element: kAudioObjectPropertyElementMain)
            || isPropertySettable(device: device, selector: kAudioDevicePropertyVolumeScalar, element: kAudioObjectPropertyElementMain)
            || isPropertySettable(device: device, selector: kAudioDevicePropertyVolumeScalar, element: 1)
            || isPropertySettable(device: device, selector: kAudioDevicePropertyVolumeScalar, element: 2)

        cacheLock.lock()
        cachedDeviceId = device
        cachedHasScalar = settable
        cachedDeviceTimestamp = now
        cacheLock.unlock()
        return settable
    }

    func getVolume() -> Double? {
        guard let device = defaultOutputDevice() else { return nil }

        if let virtual = readFloat32(device: device, selector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume, element: kAudioObjectPropertyElementMain) {
            return Double(virtual)
        }
        if let mainScalar = readFloat32(device: device, selector: kAudioDevicePropertyVolumeScalar, element: kAudioObjectPropertyElementMain) {
            return Double(mainScalar)
        }

        let channels = [UInt32(1), UInt32(2)].compactMap {
            readFloat32(device: device, selector: kAudioDevicePropertyVolumeScalar, element: $0)
        }
        guard !channels.isEmpty else { return nil }
        let average = channels.reduce(0, +) / Float32(channels.count)
        return Double(average)
    }

    func setVolume(_ value: Double) -> Bool {
        guard let device = defaultOutputDevice(), value.isFinite else { return false }
        let scalar = Float32(min(max(value, 0.0), 1.0))

        if isPropertySettable(device: device, selector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume, element: kAudioObjectPropertyElementMain) {
            return writeFloat32(device: device, selector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume, element: kAudioObjectPropertyElementMain, value: scalar)
        }
        if isPropertySettable(device: device, selector: kAudioDevicePropertyVolumeScalar, element: kAudioObjectPropertyElementMain) {
            return writeFloat32(device: device, selector: kAudioDevicePropertyVolumeScalar, element: kAudioObjectPropertyElementMain, value: scalar)
        }

        var wroteAny = false
        for channel: UInt32 in [1, 2] {
            if isPropertySettable(device: device, selector: kAudioDevicePropertyVolumeScalar, element: channel),
               writeFloat32(device: device, selector: kAudioDevicePropertyVolumeScalar, element: channel, value: scalar)
            {
                wroteAny = true
            }
        }
        return wroteAny
    }

    func isMuted() -> Bool? {
        guard let device = defaultOutputDevice() else { return nil }
        for element: UInt32 in [kAudioObjectPropertyElementMain, 1, 2] {
            if let value = readUInt32(device: device, selector: kAudioDevicePropertyMute, element: element) {
                return value != 0
            }
        }
        return nil
    }

    func setMuted(_ muted: Bool) -> Bool {
        guard let device = defaultOutputDevice() else { return false }
        let raw: UInt32 = muted ? 1 : 0

        if isPropertySettable(device: device, selector: kAudioDevicePropertyMute, element: kAudioObjectPropertyElementMain) {
            return writeUInt32(device: device, selector: kAudioDevicePropertyMute, element: kAudioObjectPropertyElementMain, value: raw)
        }

        var wroteAny = false
        for channel: UInt32 in [1, 2] {
            if isPropertySettable(device: device, selector: kAudioDevicePropertyMute, element: channel),
               writeUInt32(device: device, selector: kAudioDevicePropertyMute, element: channel, value: raw)
            {
                wroteAny = true
            }
        }
        return wroteAny
    }

    private func defaultOutputDevice() -> AudioDeviceID? {
        let now = ProcessInfo.processInfo.systemUptime
        cacheLock.lock()
        if let cached = cachedDeviceId, cachedDeviceTimestamp > 0, (now - cachedDeviceTimestamp) < Self.deviceCacheTTL {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        var deviceId = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceId
        )
        guard status == noErr, deviceId != kAudioObjectUnknown else {
            Self.logger.debug("No default CoreAudio output device available")
            cacheLock.lock()
            cachedDeviceId = nil
            cachedDeviceTimestamp = 0
            cacheLock.unlock()
            return nil
        }
        return deviceId
    }

    private func isPropertySettable(device: AudioDeviceID, selector: AudioObjectPropertySelector, element: AudioObjectPropertyElement) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: element
        )
        guard AudioObjectHasProperty(device, &address) else { return false }
        var settable = DarwinBoolean(false)
        let status = AudioObjectIsPropertySettable(device, &address, &settable)
        return status == noErr && settable.boolValue
    }

    private func readFloat32(device: AudioDeviceID, selector: AudioObjectPropertySelector, element: AudioObjectPropertyElement) -> Float32? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: element
        )
        guard AudioObjectHasProperty(device, &address) else { return nil }
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }

    private func writeFloat32(device: AudioDeviceID, selector: AudioObjectPropertySelector, element: AudioObjectPropertyElement, value: Float32) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: element
        )
        var mutable = value
        let size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectSetPropertyData(device, &address, 0, nil, size, &mutable) == noErr
    }

    private func readUInt32(device: AudioDeviceID, selector: AudioObjectPropertySelector, element: AudioObjectPropertyElement) -> UInt32? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: element
        )
        guard AudioObjectHasProperty(device, &address) else { return nil }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }

    private func writeUInt32(device: AudioDeviceID, selector: AudioObjectPropertySelector, element: AudioObjectPropertyElement, value: UInt32) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: element
        )
        var mutable = value
        let size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectSetPropertyData(device, &address, 0, nil, size, &mutable) == noErr
    }
}
