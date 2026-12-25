import Foundation

// MARK: - Errors & Results

/// Security and I/O errors surfaced by `ConfigStore` and `LocalFileSystem`.
public enum ConfigStoreError: Error, Equatable, Sendable, CustomStringConvertible {
    case symlinkNotAllowed(path: String)
    case fileTooLarge(bytes: UInt64, maxBytes: UInt64)
    case notARegularFile(path: String)
    case notADirectory(path: String)
    case permissionVerificationFailed(path: String, expected: Int, actual: Int)
    case ioFailed(operation: String, path: String, detail: String)

    public var description: String {
        switch self {
        case .symlinkNotAllowed(let path):
            return "Refused symlink at '\(path)'"
        case .fileTooLarge(let bytes, let maxBytes):
            return "Config size \(bytes) bytes exceeds maximum allowed \(maxBytes) bytes"
        case .notARegularFile(let path):
            return "Expected a regular file at '\(path)'"
        case .notADirectory(let path):
            return "Expected a directory at '\(path)'"
        case .permissionVerificationFailed(let path, let expected, let actual):
            let expStr = String(expected, radix: 8)
            let actStr = String(actual, radix: 8)
            return "Permission verification failed at '\(path)' (expected 0o\(expStr), got 0o\(actStr))"
        case .ioFailed(let operation, let path, let detail):
            return "I/O error during \(operation) at '\(path)': \(detail)"
        }
    }
}

/// Optional extension for `FileSystemProviding` implementations that expose direct symlink checks.
/// `LocalFileSystem` conforms to this protocol; fakes in tests may also conform.
public protocol SymlinkCheckingFileSystem: FileSystemProviding {
    func isSymlink(at url: URL) -> Bool
}

/// Outcome of `ConfigStore.load()`, including corruption recovery details for UI/Diagnostics.
public struct ConfigLoadResult: Equatable, Sendable {
    public let config: MagicTrackConfig
    public let recoveredFromCorruption: Bool
    public let backupURL: URL?
    public let warning: String?
    public let loadedFromDisk: Bool

    public init(
        config: MagicTrackConfig,
        recoveredFromCorruption: Bool = false,
        backupURL: URL? = nil,
        warning: String? = nil,
        loadedFromDisk: Bool = false
    ) {
        self.config = config
        self.recoveredFromCorruption = recoveredFromCorruption
        self.backupURL = backupURL
        self.warning = warning
        self.loadedFromDisk = loadedFromDisk
    }
}

// MARK: - LocalFileSystem

