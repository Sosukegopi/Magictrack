import Foundation
import MagicTrackCore
import os

public enum TouchFrameRecorderError: Error, Equatable, Sendable {
    case alreadyRecording
    case invalidDestination
}

/// Opt-in diagnostics recorder that captures `TouchFrame`s in memory up to a hard cap
/// and writes a JSON array only to an explicitly user-chosen file URL when stopped.
///
/// Never writes or records silently unless `startRecording(to:)` was explicitly called.
/// Uses `LocalFileSystem.writeAtomicData` to enforce `O_NOFOLLOW`, symlink refusal, and
/// `0o600` permissions before atomic rename.
public final class TouchFrameRecorder: TouchFrameRecording, @unchecked Sendable {
    public static let defaultMaxFrames = 10_000

    private let logger = Logger(subsystem: "io.magictrack.MagicTrack", category: "TouchFrameRecorder")
    private let lock = NSLock()
    private let maxFrames: Int

    private var recording = false
    private var destinationURL: URL?
    private var frames: [TouchFrame] = []

    public init(maxFrames: Int = TouchFrameRecorder.defaultMaxFrames) {
        self.maxFrames = max(1, maxFrames)
    }

    public var isRecording: Bool {
        lock.lock()
        let active = recording
        lock.unlock()
        return active
    }

    public var recordedFrameCount: Int {
        lock.lock()
        let count = frames.count
        lock.unlock()
        return count
    }

    public func startRecording(to url: URL) throws {
        guard url.isFileURL else {
            throw TouchFrameRecorderError.invalidDestination
        }

        let parent = url.deletingLastPathComponent()
        let fileSystem = LocalFileSystem(directoryURL: parent)
        if fileSystem.isSymlink(at: url) {
            throw ConfigStoreError.symlinkNotAllowed(path: url.path)
        }
        if fileSystem.isSymlink(at: parent) {
            throw ConfigStoreError.symlinkNotAllowed(path: parent.path)
        }

        lock.lock()
        defer { lock.unlock() }

        guard !recording else {
            throw TouchFrameRecorderError.alreadyRecording
        }

        destinationURL = url
        frames.removeAll(keepingCapacity: true)
        recording = true
        logger.info("TouchFrameRecorder started")
    }

    public func record(frame: TouchFrame) {
        lock.lock()
        if recording && frames.count < maxFrames {
            frames.append(frame)
        }
        lock.unlock()
    }

    public func stopRecording() throws {
        let snapshot: [TouchFrame]
        let outputURL: URL?

        lock.lock()
        guard recording else {
            lock.unlock()
            return
        }
        snapshot = frames
        outputURL = destinationURL
        frames.removeAll()
        destinationURL = nil
        recording = false
        lock.unlock()

        guard let url = outputURL else { return }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(snapshot)

        let parent = url.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: parent.path) {
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        }

        let fileSystem = LocalFileSystem(directoryURL: parent)
        try fileSystem.writeAtomicData(data, to: url, permissions: 0o600)
        logger.info("TouchFrameRecorder saved \(snapshot.count, privacy: .private) frame(s)")
    }
}
