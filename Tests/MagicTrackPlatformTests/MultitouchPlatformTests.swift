import CoreGraphics
import Foundation
import MagicTrackCore
import MagicTrackPlatform
import MagicTrackTestKit

public enum MultitouchPlatformTests {
    public static func suites() -> [TestSuite] {
        [multitouchBridgeSuite(), modifierMonitorSuite(), touchFrameRecorderSuite()]
    }

    // MARK: - MultitouchBridge

    static func multitouchBridgeSuite() -> TestSuite {
        TestSuite("MultitouchBridge", cases: [
            TestCase("missingFrameworkFailsGracefully") {
                let bridge = MultitouchBridge(frameworkPath: "/nonexistent/path/MultitouchSupport")
                try expect(!bridge.symbolsLoaded)
                try expect(!bridge.isSupported)
                try expect(!bridge.isRunning)
                try expect(!bridge.start { _ in })
                try expect(!bridge.isRunning)
                bridge.stop()
            },
            TestCase("defaultFrameworkProbesCleanlyWithoutCrash") {
                let bridge = MultitouchBridge()
                // On macOS CLT, private framework symbols resolve via dlopen/dlsym
                // Even if no physical trackpad is attached, start/stop must never crash.
                let supported = bridge.isSupported
                if supported {
                    let started = bridge.start { _ in }
                    try expect(started)
                    try expect(bridge.isRunning)
                    bridge.stop()
                    try expect(!bridge.isRunning)
                } else {
                    try expect(!bridge.start { _ in })
                }
            },
            TestCase("parseContactsPreservesBottomLeftYAndNormalizesPressure") {
                let stride = MultitouchBridge.rawContactStride
                var buffer = Data(count: stride * 2)
                buffer.withUnsafeMutableBytes { rawBuf in
                    let base0 = rawBuf.baseAddress!
                    base0.storeBytes(of: Int32(7), toByteOffset: 16, as: Int32.self)          // id
                    base0.storeBytes(of: Int32(4), toByteOffset: 20, as: Int32.self)          // state = .touching
                    base0.storeBytes(of: Float(0.25), toByteOffset: 32, as: Float.self)       // pos.x
                    base0.storeBytes(of: Float(0.90), toByteOffset: 36, as: Float.self)       // pos.y (top row — MUST NOT FLIP)
                    base0.storeBytes(of: Float(0.50), toByteOffset: 40, as: Float.self)       // vel.x
                    base0.storeBytes(of: Float(-0.25), toByteOffset: 44, as: Float.self)      // vel.y
                    base0.storeBytes(of: Float(1.20), toByteOffset: 48, as: Float.self)       // size
                    base0.storeBytes(of: Float(2.00), toByteOffset: 92, as: Float.self)       // density -> 2.0 / 2.5 = 0.80

                    let base1 = rawBuf.baseAddress!.advanced(by: stride)
                    base1.storeBytes(of: Int32(8), toByteOffset: 16, as: Int32.self)          // id
                    base1.storeBytes(of: Int32(99), toByteOffset: 20, as: Int32.self)         // invalid state -> .notTouching
                    base1.storeBytes(of: Float.nan, toByteOffset: 32, as: Float.self)         // non-finite x -> 0
                    base1.storeBytes(of: Float(0.10), toByteOffset: 36, as: Float.self)       // pos.y
                    base1.storeBytes(of: Float(5.0), toByteOffset: 92, as: Float.self)        // high density -> clamped 1.0
                }

                let parsed = buffer.withUnsafeBytes { rawBuf in
                    MultitouchBridge.parseContacts(rawPointer: rawBuf.baseAddress, count: 2)
                }
                try expectEqual(parsed.count, 2)
                try expectEqual(parsed[0].id, 7)
                try expectEqual(parsed[0].state, .touching)
                try expectApproxEqual(parsed[0].position.x, 0.25, accuracy: 1e-5)
                try expectApproxEqual(parsed[0].position.y, 0.90, accuracy: 1e-5)
                try expectApproxEqual(parsed[0].velocity.x, 0.50, accuracy: 1e-5)
                try expectApproxEqual(parsed[0].velocity.y, -0.25, accuracy: 1e-5)
                try expectApproxEqual(parsed[0].pressure, 0.80, accuracy: 1e-5)

                try expectEqual(parsed[1].id, 8)
                try expectEqual(parsed[1].state, .notTouching)
                try expectApproxEqual(parsed[1].position.x, 0.0, accuracy: 1e-5)
                try expectApproxEqual(parsed[1].position.y, 0.10, accuracy: 1e-5)
                try expectApproxEqual(parsed[1].pressure, 1.0, accuracy: 1e-5)
            },
            TestCase("parseContactsAndPressureHandleEdgeCases") {
                try expectEqual(MultitouchBridge.parseContacts(rawPointer: nil, count: 3), [])
                try expectApproxEqual(MultitouchBridge.normalizePressure(density: 0, size: 0), 0.0)
                try expectApproxEqual(MultitouchBridge.normalizePressure(density: -1, size: 1.25), 0.5, accuracy: 1e-5)
                try expectApproxEqual(MultitouchBridge.normalizePressure(density: .nan, size: .infinity), 0.0)
            },
        ])
    }