/// Production `FileSystemProviding` backed by POSIX file operations with symlink refusal
/// (`lstat` + `O_NOFOLLOW`), strict POSIX mode enforcement (`0o700`/`0o600`), and atomic
/// same-directory temp-file + `fchmod` + `fsync` + `rename` writes.
public final class LocalFileSystem: SymlinkCheckingFileSystem, Sendable {
    public static var defaultConfigDirectoryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("MagicTrack", isDirectory: true)
    }

    public let directoryURL: URL

    public init(directoryURL: URL = LocalFileSystem.defaultConfigDirectoryURL) {
        self.directoryURL = directoryURL
    }

    public func isSymlink(at url: URL) -> Bool {
        var st = stat()
        guard lstat(url.path, &st) == 0 else {
            return false
        }
        return (st.st_mode & S_IFMT) == S_IFLNK
    }

    public func fileExists(at url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0
    }

    public func fileSize(at url: URL) throws -> UInt64 {
        try rejectParentSymlink(for: url)
        let st = try lstatEntry(at: url, operation: "fileSize")
        let fileType = st.st_mode & S_IFMT
        if fileType == S_IFLNK {
            throw ConfigStoreError.symlinkNotAllowed(path: url.path)
        }
        guard fileType == S_IFREG else {
            throw ConfigStoreError.notARegularFile(path: url.path)
        }
        return UInt64(max(0, st.st_size))
    }

    public func readData(at url: URL) throws -> Data {
        try rejectParentSymlink(for: url)

        let fd = open(url.path, O_RDONLY | O_NOFOLLOW)
        if fd < 0 {
            let err = errno
            if err == ELOOP {
                throw ConfigStoreError.symlinkNotAllowed(path: url.path)
            }
            throw ConfigStoreError.ioFailed(
                operation: "open(read)",
                path: url.path,
                detail: posixErrorMessage(err)
            )
        }
        defer { _ = close(fd) }

        var st = stat()
        guard fstat(fd, &st) == 0 else {
            throw ConfigStoreError.ioFailed(
                operation: "fstat",
                path: url.path,
                detail: posixErrorMessage(errno)
            )
        }
        guard (st.st_mode & S_IFMT) == S_IFREG else {
            throw ConfigStoreError.notARegularFile(path: url.path)
        }

        var result = Data()
        if st.st_size > 0 && st.st_size <= Int64(ConfigStore.maxConfigFileBytes) {
            result.reserveCapacity(Int(st.st_size))
        }

        let chunkSize = 65_536
        var buffer = [UInt8](repeating: 0, count: chunkSize)
        while true {
            let bytesRead = buffer.withUnsafeMutableBytes { rawBuf -> ssize_t in
                guard let base = rawBuf.baseAddress else { return 0 }
                return read(fd, base, chunkSize)
            }
            if bytesRead > 0 {
                result.append(buffer, count: bytesRead)
            } else if bytesRead == 0 {
                break
            } else {
                let err = errno
                if err == EINTR { continue }
                throw ConfigStoreError.ioFailed(
                    operation: "read",
                    path: url.path,
                    detail: posixErrorMessage(err)
                )
            }
        }
        return result
    }

    public func writeAtomicData(_ data: Data, to url: URL, permissions: Int) throws {
        let parentURL = url.deletingLastPathComponent()
        try verifyRealDirectory(at: parentURL)

        // Refuse if target already exists as a symlink or non-regular file.
        var existingStat = stat()
        if lstat(url.path, &existingStat) == 0 {
            let existingType = existingStat.st_mode & S_IFMT
            if existingType == S_IFLNK {
                throw ConfigStoreError.symlinkNotAllowed(path: url.path)
            }
            guard existingType == S_IFREG else {
                throw ConfigStoreError.notARegularFile(path: url.path)
            }
        }

        let tempName = ".\(url.lastPathComponent).tmp.\(UUID().uuidString)"
        let tempURL = parentURL.appendingPathComponent(tempName, isDirectory: false)
        let mode = mode_t(permissions & 0o777)

        let fd = open(tempURL.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode)
        if fd < 0 {
            throw ConfigStoreError.ioFailed(
                operation: "open(temp)",
                path: tempURL.path,
                detail: posixErrorMessage(errno)
            )
        }

        var closed = false
        var renamed = false
        defer {
            if !closed {
                _ = close(fd)
            }
            if !renamed {
                _ = unlink(tempURL.path)
            }
        }

        // Enforce exact permissions regardless of umask.
        guard fchmod(fd, mode) == 0 else {
            throw ConfigStoreError.ioFailed(
                operation: "fchmod",
                path: tempURL.path,
                detail: posixErrorMessage(errno)
            )
        }

        try data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var offset = 0
            while offset < rawBuf.count {
                let written = write(fd, base.advanced(by: offset), rawBuf.count - offset)
                if written > 0 {
                    offset += written
                } else if written < 0 {
                    let err = errno
                    if err == EINTR { continue }
                    throw ConfigStoreError.ioFailed(
                        operation: "write",
                        path: tempURL.path,
                        detail: posixErrorMessage(err)
                    )
                }
            }
        }

        guard fsync(fd) == 0 else {
            throw ConfigStoreError.ioFailed(
                operation: "fsync",
                path: tempURL.path,
                detail: posixErrorMessage(errno)
            )
        }

        guard close(fd) == 0 else {
            closed = true
            throw ConfigStoreError.ioFailed(
                operation: "close",
                path: tempURL.path,
                detail: posixErrorMessage(errno)
            )
        }
        closed = true

        // Verify temp file permissions before atomic swap.
        try verifyPermissions(permissions, at: tempURL, expectDirectory: false)

        // Re-check destination is not a symlink right before rename.
        var destStat = stat()
        if lstat(url.path, &destStat) == 0, (destStat.st_mode & S_IFMT) == S_IFLNK {
            throw ConfigStoreError.symlinkNotAllowed(path: url.path)
        }

        guard rename(tempURL.path, url.path) == 0 else {
            throw ConfigStoreError.ioFailed(
                operation: "rename",
                path: url.path,
                detail: posixErrorMessage(errno)
            )
        }
        renamed = true

        // Verify final file mode and type.
        try verifyPermissions(permissions, at: url, expectDirectory: false)
    }

    public func createDirectoryWithPermissions(at url: URL, permissions: Int) throws {
        var st = stat()
        if lstat(url.path, &st) == 0 {
            let fileType = st.st_mode & S_IFMT
            if fileType == S_IFLNK {
                throw ConfigStoreError.symlinkNotAllowed(path: url.path)
            }
            guard fileType == S_IFDIR else {
                throw ConfigStoreError.notADirectory(path: url.path)
            }
        } else {
            try FileManager.default.createDirectory(
                at: url,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: permissions]
            )
        }

        try setPermissions(permissions, at: url)
        try verifyPermissions(permissions, at: url, expectDirectory: true)
    }

    public func setPermissions(_ permissions: Int, at url: URL) throws {
        let st = try lstatEntry(at: url, operation: "setPermissions")
        if (st.st_mode & S_IFMT) == S_IFLNK {
            throw ConfigStoreError.symlinkNotAllowed(path: url.path)
        }
        let mode = mode_t(permissions & 0o777)
        guard chmod(url.path, mode) == 0 else {
            throw ConfigStoreError.ioFailed(
                operation: "chmod",
                path: url.path,
                detail: posixErrorMessage(errno)
            )
        }
    }

    public func moveItem(at source: URL, to destination: URL) throws {
        try rejectParentSymlink(for: source)
        try rejectParentSymlink(for: destination)

        let srcStat = try lstatEntry(at: source, operation: "moveItem(source)")
        if (srcStat.st_mode & S_IFMT) == S_IFLNK {
            throw ConfigStoreError.symlinkNotAllowed(path: source.path)
        }

        var dstStat = stat()
        if lstat(destination.path, &dstStat) == 0 {
            throw ConfigStoreError.ioFailed(
                operation: "moveItem(destination)",
                path: destination.path,
                detail: "Destination already exists"
            )
        }

        guard rename(source.path, destination.path) == 0 else {
            throw ConfigStoreError.ioFailed(
                operation: "rename",
                path: destination.path,
                detail: posixErrorMessage(errno)
            )
        }
    }

    // MARK: Private POSIX helpers

    private func lstatEntry(at url: URL, operation: String) throws -> stat {
        var st = stat()
        guard lstat(url.path, &st) == 0 else {
            throw ConfigStoreError.ioFailed(
                operation: operation,
                path: url.path,
                detail: posixErrorMessage(errno)
            )
        }
        return st
    }

    private func rejectParentSymlink(for url: URL) throws {
        let parent = url.deletingLastPathComponent()
        var st = stat()
        if lstat(parent.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFLNK {
            throw ConfigStoreError.symlinkNotAllowed(path: parent.path)
        }
    }

    private func verifyRealDirectory(at url: URL) throws {
        let st = try lstatEntry(at: url, operation: "verifyDirectory")
        let fileType = st.st_mode & S_IFMT
        if fileType == S_IFLNK {
            throw ConfigStoreError.symlinkNotAllowed(path: url.path)
        }
        guard fileType == S_IFDIR else {
            throw ConfigStoreError.notADirectory(path: url.path)
        }
    }

    private func verifyPermissions(_ expected: Int, at url: URL, expectDirectory: Bool) throws {
        let st = try lstatEntry(at: url, operation: "verifyPermissions")
        let fileType = st.st_mode & S_IFMT
        if fileType == S_IFLNK {
            throw ConfigStoreError.symlinkNotAllowed(path: url.path)
        }
        if expectDirectory {
            guard fileType == S_IFDIR else {
                throw ConfigStoreError.notADirectory(path: url.path)
            }
        } else {
            guard fileType == S_IFREG else {
                throw ConfigStoreError.notARegularFile(path: url.path)
            }
        }
        let actual = Int(st.st_mode & 0o777)
        let maskedExpected = expected & 0o777
        guard actual == maskedExpected else {
            throw ConfigStoreError.permissionVerificationFailed(
                path: url.path,
                expected: maskedExpected,
                actual: actual
            )
        }
    }

    private func posixErrorMessage(_ err: Int32) -> String {
        if let cString = strerror(err) {
            return String(cString: cString)
        }
        return "errno \(err)"
    }
}

