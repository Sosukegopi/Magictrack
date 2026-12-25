import Foundation
import MagicTrackCore
import MagicTrackTestKit

// MARK: - In-memory FakeFileSystem for deterministic security tests

private final class FakeFileSystem: SymlinkCheckingFileSystem, @unchecked Sendable {
    struct Entry {
        var data: Data
        var permissions: Int
        var isDirectory: Bool
    }

    let directoryURL: URL
    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var symlinks: Set<String> = []
    private var simulatedSizes: [String: UInt64] = [:]

    private(set) var readCallCount: Int = 0
    private(set) var writeCallCount: Int = 0
    private(set) var moveHistory: [(source: String, destination: String)] = []

    init(directoryURL: URL = URL(fileURLWithPath: "/virtual/MagicTrack", isDirectory: true)) {
        self.directoryURL = directoryURL
    }

    private func key(_ url: URL) -> String {
        url.standardizedFileURL.path
    }

    func seedDirectory(_ url: URL, permissions: Int = 0o700) {
        lock.lock()
        defer { lock.unlock() }
        entries[key(url)] = Entry(data: Data(), permissions: permissions, isDirectory: true)
    }

    func seedFile(_ url: URL, data: Data, permissions: Int = 0o600, simulatedSize: UInt64? = nil) {
        lock.lock()
        defer { lock.unlock() }
        entries[key(url)] = Entry(data: data, permissions: permissions, isDirectory: false)
        if let simulatedSize {
            simulatedSizes[key(url)] = simulatedSize
        } else {
            simulatedSizes.removeValue(forKey: key(url))
        }
    }

    func seedSymlink(_ url: URL) {
        lock.lock()
        defer { lock.unlock() }
        symlinks.insert(key(url))
    }

    func permissions(at url: URL) -> Int? {
        lock.lock()
        defer { lock.unlock() }
        return entries[key(url)]?.permissions
    }

    func storedData(at url: URL) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return entries[key(url)]?.data
    }

    func isSymlink(at url: URL) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return symlinks.contains(key(url))
    }

    func fileExists(at url: URL) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let k = key(url)
        return entries[k] != nil || symlinks.contains(k)
    }

    func fileSize(at url: URL) throws -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        let k = key(url)
        if symlinks.contains(k) {
            throw ConfigStoreError.symlinkNotAllowed(path: k)
        }
        if let simulated = simulatedSizes[k] {
            return simulated
        }
        guard let entry = entries[k] else {
            throw ConfigStoreError.ioFailed(operation: "fileSize", path: k, detail: "No such file")
        }
        guard !entry.isDirectory else {
            throw ConfigStoreError.notARegularFile(path: k)
        }
        return UInt64(entry.data.count)
    }

    func readData(at url: URL) throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        readCallCount += 1
        let k = key(url)
        if symlinks.contains(k) {
            throw ConfigStoreError.symlinkNotAllowed(path: k)
        }
        guard let entry = entries[k], !entry.isDirectory else {
            throw ConfigStoreError.ioFailed(operation: "readData", path: k, detail: "Not readable")
        }
        return entry.data
    }

    func writeAtomicData(_ data: Data, to url: URL, permissions: Int) throws {
        lock.lock()
        defer { lock.unlock() }
        writeCallCount += 1
        let k = key(url)
        let parentKey = key(url.deletingLastPathComponent())
        if symlinks.contains(parentKey) {
            throw ConfigStoreError.symlinkNotAllowed(path: parentKey)
        }
        if symlinks.contains(k) {
            throw ConfigStoreError.symlinkNotAllowed(path: k)
        }
        entries[k] = Entry(data: data, permissions: permissions, isDirectory: false)
        simulatedSizes.removeValue(forKey: k)
    }

    func createDirectoryWithPermissions(at url: URL, permissions: Int) throws {
        lock.lock()
        defer { lock.unlock() }
        let k = key(url)
        if symlinks.contains(k) {
            throw ConfigStoreError.symlinkNotAllowed(path: k)
        }
        entries[k] = Entry(data: Data(), permissions: permissions, isDirectory: true)
    }

    func setPermissions(_ permissions: Int, at url: URL) throws {
        lock.lock()
        defer { lock.unlock() }
        let k = key(url)
        if symlinks.contains(k) {
            throw ConfigStoreError.symlinkNotAllowed(path: k)
        }
        guard var entry = entries[k] else {
            throw ConfigStoreError.ioFailed(operation: "setPermissions", path: k, detail: "Missing")
        }
        entry.permissions = permissions
        entries[k] = entry
    }

    func moveItem(at source: URL, to destination: URL) throws {
        lock.lock()
        defer { lock.unlock() }
        let srcKey = key(source)
        let dstKey = key(destination)
        if symlinks.contains(srcKey) {
            throw ConfigStoreError.symlinkNotAllowed(path: srcKey)
        }
        guard let entry = entries[srcKey] else {
            throw ConfigStoreError.ioFailed(operation: "moveItem", path: srcKey, detail: "Missing source")
        }
        guard entries[dstKey] == nil && !symlinks.contains(dstKey) else {
            throw ConfigStoreError.ioFailed(operation: "moveItem", path: dstKey, detail: "Destination exists")
        }
        entries.removeValue(forKey: srcKey)
        if let sim = simulatedSizes.removeValue(forKey: srcKey) {
            simulatedSizes[dstKey] = sim
        }
        entries[dstKey] = entry
        moveHistory.append((source: srcKey, destination: dstKey))
    }
}

