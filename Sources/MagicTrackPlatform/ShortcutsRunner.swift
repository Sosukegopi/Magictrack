import Foundation
import MagicTrackCore
import os

/// Result of invoking `/usr/bin/shortcuts`.
public struct ShortcutsExecutionResult: Equatable, Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let timedOut: Bool

    public init(exitCode: Int32, stdout: String, timedOut: Bool = false) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.timedOut = timedOut
    }
}

/// Runs Shortcuts.app workflows via `/usr/bin/shortcuts` with an explicit argv array.
///
/// Security invariants:
/// - Invokes `/usr/bin/shortcuts` directly (never through a command interpreter).
/// - Validates shortcut names with `ActionKind.isValidShortcutName` before execution.
/// - Verifies the requested name appears verbatim in `listShortcuts()` before running.
/// - Enforces a timeout so a hung shortcut cannot stall the app.
public final class ShortcutsRunner: ShortcutsRunning, @unchecked Sendable {
    public static let executablePath = "/usr/bin/shortcuts"
    public static let maxStdoutBytes = 1_048_576

    private static let logger = Logger(subsystem: "io.magictrack.MagicTrack", category: "ShortcutsRunner")

    private let supportedCheck: @Sendable () -> Bool
    private let executor: @Sendable ([String], TimeInterval) -> ShortcutsExecutionResult?
    private let listTimeout: TimeInterval
    private let runTimeout: TimeInterval

    public convenience init(listTimeout: TimeInterval = 5.0, runTimeout: TimeInterval = 15.0) {
        self.init(
            listTimeout: listTimeout,
            runTimeout: runTimeout,
            supportedCheck: { FileManager.default.isExecutableFile(atPath: Self.executablePath) },
            executor: { Self.executeShortcutsCLI(arguments: $0, timeout: $1) }
        )
    }

    public init(
        listTimeout: TimeInterval = 5.0,
        runTimeout: TimeInterval = 15.0,
        supportedCheck: @escaping @Sendable () -> Bool,
        executor: @escaping @Sendable ([String], TimeInterval) -> ShortcutsExecutionResult?
    ) {
        self.listTimeout = max(0.1, listTimeout)
        self.runTimeout = max(0.1, runTimeout)
        self.supportedCheck = supportedCheck
        self.executor = executor
    }

    public var isSupported: Bool {
        supportedCheck()
    }

    public func listShortcuts() -> [String] {
        guard isSupported else { return [] }
        guard let result = executor(["list"], listTimeout), !result.timedOut, result.exitCode == 0 else {
            Self.logger.debug("Failed to enumerate Shortcuts list")
            return []
        }

        var seen = Set<String>()
        var names: [String] = []
        for rawLine in result.stdout.split(whereSeparator: \.isNewline) {
            let candidate = String(rawLine).trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            guard ActionKind.isValidShortcutName(candidate), seen.insert(candidate).inserted else {
                continue
            }
            names.append(candidate)
        }
        return names
    }

    @discardableResult
    public func runShortcut(named name: String) -> Bool {
        guard isSupported else { return false }
        guard ActionKind.isValidShortcutName(name) else {
            Self.logger.warning("Rejected invalid shortcut name \(name, privacy: .private)")
            return false
        }

        let allowed = Set(listShortcuts())
        guard allowed.contains(name) else {
            Self.logger.info("Refused to run unlisted shortcut \(name, privacy: .private)")
            return false
        }

        guard let result = executor(["run", name], runTimeout) else {
            return false
        }
        if result.timedOut {
            Self.logger.warning("Shortcut timed out: \(name, privacy: .private)")
            return false
        }
        return result.exitCode == 0
    }

    private static func minimalEnvironment() -> [String: String] {
        var env: [String: String] = ["PATH": "/usr/bin:/bin"]
        let current = ProcessInfo.processInfo.environment
        for key in ["HOME", "USER", "LOGNAME", "TMPDIR"] {
            if let value = current[key] {
                env[key] = value
            }
        }
        return env
    }

    private static func executeShortcutsCLI(arguments: [String], timeout: TimeInterval) -> ShortcutsExecutionResult? {
        let captureStdout = arguments.first == "list"

        let task = Process()
        task.executableURL = URL(fileURLWithPath: executablePath)
        task.arguments = arguments
        task.environment = minimalEnvironment()
        task.standardInput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice

        let stdoutPipe: Pipe? = captureStdout ? Pipe() : nil
        task.standardOutput = stdoutPipe ?? FileHandle.nullDevice

        let doneSemaphore = DispatchSemaphore(value: 0)
        task.terminationHandler = { _ in
            doneSemaphore.signal()
        }

        do {
            try task.run()
        } catch {
            logger.error("Failed to launch shortcuts tool: \(error.localizedDescription, privacy: .private)")
            return nil
        }

        let outputBox = DataBox()
        let readGroup = DispatchGroup()
        if let readHandle = stdoutPipe?.fileHandleForReading {
            readGroup.enter()
            DispatchQueue.global(qos: .utility).async {
                var buffer = Data()
                let chunkSize = 16_384
                while true {
                    let chunk = (try? readHandle.read(upToCount: chunkSize)) ?? nil
                    guard let chunk, !chunk.isEmpty else { break }
                    let remaining = maxStdoutBytes - buffer.count
                    if remaining > 0 {
                        buffer.append(chunk.prefix(remaining))
                    }
                    // Continue draining without storing if output exceeds cap so child does not block on SIGPIPE.
                }
                try? readHandle.close()
                outputBox.set(buffer)
                readGroup.leave()
            }
        }

        let waitResult = doneSemaphore.wait(timeout: .now() + timeout)
        if waitResult == .timedOut {
            if task.isRunning {
                let pid = task.processIdentifier
                task.terminate()
                if doneSemaphore.wait(timeout: .now() + 0.5) == .timedOut, task.isRunning, pid > 0 {
                    _ = Darwin.kill(pid, SIGKILL)
                    _ = doneSemaphore.wait(timeout: .now() + 0.5)
                }
            }
            return ShortcutsExecutionResult(exitCode: -1, stdout: "", timedOut: true)
        }

        if captureStdout {
            _ = readGroup.wait(timeout: .now() + 1.0)
        }
        let stdoutString = captureStdout ? (String(data: outputBox.get(), encoding: .utf8) ?? "") : ""
        return ShortcutsExecutionResult(exitCode: task.terminationStatus, stdout: stdoutString, timedOut: false)
    }
}

private final class DataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func set(_ value: Data) {
        lock.lock()
        data = value
        lock.unlock()
    }

    func get() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return data
    }
}
