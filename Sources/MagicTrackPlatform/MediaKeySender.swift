import AppKit
import CoreGraphics
import Foundation
import MagicTrackCore
import os

/// Synthesizes macOS system-defined media and hardware control key events.
public final class MediaKeySender: MediaKeySending, @unchecked Sendable {
    private static let logger = Logger(subsystem: "io.magictrack.MagicTrack", category: "MediaKeySender")

    // Standard IOKit/hidsystem NX_KEYTYPE_* constants (stable across macOS 13-26).
    public static let nxKeySoundUp: Int32 = 0
    public static let nxKeySoundDown: Int32 = 1
    public static let nxKeyBrightnessUp: Int32 = 2
    public static let nxKeyBrightnessDown: Int32 = 3
    public static let nxKeyMute: Int32 = 7
    public static let nxKeyPlay: Int32 = 16
    public static let nxKeyNext: Int32 = 17
    public static let nxKeyPrevious: Int32 = 18
    public static let nxKeyFastForward: Int32 = 19
    public static let nxKeyRewind: Int32 = 20

    private static let auxControlButtonsSubtype: Int16 = 8

    private let supported: Bool
    private let poster: @Sendable (Int32) -> Bool

    public convenience init() {
        self.init(supported: true, poster: { Self.postLiveNXKey($0) })
    }

    public init(supported: Bool = true, poster: @escaping @Sendable (Int32) -> Bool) {
        self.supported = supported
        self.poster = poster
    }

    public var isSupported: Bool {
        supported
    }

    @discardableResult
    public func send(_ key: MediaKeyAction) -> Bool {
        guard supported else { return false }
        return poster(Self.nxKeyType(for: key))
    }

    /// Sends a raw `NX_KEYTYPE_*` auxiliary control key event (e.g. brightness up/down).
    @discardableResult
    public func sendNXKey(_ nxKeyType: Int32) -> Bool {
        guard supported else { return false }
        return poster(nxKeyType)
    }

    public static func nxKeyType(for action: MediaKeyAction) -> Int32 {
        switch action {
        case .playPause: return nxKeyPlay
        case .next: return nxKeyNext
        case .previous: return nxKeyPrevious
        case .mute: return nxKeyMute
        case .volumeUp: return nxKeySoundUp
        case .volumeDown: return nxKeySoundDown
        case .rewind: return nxKeyRewind
        case .fastForward: return nxKeyFastForward
        }
    }

    private static func postLiveNXKey(_ nxKeyType: Int32) -> Bool {
        let downPosted = postSystemDefinedEvent(nxKeyType: nxKeyType, isKeyDown: true)
        let upPosted = postSystemDefinedEvent(nxKeyType: nxKeyType, isKeyDown: false)
        if !(downPosted && upPosted) {
            logger.debug("Failed to post media key event")
            return false
        }
        return true
    }

    private static func postSystemDefinedEvent(nxKeyType: Int32, isKeyDown: Bool) -> Bool {
        let keyState = isKeyDown ? 0x0A : 0x0B
        let flags: UInt = isKeyDown ? 0xA00 : 0xB00
        let data1 = (Int(nxKeyType) << 16) | (keyState << 8)

        guard let event = NSEvent.otherEvent(
            with: .systemDefined,
            location: .zero,
            modifierFlags: NSEvent.ModifierFlags(rawValue: flags),
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: auxControlButtonsSubtype,
            data1: data1,
            data2: -1
        ),
            let cgEvent = event.cgEvent
        else {
            return false
        }
        cgEvent.post(tap: .cghidEventTap)
        return true
    }
}