// MARK: - ConfigStore

/// Strict, security-hardened persistence store for `MagicTrackConfig`.
///
/// Security invariants:
/// - Stores config at `<configDirectoryURL>/config.json` (default `~/Library/Application Support/MagicTrack/config.json`).
/// - Directory mode `0o700`, file mode `0o600`, written atomically.
/// - Refuses symlinks on both the directory and config file (never reads, writes, or moves symlinks).
/// - Enforces a hard 1 MB (`1_048_576` byte) cap checked *before* reading or decoding.
/// - Strictly decodes with `JSONDecoder` and validates with `MagicTrackConfig.validate()`.
/// - On corruption, oversize, unsupported schema, or validation error, moves the bad file aside to
///   `config.corrupt-<YYYYMMDD-HHMMSS>.json` (never overwriting an existing backup) and returns defaults.
public final class ConfigStore: Sendable {
    public static let maxConfigFileBytes: UInt64 = 1_048_576
    public static let directoryPermissions: Int = 0o700
    public static let filePermissions: Int = 0o600
    public static let configFileName: String = "config.json"

    private let fileSystem: any FileSystemProviding
    public let configDirectoryURL: URL
    public let configFileURL: URL
    private let dateProvider: @Sendable () -> Date
    private let clock: any ClockProviding
    private let lock = NSLock()