    // MARK: - ModifierMonitor

    static func modifierMonitorSuite() -> TestSuite {
        TestSuite("ModifierMonitor", cases: [
            TestCase("mapsEveryFlagAccurately") {
                try expectEqual(ModifierMonitor.combination(from: []), .none)
                try expectEqual(ModifierMonitor.combination(from: .maskAlternate), [.option])
                try expectEqual(ModifierMonitor.combination(from: .maskCommand), [.command])
                try expectEqual(ModifierMonitor.combination(from: .maskControl), [.control])
                try expectEqual(ModifierMonitor.combination(from: .maskShift), [.shift])
                try expectEqual(ModifierMonitor.combination(from: .maskSecondaryFn), [.fn])
                try expectEqual(
                    ModifierMonitor.combination(from: [.maskAlternate, .maskCommand, .maskShift]),
                    [.option, .command, .shift]
                )
            },
            TestCase("injectableProviderAndDefaultPollWork") {
                let monitor = ModifierMonitor(flagsProvider: { [.maskAlternate, .maskControl] })
                try expectEqual(monitor.currentModifiers(), [.option, .control])

                let liveMonitor = ModifierMonitor()
                _ = liveMonitor.currentModifiers()
            },
        ])
    }

    // MARK: - TouchFrameRecorder

    static func touchFrameRecorderSuite() -> TestSuite {
        TestSuite("TouchFrameRecorder", cases: [
            TestCase("optInOnlyNeverWritesWithoutExplicitStart") {
                let recorder = TouchFrameRecorder()
                try expect(!recorder.isRecording)
                try expectEqual(recorder.recordedFrameCount, 0)
                recorder.record(frame: TouchFrame(timestamp: 1.0, touches: []))
                try expectEqual(recorder.recordedFrameCount, 0)
                try recorder.stopRecording()
            },
            TestCase("rejectsNonFileURLAndDoubleStart") {
                let recorder = TouchFrameRecorder()
                try expectThrows(TouchFrameRecorderError.self) {
                    try recorder.startRecording(to: URL(string: "https://example.com/out.json")!)
                }

                let tempURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("mt-recorder-test-\(UUID().uuidString).json")
                defer { try? FileManager.default.removeItem(at: tempURL) }

                try recorder.startRecording(to: tempURL)
                try expect(recorder.isRecording)
                try expectThrows(TouchFrameRecorderError.self) {
                    try recorder.startRecording(to: tempURL)
                }
                try recorder.stopRecording()
            },
            TestCase("recordsCappedFramesAndWritesReadableJSONWith0600Perms") {
                let recorder = TouchFrameRecorder(maxFrames: 2)
                let tempURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("mt-recorder-cap-\(UUID().uuidString).json")
                defer { try? FileManager.default.removeItem(at: tempURL) }

                try recorder.startRecording(to: tempURL)
                let f1 = TouchFrame(timestamp: 1.0, deviceId: 42, touches: [
                    Touch(id: 1, position: Point2D(x: 0.25, y: 0.75), pressure: 0.4, size: 1.0, state: .making),
                ])
                let f2 = TouchFrame(timestamp: 1.02, deviceId: 42, touches: [])
                let f3 = TouchFrame(timestamp: 1.04, deviceId: 42, touches: [])
                recorder.record(frame: f1)
                recorder.record(frame: f2)
                recorder.record(frame: f3) // exceeds cap of 2 -> dropped
                try expectEqual(recorder.recordedFrameCount, 2)

                try recorder.stopRecording()
                try expect(!recorder.isRecording)
                try expectEqual(recorder.recordedFrameCount, 0)

                let data = try Data(contentsOf: tempURL)
                let decoded = try JSONDecoder().decode([TouchFrame].self, from: data)
                try expectEqual(decoded, [f1, f2])

                let attrs = try FileManager.default.attributesOfItem(atPath: tempURL.path)
                if let perms = attrs[.posixPermissions] as? Int {
                    try expectEqual(perms & 0o777, 0o600)
                }
            },
            TestCase("refusesSymlinkDestination") {
                let tempDir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("mt-recorder-sym-\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: tempDir) }

                let realTarget = tempDir.appendingPathComponent("target.json")
                let symlinkURL = tempDir.appendingPathComponent("link.json")
                try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: realTarget)

                let recorder = TouchFrameRecorder()
                try expectThrows(ConfigStoreError.self) {
                    try recorder.startRecording(to: symlinkURL)
                }
                try expect(!recorder.isRecording)
            },
        ])
    }
}