private struct FixedClock: ClockProviding {
    let value: Double
    func now() -> Double { value }
}

// MARK: - Helpers

private func fixedDate(year: Int = 2026, month: Int = 12, day: Int = 25, hour: Int = 14, minute: Int = 30, second: Int = 5) -> Date {
    var comps = DateComponents()
    comps.calendar = Calendar(identifier: .gregorian)
    comps.timeZone = TimeZone(secondsFromGMT: 0)
    comps.year = year
    comps.month = month
    comps.day = day
    comps.hour = hour
    comps.minute = minute
    comps.second = second
    return comps.date ?? Date(timeIntervalSince1970: 0)
}

private func makeTempDir() throws -> URL {
    let base = FileManager.default.temporaryDirectory
        .appendingPathComponent("magictrack-configstore-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    return base
}

private func posixMode(at url: URL) throws -> Int {
    var st = stat()
    guard lstat(url.path, &st) == 0 else {
        throw AssertionFailure("lstat failed for \(url.path)")
    }
    return Int(st.st_mode & 0o777)
}

// MARK: - Test Suites

public enum ConfigStoreTests {
    public static func suites() -> [TestSuite] {
        [
            fakeFileSystemSuite(),
            localFileSystemSuite(),
        ]
    }

    private static func fakeFileSystemSuite() -> TestSuite {
        TestSuite("ConfigStore.FakeFS", cases: [
            TestCase("missingFileReturnsDefaultsWithoutError") {
                let fs = FakeFileSystem()
                let store = ConfigStore(fileSystem: fs, clock: FixedClock(value: 42.0))
                let result = try store.load()
                try expectEqual(result.config, MagicTrackConfig.defaultConfig())
                try expectEqual(result.recoveredFromCorruption, false)
                try expectNil(result.backupURL)
                try expectNil(result.warning)
                try expectEqual(result.loadedFromDisk, false)
                try expectEqual(fs.readCallCount, 0)
                try expectEqual(store.currentTimestamp(), 42.0)
            },

            TestCase("saveAndLoadRoundTripEnforcesPermissions") {
                let fs = FakeFileSystem()
                let store = ConfigStore(fileSystem: fs)
                var config = MagicTrackConfig.defaultConfig()
                config.general.launchAtLogin = true
                config.zones.buttonCount = 5
                config.corners.topLeft = .launchApp(bundleId: "com.apple.Safari")

                try store.save(config)

                try expectEqual(fs.permissions(at: store.configDirectoryURL), 0o700)
                try expectEqual(fs.permissions(at: store.configFileURL), 0o600)
                try expectEqual(fs.writeCallCount, 1)

                let loaded = try store.load()
                try expectEqual(loaded.config, config)
                try expectEqual(loaded.recoveredFromCorruption, false)
                try expectNil(loaded.backupURL)
                try expectNil(loaded.warning)
                try expectEqual(loaded.loadedFromDisk, true)
            },

            TestCase("saveRejectsInvalidConfigBeforeTouchingDisk") {
                let fs = FakeFileSystem()
                let store = ConfigStore(fileSystem: fs)

                var invalidSchema = MagicTrackConfig.defaultConfig()
                invalidSchema.schemaVersion = 99
                try expectThrows(ConfigValidationError.self) {
                    try store.save(invalidSchema)
                }

                var invalidBundle = MagicTrackConfig.defaultConfig()
                invalidBundle.corners.topLeft = .launchApp(bundleId: "../etc/passwd")
                try expectThrows(ConfigValidationError.self) {
                    try store.save(invalidBundle)
                }

                var nanConfig = MagicTrackConfig.defaultConfig()
                nanConfig.zones.leftEdgeWidth = .nan
                try expectThrows(ConfigValidationError.self) {
                    try store.save(nanConfig)
                }

                try expectEqual(fs.writeCallCount, 0)
                try expectEqual(fs.fileExists(at: store.configFileURL), false)
            },

            TestCase("oversizedFileRejectedBeforeReadingAndMovedToBackup") {
                let fs = FakeFileSystem()
                let store = ConfigStore(
                    fileSystem: fs,
                    dateProvider: { fixedDate() }
                )
                fs.seedDirectory(store.configDirectoryURL, permissions: 0o700)
                // Seed file claiming > 1 MB size.
                fs.seedFile(
                    store.configFileURL,
                    data: Data("{}".utf8),
                    permissions: 0o600,
                    simulatedSize: ConfigStore.maxConfigFileBytes + 1
                )

                let result = try store.load()
                // Hard requirement: size cap checked BEFORE reading!
                try expectEqual(fs.readCallCount, 0, "Oversized file must never be read into memory")
                try expectEqual(result.config, MagicTrackConfig.defaultConfig())
                try expectEqual(result.recoveredFromCorruption, true)
                try expectEqual(result.loadedFromDisk, false)
                let backup = try expectNotNil(result.backupURL)
                try expectEqual(backup.lastPathComponent, "config.corrupt-20261225-143005.json")
                try expect(fs.fileExists(at: backup))
                try expectEqual(fs.permissions(at: backup), 0o600)
                try expectEqual(fs.fileExists(at: store.configFileURL), false)
                _ = try expectNotNil(result.warning)
            },

            TestCase("corruptJSONMovedAsideAndReturnsDefaults") {
                let fs = FakeFileSystem()
                let store = ConfigStore(fileSystem: fs, dateProvider: { fixedDate() })
                fs.seedDirectory(store.configDirectoryURL, permissions: 0o700)
                fs.seedFile(store.configFileURL, data: Data("{not valid json".utf8), permissions: 0o600)

                let result = try store.load()
                try expectEqual(result.config, MagicTrackConfig.defaultConfig())
                try expectEqual(result.recoveredFromCorruption, true)
                let backup = try expectNotNil(result.backupURL)
                try expectEqual(backup.lastPathComponent, "config.corrupt-20261225-143005.json")
                try expectEqual(fs.storedData(at: backup), Data("{not valid json".utf8))
                try expectEqual(fs.permissions(at: backup), 0o600)
            },

            TestCase("invalidSchemaVersionAndValidationFailuresTriggerRecovery") {
                let fs = FakeFileSystem()
                let store = ConfigStore(fileSystem: fs, dateProvider: { fixedDate() })
                fs.seedDirectory(store.configDirectoryURL, permissions: 0o700)

                // 1) Invalid schemaVersion
                var badVersion = MagicTrackConfig.defaultConfig()
                badVersion.schemaVersion = 2
                let badVersionData = try JSONEncoder().encode(badVersion)
                fs.seedFile(store.configFileURL, data: badVersionData, permissions: 0o600)

                let res1 = try store.load()
                try expectEqual(res1.recoveredFromCorruption, true)
                try expectEqual(res1.config, MagicTrackConfig.defaultConfig())
                let backup1 = try expectNotNil(res1.backupURL)
                try expectEqual(backup1.lastPathComponent, "config.corrupt-20261225-143005.json")

                // 2) Validation failure (overlapping zones) at same timestamp -> counter suffix -1
                var badZones = MagicTrackConfig.defaultConfig()
                badZones.zones.leftEdgeWidth = 0.5
                badZones.zones.rightEdgeWidth = 0.5
                let badZonesData = try JSONEncoder().encode(badZones)
                fs.seedFile(store.configFileURL, data: badZonesData, permissions: 0o600)

                let res2 = try store.load()
                try expectEqual(res2.recoveredFromCorruption, true)
                let backup2 = try expectNotNil(res2.backupURL)
                try expectEqual(backup2.lastPathComponent, "config.corrupt-20261225-143005-1.json")

                // 3) Unknown ActionKind discriminator -> counter suffix -2
                var json = String(data: try JSONEncoder().encode(MagicTrackConfig.defaultConfig()), encoding: .utf8)!
                json = json.replacingOccurrences(of: "\"kind\":\"windowAction\"", with: "\"kind\":\"shellCommand\"")
                fs.seedFile(store.configFileURL, data: Data(json.utf8), permissions: 0o600)

                let res3 = try store.load()
                try expectEqual(res3.recoveredFromCorruption, true)
                let backup3 = try expectNotNil(res3.backupURL)
                try expectEqual(backup3.lastPathComponent, "config.corrupt-20261225-143005-2.json")

                // Verify earlier backups were NOT overwritten
                try expectEqual(fs.storedData(at: backup1), badVersionData)
                try expectEqual(fs.storedData(at: backup2), badZonesData)
            },

            TestCase("symlinkFileRejectedOnLoadAndSave") {
                let fs = FakeFileSystem()
                let store = ConfigStore(fileSystem: fs)
                fs.seedDirectory(store.configDirectoryURL, permissions: 0o700)
                fs.seedSymlink(store.configFileURL)

                try expectThrows(ConfigStoreError.self) {
                    _ = try store.load()
                }
                try expectEqual(fs.readCallCount, 0)
                try expectEqual(fs.moveHistory.count, 0)

                try expectThrows(ConfigStoreError.self) {
                    try store.save(.defaultConfig())
                }
                try expectEqual(fs.writeCallCount, 0)

                // Non-throwing loadOrDefault returns defaults with warning
                let safeResult = store.loadOrDefault()
                try expectEqual(safeResult.config, MagicTrackConfig.defaultConfig())
                _ = try expectNotNil(safeResult.warning)
            },

            TestCase("symlinkDirectoryRejectedOnLoadAndSave") {
                let fs = FakeFileSystem()
                let store = ConfigStore(fileSystem: fs)
                fs.seedSymlink(store.configDirectoryURL)

                try expectThrows(ConfigStoreError.self) {
                    _ = try store.load()
                }
                try expectThrows(ConfigStoreError.self) {
                    try store.save(.defaultConfig())
                }
                try expectEqual(fs.writeCallCount, 0)
            },
        ])
    }

    private static func localFileSystemSuite() -> TestSuite {
        TestSuite("ConfigStore.LocalFS", cases: [
            TestCase("realDiskCreates0700DirAnd0600AtomicFileWithNoTempLeftovers") {
                let root = try makeTempDir()
                defer { try? FileManager.default.removeItem(at: root) }

                let configDir = root.appendingPathComponent("MagicTrack", isDirectory: true)
                let fs = LocalFileSystem(directoryURL: configDir)
                let store = ConfigStore(fileSystem: fs)

                var cfg = MagicTrackConfig.defaultConfig()
                cfg.activation.modifiers = [.option, .shift]
                cfg.sliders.brightnessSensitivity = 1.5
                try store.save(cfg)

                try expectEqual(try posixMode(at: configDir), 0o700)
                try expectEqual(try posixMode(at: store.configFileURL), 0o600)

                // Ensure no temp files remain in the config directory
                let contents = try FileManager.default.contentsOfDirectory(atPath: configDir.path)
                try expectEqual(contents, ["config.json"])

                // Reload from disk and verify exact match
                let loaded = try store.load()
                try expectEqual(loaded.config, cfg)
                try expectEqual(loaded.loadedFromDisk, true)
                try expectEqual(loaded.recoveredFromCorruption, false)
            },

            TestCase("realDiskRejectsFileSymlinkAndDanglingSymlink") {
                let root = try makeTempDir()
                defer { try? FileManager.default.removeItem(at: root) }

                let configDir = root.appendingPathComponent("MagicTrack", isDirectory: true)
                try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)

                let secretTarget = root.appendingPathComponent("secret.txt")
                let secretBytes = Data("DO_NOT_OVERWRITE".utf8)
                try secretBytes.write(to: secretTarget)

                let fs = LocalFileSystem(directoryURL: configDir)
                let store = ConfigStore(fileSystem: fs)

                // 1) Symlink pointing to an existing sensitive file
                try FileManager.default.createSymbolicLink(at: store.configFileURL, withDestinationURL: secretTarget)

                try expectThrows(ConfigStoreError.self) {
                    _ = try store.load()
                }
                try expectThrows(ConfigStoreError.self) {
                    try store.save(.defaultConfig())
                }
                // Verify target file was NOT touched
                let targetAfter = try Data(contentsOf: secretTarget)
                try expectEqual(targetAfter, secretBytes)

                // 2) Dangling symlink pointing to nonexistent path
                try FileManager.default.removeItem(at: store.configFileURL)
                let nonexistent = root.appendingPathComponent("does-not-exist.json")
                try FileManager.default.createSymbolicLink(at: store.configFileURL, withDestinationURL: nonexistent)

                try expectThrows(ConfigStoreError.self) {
                    _ = try store.load()
                }
                try expectThrows(ConfigStoreError.self) {
                    try store.save(.defaultConfig())
                }
                try expectEqual(FileManager.default.fileExists(atPath: nonexistent.path), false)
            },

            TestCase("realDiskRejectsDirectorySymlink") {
                let root = try makeTempDir()
                defer { try? FileManager.default.removeItem(at: root) }

                let realDir = root.appendingPathComponent("RealDir", isDirectory: true)
                try FileManager.default.createDirectory(at: realDir, withIntermediateDirectories: true)

                let linkDir = root.appendingPathComponent("MagicTrackLink", isDirectory: true)
                try FileManager.default.createSymbolicLink(at: linkDir, withDestinationURL: realDir)

                let fs = LocalFileSystem(directoryURL: linkDir)
                let store = ConfigStore(fileSystem: fs)

                try expectThrows(ConfigStoreError.self) {
                    _ = try store.load()
                }
                try expectThrows(ConfigStoreError.self) {
                    try store.save(.defaultConfig())
                }
                // Ensure nothing was written inside realDir through the symlink
                let contents = try FileManager.default.contentsOfDirectory(atPath: realDir.path)
                try expectEqual(contents, [])
            },

            TestCase("realDiskMovesOversizedAndCorruptFilesPreservingPermissions") {
                let root = try makeTempDir()
                defer { try? FileManager.default.removeItem(at: root) }

                let configDir = root.appendingPathComponent("MagicTrack", isDirectory: true)
                let fs = LocalFileSystem(directoryURL: configDir)
                let store = ConfigStore(fileSystem: fs, dateProvider: { fixedDate() })
                try fs.createDirectoryWithPermissions(at: configDir, permissions: 0o700)

                // Write a real >1MB file with 0o600 permissions
                let oversized = Data(repeating: 0x20, count: Int(ConfigStore.maxConfigFileBytes) + 128)
                try fs.writeAtomicData(oversized, to: store.configFileURL, permissions: 0o600)

                let res1 = try store.load()
                try expectEqual(res1.recoveredFromCorruption, true)
                try expectEqual(res1.config, MagicTrackConfig.defaultConfig())
                let backup1 = try expectNotNil(res1.backupURL)
                try expectEqual(backup1.lastPathComponent, "config.corrupt-20261225-143005.json")
                try expectEqual(try posixMode(at: backup1), 0o600)
                try expectEqual(FileManager.default.fileExists(atPath: store.configFileURL.path), false)

                // Write a corrupt JSON file at the same timestamp -> gets -1 suffix
                try fs.writeAtomicData(Data("corrupt".utf8), to: store.configFileURL, permissions: 0o600)
                let res2 = try store.load()
                try expectEqual(res2.recoveredFromCorruption, true)
                let backup2 = try expectNotNil(res2.backupURL)
                try expectEqual(backup2.lastPathComponent, "config.corrupt-20261225-143005-1.json")
                try expectEqual(try posixMode(at: backup2), 0o600)
            },
        ])
    }
}