    public init(
        fileSystem: any FileSystemProviding = LocalFileSystem(),
        configDirectoryURL: URL? = nil,
        clock: any ClockProviding = SystemClock(),
        dateProvider: @escaping @Sendable () -> Date = { Date() }
    ) {
        let dir = configDirectoryURL ?? fileSystem.directoryURL
        self.fileSystem = fileSystem
        self.configDirectoryURL = dir
        self.configFileURL = dir.appendingPathComponent(Self.configFileName, isDirectory: false)
        self.clock = clock
        self.dateProvider = dateProvider
    }

    /// Loads and validates `config.json`.
    ///
    /// - Returns `MagicTrackConfig.defaultConfig()` with `recoveredFromCorruption == false` if the file is missing.
    /// - Moves corrupt, oversized, unsupported-schema, or validation-failing files aside to
    ///   `config.corrupt-<YYYYMMDD-HHMMSS>.json` and returns `defaultConfig()` with recovery metadata.
    /// - Throws `ConfigStoreError.symlinkNotAllowed` if the directory or config file is a symlink.
    public func load() throws -> ConfigLoadResult {
        lock.lock()
        defer { lock.unlock() }

        try rejectSymlinks()

        guard fileSystem.fileExists(at: configFileURL) else {
            return ConfigLoadResult(
                config: .defaultConfig(),
                recoveredFromCorruption: false,
                backupURL: nil,
                warning: nil,
                loadedFromDisk: false
            )
        }

        // Check hard 1 MB size cap BEFORE reading any file bytes.
        let size: UInt64
        do {
            size = try fileSystem.fileSize(at: configFileURL)
        } catch let error as ConfigStoreError {
            if case .symlinkNotAllowed = error {
                throw error
            }
            return try recoverCorruptFile(reason: "Could not inspect config file: \(error.description)")
        } catch {
            return try recoverCorruptFile(reason: "Could not inspect config file: \(error.localizedDescription)")
        }

        if size > Self.maxConfigFileBytes {
            return try recoverCorruptFile(
                reason: "Config file size (\(size) bytes) exceeds the \(Self.maxConfigFileBytes)-byte limit."
            )
        }

        let data: Data
        do {
            data = try fileSystem.readData(at: configFileURL)
        } catch let error as ConfigStoreError {
            if case .symlinkNotAllowed = error {
                throw error
            }
            return try recoverCorruptFile(reason: "Could not read config file: \(error.description)")
        } catch {
            return try recoverCorruptFile(reason: "Could not read config file: \(error.localizedDescription)")
        }

        // Guard against file growth between size check and read.
        if UInt64(data.count) > Self.maxConfigFileBytes {
            return try recoverCorruptFile(
                reason: "Config file data (\(data.count) bytes) exceeds the \(Self.maxConfigFileBytes)-byte limit."
            )
        }

        do {
            let decoder = JSONDecoder()
            let config = try decoder.decode(MagicTrackConfig.self, from: data)
            try config.validate()
            return ConfigLoadResult(
                config: config,
                recoveredFromCorruption: false,
                backupURL: nil,
                warning: nil,
                loadedFromDisk: true
            )
        } catch let validationError as ConfigValidationError {
            return try recoverCorruptFile(reason: "Config validation failed: \(validationError.description)")
        } catch {
            return try recoverCorruptFile(reason: "Config decoding failed: \(error.localizedDescription)")
        }
    }

    /// Convenience non-throwing loader for UI launch paths that prefer surfacing warnings over crashing.
    public func loadOrDefault() -> ConfigLoadResult {
        do {
            return try load()
        } catch {
            return ConfigLoadResult(
                config: .defaultConfig(),
                recoveredFromCorruption: false,
                backupURL: nil,
                warning: "Refused to load configuration: \(error)",
                loadedFromDisk: false
            )
        }
    }

    /// Validates, encodes, size-checks, and atomically saves `config` with `0o700` dir / `0o600` file permissions.
    public func save(_ config: MagicTrackConfig) throws {
        try config.validate()

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(config)

        let byteCount = UInt64(data.count)
        guard byteCount <= Self.maxConfigFileBytes else {
            throw ConfigStoreError.fileTooLarge(bytes: byteCount, maxBytes: Self.maxConfigFileBytes)
        }

        lock.lock()
        defer { lock.unlock() }

        try rejectSymlinks()
        try fileSystem.createDirectoryWithPermissions(at: configDirectoryURL, permissions: Self.directoryPermissions)
        try fileSystem.writeAtomicData(data, to: configFileURL, permissions: Self.filePermissions)
    }

    /// Monotonic uptime snapshot from the injected clock (used for diagnostics/audit trails if needed).
    public func currentTimestamp() -> Double {
        clock.now()
    }

    // MARK: Private helpers

    private func rejectSymlinks() throws {
        guard let checker = fileSystem as? any SymlinkCheckingFileSystem else {
            return
        }
        if checker.isSymlink(at: configDirectoryURL) {
            throw ConfigStoreError.symlinkNotAllowed(path: configDirectoryURL.path)
        }
        if checker.isSymlink(at: configFileURL) {
            throw ConfigStoreError.symlinkNotAllowed(path: configFileURL.path)
        }
    }

    private func recoverCorruptFile(reason: String) throws -> ConfigLoadResult {
        try rejectSymlinks()

        let backupURL = try nextAvailableBackupURL()
        do {
            try fileSystem.moveItem(at: configFileURL, to: backupURL)
            return ConfigLoadResult(
                config: .defaultConfig(),
                recoveredFromCorruption: true,
                backupURL: backupURL,
                warning: "\(reason) Moved aside to \(backupURL.lastPathComponent) and loaded defaults.",
                loadedFromDisk: false
            )
        } catch let error as ConfigStoreError {
            if case .symlinkNotAllowed = error {
                throw error
            }
            return ConfigLoadResult(
                config: .defaultConfig(),
                recoveredFromCorruption: true,
                backupURL: nil,
                warning: "\(reason) Backup failed (\(error.description)); loaded defaults.",
                loadedFromDisk: false
            )
        } catch {
            return ConfigLoadResult(
                config: .defaultConfig(),
                recoveredFromCorruption: true,
                backupURL: nil,
                warning: "\(reason) Backup failed (\(error.localizedDescription)); loaded defaults.",
                loadedFromDisk: false
            )
        }
    }

    private func nextAvailableBackupURL() throws -> URL {
        let stamp = Self.formatBackupTimestamp(dateProvider())
        let baseName = "config.corrupt-\(stamp).json"
        let firstCandidate = configDirectoryURL.appendingPathComponent(baseName, isDirectory: false)
        if !fileSystem.fileExists(at: firstCandidate) {
            return firstCandidate
        }
        for counter in 1...10_000 {
            let candidateName = "config.corrupt-\(stamp)-\(counter).json"
            let candidate = configDirectoryURL.appendingPathComponent(candidateName, isDirectory: false)
            if !fileSystem.fileExists(at: candidate) {
                return candidate
            }
        }
        throw ConfigStoreError.ioFailed(
            operation: "backup",
            path: configDirectoryURL.path,
            detail: "Exhausted backup filename attempts for timestamp \(stamp)"
        )
    }

    /// Formats dates in UTC `YYYYMMDD-HHMMSS` using `en_US_POSIX` locale for deterministic filenames.
    public static func formatBackupTimestamp(_ date: Date) -> String {
        let calendar = Calendar(identifier: .gregorian)
        var utcCalendar = calendar
        utcCalendar.timeZone = TimeZone(secondsFromGMT: 0) ?? TimeZone.current
        let c = utcCalendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = c.year ?? 1970
        let month = c.month ?? 1
        let day = c.day ?? 1
        let hour = c.hour ?? 0
        let minute = c.minute ?? 0
        let second = c.second ?? 0
        return String(
            format: "%04d%02d%02d-%02d%02d%02d",
            locale: Locale(identifier: "en_US_POSIX"),
            year, month, day, hour, minute, second
        )
    }
}
