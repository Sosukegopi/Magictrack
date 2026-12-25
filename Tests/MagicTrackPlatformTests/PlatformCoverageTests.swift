import CoreGraphics
import Foundation
import MagicTrackCore
import MagicTrackPlatform
import MagicTrackTestKit
import os

public enum PlatformCoverageTests {
    public static func suites() -> [TestSuite] {
        [
            actionDispatcherCoverageSuite(),
            pointerSuppressorCoverageSuite(),
            multitouchAndRecorderCoverageSuite(),
            ddcAndBrightnessCoverageSuite(),
            volumeAndAudioCoverageSuite(),
            windowManagerCoverageSuite(),
            shortcutsAndPermissionsCoverageSuite(),
            additionalAdapterEdgeCasesSuite(),
            adversarialConfigStoreSuite(),
            seededConfigFuzzSuite(),
        ]
    }

    // MARK: - 1. ActionDispatcher Comprehensive Coverage

    private static func actionDispatcherCoverageSuite() -> TestSuite {
        TestSuite("PlatformCoverage.ActionDispatcher", cases: [
            TestCase("dispatchesEveryActionKindVariantIndividually") {
                try expectEqual(MediaKeyAction.allCases.count, 8)
                try expectEqual(WindowAction.allCases.count, 5)
                try expectEqual(SystemAction.allCases.count, 8)

                let media = CoverageFakeMediaKeySender()
                let launcher = CoverageFakeAppLauncher()
                let shortcuts = CoverageFakeShortcutsRunner(allowed: [
                    "Focus On",
                    "Do Not Disturb",
                    String(repeating: "A", count: ActionKind.maxShortcutNameLength),
                ])
                let windows = CoverageFakeWindowManager()
                let system = CoverageFakeSystemActions()
                let clock = CoverageFakeClock(now: 100.0)
                let limiter = RateLimiter(cooldownMs: 0, maxActionsPerSecond: 60, clock: clock)

                let dispatcher = ActionDispatcher(
                    mediaKeySender: media,
                    appLauncher: launcher,
                    shortcutsRunner: shortcuts,
                    windowManager: windows,
                    systemActions: system,
                    rateLimiter: { action in
                        limiter.allow(key: "\(action)")
                    }
                )

                // 1. .none returns false without touching adapters
                try expectEqual(dispatcher.dispatch(.none), false)
                try expectEqual(media.sent.isEmpty, true)

                // 2. All 8 MediaKeyActions
                let allMediaKeys: [MediaKeyAction] = [
                    .playPause, .next, .previous, .mute,
                    .volumeUp, .volumeDown, .rewind, .fastForward,
                ]
                try expectEqual(Set(allMediaKeys), Set(MediaKeyAction.allCases))
                for key in allMediaKeys {
                    try expectEqual(dispatcher.dispatch(.mediaKey(key)), true, "Expected mediaKey \(key) to dispatch")
                }
                try expectEqual(media.sent, allMediaKeys)

                // 3. Valid launchApp bundle IDs (including hyphenated and max-length 255)
                let prefix = "io.magictrack."
                let maxLenBundleId = prefix + String(repeating: "a", count: ActionKind.maxBundleIdLength - prefix.count)
                try expectEqual(maxLenBundleId.utf8.count, ActionKind.maxBundleIdLength)
                let validBundleIds = [
                    "com.apple.Safari",
                    "io.github.magic-track-2.helper",
                    maxLenBundleId,
                ]
                for id in validBundleIds {
                    try expectEqual(dispatcher.dispatch(.launchApp(bundleId: id)), true, "Expected valid bundleId \(id)")
                }
                try expectEqual(launcher.launched, validBundleIds)

                // 4. Valid runShortcut names (including max-length 256)
                let maxShortcut = String(repeating: "A", count: ActionKind.maxShortcutNameLength)
                for name in ["Focus On", "Do Not Disturb", maxShortcut] {
                    try expectEqual(dispatcher.dispatch(.runShortcut(name: name)), true, "Expected valid shortcut \(name)")
                }
                try expectEqual(shortcuts.ran, ["Focus On", "Do Not Disturb", maxShortcut])

                // 5. All 5 WindowActions
                let allWindowActions: [WindowAction] = [
                    .snapLeft, .snapRight, .maximize, .center, .moveToNextScreen,
                ]
                try expectEqual(Set(allWindowActions), Set(WindowAction.allCases))
                for action in allWindowActions {
                    try expectEqual(dispatcher.dispatch(.windowAction(action)), true, "Expected windowAction \(action)")
                }
                try expectEqual(windows.performed, allWindowActions)

                // 6. All 8 SystemActions
                clock.advance(by: 2.0) // Refill global rate-limiter bucket
                let allSystemActions: [SystemAction] = [
                    .lockScreen, .screenshotArea, .screenshotFull, .screenshotWindow,
                    .missionControl, .appExpose, .showDesktop, .spotlight,
                ]
                try expectEqual(Set(allSystemActions), Set(SystemAction.allCases))
                for action in allSystemActions {
                    try expectEqual(dispatcher.dispatch(.systemAction(action)), true, "Expected systemAction \(action)")
                }
                try expectEqual(system.performed, allSystemActions)
            },

            TestCase("blocksRegexBypassAndInjectionAttemptsInLaunchAppAndRunShortcut") {
                let launcher = CoverageFakeAppLauncher()
                let shortcuts = CoverageFakeShortcutsRunner(allowed: [
                    "-i", "--help", "Focus\nOn", "Focus\0On",
                ])
                let rateLimitChecks = CoverageLockedCounter()
                let dispatcher = ActionDispatcher(
                    mediaKeySender: CoverageFakeMediaKeySender(),
                    appLauncher: launcher,
                    shortcutsRunner: shortcuts,
                    windowManager: CoverageFakeWindowManager(),
                    systemActions: CoverageFakeSystemActions(),
                    rateLimiter: { _ in
                        rateLimitChecks.increment()
                        return true
                    }
                )

                let tooLongBundleId = "com." + String(repeating: "x", count: ActionKind.maxBundleIdLength)
                let bypassBundleIds = [
                    "",
                    "Safari",
                    ".com.apple.Safari",
                    "com.apple.Safari.",
                    "com..Safari",
                    "../../bin/sh",
                    "com.apple.Safari/../../bin/sh",
                    "com.apple.Safari\ncom.evil.App",
                    "com.apple.Safari\rcom.evil.App",
                    "com.apple.Safari\0evil",
                    "com.apple.Safari;id",
                    "com.apple.Safari|whoami",
                    "com.apple.Safari&",
                    "com.apple.$(id)",
                    "com.apple.`id`",
                    "com.apple. Safari",
                    " com.apple.Safari",
                    "com.apple.Safari ",
                    "com.apple_safari.app",
                    "com.äpple.Safari",
                    tooLongBundleId,
                ]
                for badId in bypassBundleIds {
                    try expectEqual(
                        dispatcher.dispatch(.launchApp(bundleId: badId)),
                        false,
                        "Expected invalid bundleId '\(badId)' to be rejected"
                    )
                }

                let tooLongShortcut = String(repeating: "S", count: ActionKind.maxShortcutNameLength + 1)
                let bypassShortcuts = [
                    "",
                    "   ",
                    "\t\n",
                    "-",
                    "-i",
                    "--help",
                    "--input-path=/etc/passwd",
                    "Focus\nOn",
                    "Focus\rOn",
                    "Focus\tOn",
                    "Focus\u{0000}On",
                    "Focus\u{0007}On",
                    "Focus\u{001B}[31mOn",
                    "Focus\u{007F}On",
                    tooLongShortcut,
                ]
                for badName in bypassShortcuts {
                    try expectEqual(
                        dispatcher.dispatch(.runShortcut(name: badName)),
                        false,
                        "Expected invalid shortcut '\(badName)' to be rejected"
                    )
                }

                try expectEqual(rateLimitChecks.value, 0, "Invalid payloads must fail before rate-limiter")
                try expectEqual(launcher.launched.count, 0)
                try expectEqual(shortcuts.ran.count, 0)
            },

            TestCase("propagatesAdapterFailureFalseForEveryCategory") {
                let media = CoverageFakeMediaKeySender(shouldSucceed: false)
                let launcher = CoverageFakeAppLauncher(shouldSucceed: false)
                let shortcuts = CoverageFakeShortcutsRunner(allowed: ["Focus On"], shouldSucceed: false)
                let windows = CoverageFakeWindowManager(shouldSucceed: false)
                let system = CoverageFakeSystemActions(shouldSucceed: false)

                let dispatcher = ActionDispatcher(
                    mediaKeySender: media,
                    appLauncher: launcher,
                    shortcutsRunner: shortcuts,
                    windowManager: windows,
                    systemActions: system
                )

                for key in MediaKeyAction.allCases {
                    try expectEqual(dispatcher.dispatch(.mediaKey(key)), false)
                }
                try expectEqual(dispatcher.dispatch(.launchApp(bundleId: "com.apple.Safari")), false)
                try expectEqual(dispatcher.dispatch(.runShortcut(name: "Focus On")), false)
                // Unlisted shortcut also fails through adapter allowlist check
                try expectEqual(dispatcher.dispatch(.runShortcut(name: "Not In Allowlist")), false)
                for action in WindowAction.allCases {
                    try expectEqual(dispatcher.dispatch(.windowAction(action)), false)
                }
                for action in SystemAction.allCases {
                    try expectEqual(dispatcher.dispatch(.systemAction(action)), false)
                }
            },

            TestCase("enforcesRealRateLimiterCooldownAndGlobalBurstCap") {
                let clock = CoverageFakeClock(now: 50.0)
                let limiter = RateLimiter(cooldownMs: 250, maxActionsPerSecond: 3, clock: clock)
                let media = CoverageFakeMediaKeySender()
                let system = CoverageFakeSystemActions()
                let dispatcher = ActionDispatcher(
                    mediaKeySender: media,
                    appLauncher: CoverageFakeAppLauncher(),
                    shortcutsRunner: CoverageFakeShortcutsRunner(),
                    windowManager: CoverageFakeWindowManager(),
                    systemActions: system,
                    rateLimiter: { action in
                        limiter.allow(key: "\(action)")
                    }
                )

                // First playPause succeeds (1/3 tokens used)
                try expectEqual(dispatcher.dispatch(.mediaKey(.playPause)), true)
                // Immediate duplicate within 250ms cooldown rejected without burning another token
                clock.advance(by: 0.10)
                try expectEqual(dispatcher.dispatch(.mediaKey(.playPause)), false)
                try expectEqual(media.sent, [.playPause])

                // Distinct actions succeed up to global 3/sec burst cap
                try expectEqual(dispatcher.dispatch(.mediaKey(.next)), true)
                try expectEqual(dispatcher.dispatch(.systemAction(.spotlight)), true)
                // 4th distinct action within the same second hits global token exhaustion
                try expectEqual(dispatcher.dispatch(.mediaKey(.previous)), false)

                // Advance 0.35s: cooldown cleared AND >1 token refilled (0.35 * 3 = 1.05 tokens)
                clock.advance(by: 0.35)
                try expectEqual(dispatcher.dispatch(.mediaKey(.playPause)), true)
                try expectEqual(media.sent, [.playPause, .next, .playPause])
                try expectEqual(system.performed, [.spotlight])
            },
        ])
    }

    // MARK: - 2. PointerSuppressor & PointerSuppressionPolicy Coverage

    private static func pointerSuppressorCoverageSuite() -> TestSuite {
        TestSuite("PlatformCoverage.PointerSuppressor", cases: [
            TestCase("lifecycleEnableDisableIdempotencyAndRecovery") {
                let trusted = CoverageLockedBool(false)
                let backend = CoverageFakeTapBackend(shouldSucceed: false)
                let suppressor = PointerSuppressor(
                    accessibilityTrustedProvider: { trusted.get() },
                    tapBackend: backend
                )

                // 1. Untrusted accessibility: fails open without calling backend
                try expectEqual(suppressor.isSupported, false)
                try expectEqual(suppressor.isEnabled, false)
                try expectEqual(suppressor.isSuppressing, false)
                suppressor.setEnabled(true)
                suppressor.setSuppressing(true)
                try expectEqual(backend.createCount, 0)
                try expectEqual(suppressor.isEnabled, false)
                for raw in PointerSuppressionPolicy.allowedEventTypeRawValues {
                    try expectEqual(suppressor.handleIncomingEvent(rawType: raw), .passThrough)
                }
                suppressor.setEnabled(false)
                try expectEqual(suppressor.isSuppressing, false)

                // 2. Trusted accessibility, but tapCreate fails: fails open
                trusted.set(true)
                suppressor.setEnabled(true)
                suppressor.setSuppressing(true)
                try expectEqual(backend.createCount, 1)
                try expectEqual(suppressor.isSupported, false)
                try expectEqual(suppressor.isEnabled, false)
                for raw in PointerSuppressionPolicy.allowedEventTypeRawValues {
                    try expectEqual(suppressor.handleIncomingEvent(rawType: raw), .passThrough)
                }

                // 3. Backend recovers on subsequent setEnabled(true)
                backend.setShouldSucceed(true)
                suppressor.setEnabled(true)
                try expectEqual(backend.createCount, 2)
                try expectEqual(suppressor.isSupported, true)
                try expectEqual(suppressor.isEnabled, true)
                let firstHandle = try expectNotNil(backend.lastHandle)

                // Idempotent double setEnabled(true) must NOT create duplicate tap
                suppressor.setEnabled(true)
                try expectEqual(backend.createCount, 2)
                try expectEqual(firstHandle.invalidateCount, 0)

                // Disable tears down handle and resets isSuppressing; double disable is no-op
                suppressor.setSuppressing(true)
                try expectEqual(suppressor.isSuppressing, true)
                suppressor.setEnabled(false)
                try expectEqual(suppressor.isEnabled, false)
                try expectEqual(suppressor.isSuppressing, false)
                try expectEqual(firstHandle.invalidateCount, 1)
                suppressor.setEnabled(false)
                try expectEqual(firstHandle.invalidateCount, 1)

                // Re-enabling installs a fresh tap handle
                suppressor.setEnabled(true)
                try expectEqual(backend.createCount, 3)
                try expectEqual(suppressor.isEnabled, true)
                suppressor.setEnabled(false)
            },

            TestCase("everyPointerScrollGestureSwallowedOnlyWhenEnabledAndSuppressing") {
                let backend = CoverageFakeTapBackend(shouldSucceed: true)
                let suppressor = PointerSuppressor(
                    accessibilityTrustedProvider: { true },
                    tapBackend: backend
                )

                let allPointerScrollGestureRawValues: [UInt32] = [
                    CGEventType.leftMouseDown.rawValue,
                    CGEventType.leftMouseUp.rawValue,
                    CGEventType.rightMouseDown.rawValue,
                    CGEventType.rightMouseUp.rawValue,
                    CGEventType.mouseMoved.rawValue,
                    CGEventType.leftMouseDragged.rawValue,
                    CGEventType.rightMouseDragged.rawValue,
                    CGEventType.scrollWheel.rawValue,
                    CGEventType.otherMouseDown.rawValue,
                    CGEventType.otherMouseUp.rawValue,
                    CGEventType.otherMouseDragged.rawValue,
                    PointerSuppressionPolicy.gestureEventRawValue,
                    PointerSuppressionPolicy.magnifyGestureEventRawValue,
                ]
                try expectEqual(Set(allPointerScrollGestureRawValues), PointerSuppressionPolicy.allowedEventTypeRawValues)

                // State A: disabled, not suppressing -> passThrough
                suppressor.setEnabled(false)
                suppressor.setSuppressing(false)
                for raw in allPointerScrollGestureRawValues {
                    try expectEqual(suppressor.handleIncomingEvent(rawType: raw), .passThrough)
                }

                // State B: disabled, suppressing -> passThrough
                suppressor.setSuppressing(true)
                for raw in allPointerScrollGestureRawValues {
                    try expectEqual(suppressor.handleIncomingEvent(rawType: raw), .passThrough)
                }

                // State C: enabled, not suppressing -> passThrough
                suppressor.setSuppressing(false)
                suppressor.setEnabled(true)
                try expectEqual(backend.lastMask, PointerSuppressionPolicy.eventMask)
                try expectEqual(backend.lastFallbackMask, PointerSuppressionPolicy.basePointerEventMask)
                for raw in allPointerScrollGestureRawValues {
                    try expectEqual(backend.simulateEvent(rawType: raw), .passThrough)
                }

                // State D: enabled AND suppressing -> every single allowed event is swallowed
                suppressor.setSuppressing(true)
                for raw in allPointerScrollGestureRawValues {
                    try expectEqual(
                        backend.simulateEvent(rawType: raw),
                        .swallow,
                        "Expected allowed pointer/scroll/gesture event \(raw) to be swallowed"
                    )
                }

                suppressor.setEnabled(false)
            },

            TestCase("timeoutReenableFailsOpenAndKeyboardEventsAreNeverMaskedOrSwallowed") {
                let keyboardTypes: [UInt32] = [
                    CGEventType.keyDown.rawValue,
                    CGEventType.keyUp.rawValue,
                    CGEventType.flagsChanged.rawValue,
                    14, // NSSystemDefined
                ]

                // 1. Verify masks never include any keyboard bit
                for kbd in keyboardTypes {
                    let bit = CGEventMask(1) << CGEventMask(kbd)
                    try expectEqual(PointerSuppressionPolicy.eventMask & bit, 0)
                    try expectEqual(PointerSuppressionPolicy.basePointerEventMask & bit, 0)
                    try expectEqual(PointerSuppressionPolicy.allowedEventTypeRawValues.contains(kbd), false)
                    try expectEqual(PointerSuppressionPolicy.basePointerEventTypeRawValues.contains(kbd), false)
                }

                // 2. Verify keyboard events are NEVER swallowed in any state
                let backend = CoverageFakeTapBackend(shouldSucceed: true)
                let suppressor = PointerSuppressor(
                    accessibilityTrustedProvider: { true },
                    tapBackend: backend
                )
                for (enabled, suppressing) in [(false, false), (false, true), (true, false), (true, true)] {
                    suppressor.setEnabled(enabled)
                    suppressor.setSuppressing(suppressing)
                    for kbd in keyboardTypes {
                        try expectEqual(
                            PointerSuppressionPolicy.shouldSwallow(
                                eventTypeRawValue: kbd,
                                isEnabled: enabled,
                                isSuppressing: suppressing,
                                isTapActive: true
                            ),
                            false
                        )
                        try expectEqual(suppressor.handleIncomingEvent(rawType: kbd), .passThrough)
                        if enabled {
                            try expectEqual(backend.simulateEvent(rawType: kbd), .passThrough)
                        }
                    }
                }

                // 3. Verify tapDisabledByTimeout and tapDisabledByUserInput re-enable AND pass through
                suppressor.setEnabled(true)
                for suppressing in [false, true] {
                    suppressor.setSuppressing(suppressing)
                    try expectEqual(
                        backend.simulateEvent(rawType: CGEventType.tapDisabledByTimeout.rawValue),
                        .reenableAndPassThrough
                    )
                    try expectEqual(
                        backend.simulateEvent(rawType: CGEventType.tapDisabledByUserInput.rawValue),
                        .reenableAndPassThrough
                    )
                }

                // When disabled, timeout events simply passThrough without re-enabling
                suppressor.setEnabled(false)
                try expectEqual(
                    suppressor.handleIncomingEvent(rawType: CGEventType.tapDisabledByTimeout.rawValue),
                    .passThrough
                )
                try expectEqual(
                    suppressor.handleIncomingEvent(rawType: CGEventType.tapDisabledByUserInput.rawValue),
                    .passThrough
                )
            },
        ])
    }

    // MARK: - 3. MultitouchBridge, TouchFrameRecorder & ModifierMonitor Coverage

    private static func multitouchAndRecorderCoverageSuite() -> TestSuite {
        TestSuite("PlatformCoverage.MultitouchAndRecorder", cases: [
            TestCase("multitouchBridgeFailsGracefullyForMissingOrSymbollessDylib") {
                // Nonexistent framework path
                let missing = MultitouchBridge(frameworkPath: "/nonexistent/MagicTrack/NoSuchFramework")
                try expectEqual(missing.symbolsLoaded, false)
                try expectEqual(missing.isSupported, false)
                try expectEqual(missing.isRunning, false)
                try expectEqual(missing.start { _ in }, false)
                try expectEqual(missing.isRunning, false)
                missing.stop()

                // Existing system dylib that lacks MT* symbols exercises dlopen -> missing dlsym -> dlclose path
                let symbolless = MultitouchBridge(frameworkPath: "/usr/lib/libSystem.B.dylib")
                try expectEqual(symbolless.symbolsLoaded, false)
                try expectEqual(symbolless.isSupported, false)
                try expectEqual(symbolless.isRunning, false)
                try expectEqual(symbolless.start { _ in }, false)
                symbolless.stop()
            },

            TestCase("multitouchParseContactsCapsAt64AndHandlesAllTouchStates") {
                let stride = MultitouchBridge.rawContactStride
                // Negative or zero count returns empty
                let single = Data(count: stride)
                let zeroResult = single.withUnsafeBytes {
                    MultitouchBridge.parseContacts(rawPointer: $0.baseAddress, count: 0)
                }
                let negResult = single.withUnsafeBytes {
                    MultitouchBridge.parseContacts(rawPointer: $0.baseAddress, count: -4)
                }
                try expectEqual(zeroResult, [])
                try expectEqual(negResult, [])

                // 70 contacts capped to maxContactsPerFrame (64), covering all raw states 0...7 + invalid
                var large = Data(count: stride * 70)
                large.withUnsafeMutableBytes { rawBuf in
                    let basePtr = rawBuf.baseAddress!
                    for idx in 0..<70 {
                        let slot = basePtr.advanced(by: idx * stride)
                        slot.storeBytes(of: Int32(idx), toByteOffset: 16, as: Int32.self)
                        slot.storeBytes(of: Int32(idx % 9), toByteOffset: 20, as: Int32.self)
                        slot.storeBytes(of: Float(0.5), toByteOffset: 32, as: Float.self)
                        slot.storeBytes(of: Float(0.85), toByteOffset: 36, as: Float.self)
                        slot.storeBytes(of: Float.infinity, toByteOffset: 40, as: Float.self)
                        slot.storeBytes(of: -Float.infinity, toByteOffset: 44, as: Float.self)
                        slot.storeBytes(of: Float(-2.0), toByteOffset: 48, as: Float.self)
                        slot.storeBytes(of: Float(1.25), toByteOffset: 92, as: Float.self)
                    }
                }

                let parsed = large.withUnsafeBytes {
                    MultitouchBridge.parseContacts(rawPointer: $0.baseAddress, count: 70)
                }
                try expectEqual(parsed.count, 64)
                try expectEqual(parsed[0].state, .notTouching)
                try expectEqual(parsed[1].state, .starting)
                try expectEqual(parsed[2].state, .hovering)
                try expectEqual(parsed[3].state, .making)
                try expectEqual(parsed[4].state, .touching)
                try expectEqual(parsed[5].state, .breaking)
                try expectEqual(parsed[6].state, .lingering)
                try expectEqual(parsed[7].state, .outOfRange)
                try expectEqual(parsed[8].state, .notTouching) // raw 8 -> fallback .notTouching
                try expectEqual(parsed[0].velocity, Point2D.zero) // non-finite sanitized to 0
                try expectApproxEqual(parsed[0].size, 0.0) // negative size clamped to 0
                try expectApproxEqual(parsed[0].pressure, 0.5) // 1.25 / 2.5
                try expectApproxEqual(parsed[0].position.y, 0.85, accuracy: 1e-5)
            },

            TestCase("modifierMonitorExhaustive32SubsetTranslationAndLivePoll") {
                let flagPairs: [(CGEventFlags, ModifierKey)] = [
                    (.maskAlternate, .option),
                    (.maskCommand, .command),
                    (.maskControl, .control),
                    (.maskShift, .shift),
                    (.maskSecondaryFn, .fn),
                ]

                for maskBits in 0..<32 {
                    var cgFlags: CGEventFlags = [.maskAlphaShift, .maskNumericPad] // noise bits must be ignored
                    var expectedKeys = Set<ModifierKey>()
                    for (bitIndex, pair) in flagPairs.enumerated() where (maskBits & (1 << bitIndex)) != 0 {
                        cgFlags.insert(pair.0)
                        expectedKeys.insert(pair.1)
                    }
                    let expected = ModifierCombination(expectedKeys)
                    try expectEqual(ModifierMonitor.combination(from: cgFlags), expected)

                    let frozenFlags = cgFlags
                    let injected = ModifierMonitor(flagsProvider: { frozenFlags })
                    try expectEqual(injected.currentModifiers(), expected)
                }

                // Live non-crashing poll via CGEventSource.flagsState(.combinedSessionState)
                let live = ModifierMonitor()
                let polled = live.currentModifiers()
                try expect(polled.orderedKeys.count <= ModifierKey.allCases.count)
            },

            TestCase("touchFrameRecorderLifecycleCapParentSymlinkRefusalAndNotStartedSafety") {
                let tempRoot = FileManager.default.temporaryDirectory
                    .appendingPathComponent("mt-cov-recorder-\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: tempRoot) }

                // 1. maxFrames <= 0 clamps to 1; recording-not-started drops frames & stop is no-op
                let recorder = TouchFrameRecorder(maxFrames: 0)
                try expectEqual(recorder.isRecording, false)
                recorder.record(frame: TouchFrame(timestamp: 0.1, touches: []))
                try expectEqual(recorder.recordedFrameCount, 0)
                try recorder.stopRecording()

                // 2. Non-file URL rejected
                try expectThrows(TouchFrameRecorderError.self) {
                    try recorder.startRecording(to: URL(string: "ftp://example.invalid/frames.json")!)
                }
                try expectEqual(recorder.isRecording, false)

                // 3. Symlinked file AND symlinked parent directory both refused
                let realDir = tempRoot.appendingPathComponent("real", isDirectory: true)
                try FileManager.default.createDirectory(at: realDir, withIntermediateDirectories: true)
                let symlinkDir = tempRoot.appendingPathComponent("symdir", isDirectory: true)
                try FileManager.default.createSymbolicLink(at: symlinkDir, withDestinationURL: realDir)

                let fileInsideSymlinkDir = symlinkDir.appendingPathComponent("capture.json")
                try expectThrows(ConfigStoreError.self) {
                    try recorder.startRecording(to: fileInsideSymlinkDir)
                }
                try expectEqual(recorder.isRecording, false)

                let realTarget = realDir.appendingPathComponent("real.json")
                FileManager.default.createFile(atPath: realTarget.path, contents: Data())
                let symlinkFile = realDir.appendingPathComponent("symlink.json")
                try FileManager.default.createSymbolicLink(at: symlinkFile, withDestinationURL: realTarget)
                try expectThrows(ConfigStoreError.self) {
                    try recorder.startRecording(to: symlinkFile)
                }
                try expectEqual(recorder.isRecording, false)

                // 4. Start -> cap enforcement (maxFrames clamped to 1) -> double-start error -> stop writes 0600 JSON
                let nestedOut = tempRoot
                    .appendingPathComponent("nested-subdir", isDirectory: true)
                    .appendingPathComponent("frames.json", isDirectory: false)
                try recorder.startRecording(to: nestedOut)
                try expectEqual(recorder.isRecording, true)
                try expectThrows(TouchFrameRecorderError.self) {
                    try recorder.startRecording(to: nestedOut)
                }

                let frame1 = TouchFrame(
                    timestamp: 10.0,
                    deviceId: 9,
                    touches: [Touch(id: 1, position: Point2D(x: 0.3, y: 0.7), pressure: 0.6, size: 1.0, state: .touching)]
                )
                let frame2 = TouchFrame(timestamp: 10.02, deviceId: 9, touches: [])
                recorder.record(frame: frame1)
                recorder.record(frame: frame2) // dropped due to clamped maxFrames == 1
                try expectEqual(recorder.recordedFrameCount, 1)

                try recorder.stopRecording()
                try expectEqual(recorder.isRecording, false)
                try expectEqual(recorder.recordedFrameCount, 0)

                let decoded = try JSONDecoder().decode([TouchFrame].self, from: Data(contentsOf: nestedOut))
                try expectEqual(decoded, [frame1])
                let attrs = try FileManager.default.attributesOfItem(atPath: nestedOut.path)
                try expectEqual((attrs[.posixPermissions] as? Int ?? 0) & 0o777, 0o600)
            },
        ])
    }

    // MARK: - 4. DDCController & BrightnessController Coverage

    private static func ddcAndBrightnessCoverageSuite() -> TestSuite {
        TestSuite("PlatformCoverage.DDCAndBrightness", cases: [
            TestCase("ddcPacketChecksumFramingAndReplyEdgeCases") {
                // 16-bit Set VCP high/low byte splitting & XOR checksum
                for (code, val): (UInt8, UInt16) in [(0x10, 0x0000), (0x10, 0x0064), (0x12, 0x1234), (0x60, 0xFFFF)] {
                    let pkt = DDCPacket.setVCPPayload(code: code, value: val)
                    try expectEqual(pkt.count, 6)
                    try expectEqual(pkt[0], 0x84)
                    try expectEqual(pkt[1], 0x03)
                    try expectEqual(pkt[2], code)
                    try expectEqual(pkt[3], UInt8((val >> 8) & 0xFF))
                    try expectEqual(pkt[4], UInt8(val & 0xFF))
                    let expectedXor = DDCPacket.sourceWriteByte ^ DDCPacket.hostByte ^ pkt[0] ^ pkt[1] ^ pkt[2] ^ pkt[3] ^ pkt[4]
                    try expectEqual(pkt[5], expectedXor)
                }

                // Helper to build a valid 11-byte reply + optional trailing bytes
                func makeReply(
                    source: UInt8 = DDCPacket.sourceWriteByte,
                    lengthByte: UInt8 = 0x88,
                    opcode: UInt8 = 0x02,
                    resultCode: UInt8 = 0x00,
                    vcpCode: UInt8 = 0x10,
                    maxVal: UInt16 = 1000,
                    curVal: UInt16 = 250,
                    trailing: [UInt8] = []
                ) -> [UInt8] {
                    var bytes: [UInt8] = [
                        source,
                        lengthByte,
                        opcode,
                        resultCode,
                        vcpCode,
                        0x00,
                        UInt8((maxVal >> 8) & 0xFF),
                        UInt8(maxVal & 0xFF),
                        UInt8((curVal >> 8) & 0xFF),
                        UInt8(curVal & 0xFF),
                        0x00,
                    ]
                    var cs = DDCPacket.replyDestByte
                    for i in 0..<10 { cs ^= bytes[i] }
                    bytes[10] = cs
                    bytes.append(contentsOf: trailing)
                    return bytes
                }

                // Valid 12-byte padded reply with 16-bit max=1000, cur=250 -> normalized 0.25
                let padded = makeReply(maxVal: 1000, curVal: 250, trailing: [0x00])
                let parsed = try expectNotNil(DDCPacket.parseVCPReply(padded, expectedCode: 0x10))
                try expectEqual(parsed.current, 250)
                try expectEqual(parsed.maximum, 1000)
                try expectApproxEqual(parsed.normalized, 0.25)

                // current > maximum clamps current to maximum
                let overMax = try expectNotNil(DDCPacket.parseVCPReply(makeReply(maxVal: 100, curVal: 250), expectedCode: 0x10))
                try expectEqual(overMax.current, 100)
                try expectApproxEqual(overMax.normalized, 1.0)

                // Every malformed header/length/result/max==0 case rejected
                try expectNil(DDCPacket.parseVCPReply([], expectedCode: 0x10))
                try expectNil(DDCPacket.parseVCPReply(Array(padded.prefix(10)), expectedCode: 0x10))
                try expectNil(DDCPacket.parseVCPReply(makeReply(source: 0x6F), expectedCode: 0x10))
                try expectNil(DDCPacket.parseVCPReply(makeReply(lengthByte: 0x87), expectedCode: 0x10))
                try expectNil(DDCPacket.parseVCPReply(makeReply(opcode: 0x03), expectedCode: 0x10))
                try expectNil(DDCPacket.parseVCPReply(makeReply(resultCode: 0x01), expectedCode: 0x10))
                try expectNil(DDCPacket.parseVCPReply(makeReply(vcpCode: 0x12), expectedCode: 0x10))
                try expectNil(DDCPacket.parseVCPReply(makeReply(maxVal: 0, curVal: 0), expectedCode: 0x10))

                // VCPReading & rawValue edge cases
                try expectApproxEqual(DDCPacket.VCPReading(current: 50, maximum: 0).normalized, 0.0)
                try expectEqual(DDCPacket.rawValue(forNormalized: .nan, maximum: 100), 0)
                try expectEqual(DDCPacket.rawValue(forNormalized: .infinity, maximum: 100), 0)
                try expectEqual(DDCPacket.rawValue(forNormalized: 0.5, maximum: 0), 0)
                try expectEqual(DDCPacket.rawValue(forNormalized: -0.4, maximum: 100), 0)
                try expectEqual(DDCPacket.rawValue(forNormalized: 1.7, maximum: 100), 100)
                try expectEqual(DDCPacket.rawValue(forNormalized: 0.556, maximum: 100), 56)
            },

            TestCase("ddcControllerCachingNilReadFallbackAndPartialWriteFailure") {
                let transport = CoverageSpyDDCTransport(
                    available: true,
                    displayIds: ["d1", "d2"],
                    readings: ["d1": nil, "d2": DDCPacket.VCPReading(current: 20, maximum: 200)],
                    writableIds: ["d2"] // d1 write fails, d2 write succeeds
                )
                let controller = DDCController(transport: transport)
                try expectEqual(controller.isSupported, true)
                try expectEqual(controller.connectedDisplayCount(), 2)

                // d1 fails write (baseline 0.5 -> 0.7 failed), d2 succeeds (0.10 + 0.20 = 0.30 -> raw 60/200)
                let res1 = try expectNotNil(controller.adjustExternalBrightness(delta: 0.20))
                try expectApproxEqual(res1, 0.30)
                try expectEqual(transport.written["d1"], nil)
                try expectEqual(transport.written["d2"], 60)
                try expectEqual(transport.readCounts["d2"], 1)

                // Second adjustment uses cached level for d2 without re-reading I2C
                let res2 = try expectNotNil(controller.adjustExternalBrightness(delta: 0.15))
                try expectApproxEqual(res2, 0.45)
                try expectEqual(transport.written["d2"], 90)
                try expectEqual(transport.readCounts["d2"], 1)

                // Transport available with 0 connected displays -> unsupported
                let emptyController = DDCController(
                    transport: CoverageSpyDDCTransport(available: true, displayIds: [], readings: [:], writableIds: [])
                )
                try expectEqual(emptyController.isSupported, false)
                try expectNil(emptyController.adjustExternalBrightness(delta: 0.1))
            },

            TestCase("brightnessControllerWithInjectedFakeDDCAndFakeMediaKeySender") {
                // 1. DDC-only + MediaKeySender convenience init path (built-in unavailable)
                let postedNXKeys = CoverageLockedArray<Int32>()
                let fakeMediaSender = MediaKeySender(supported: true) { nxKey in
                    postedNXKeys.append(nxKey)
                    return true
                }
                let fakeDDC = CoverageFakeDDC(supported: true, level: 0.4)
                let builtInUnavailable = CoverageFakeBuiltInBrightness(available: false, level: 0.5)

                let ddcAndKeys = BrightnessController(
                    builtInBackend: builtInUnavailable,
                    ddc: fakeDDC,
                    externalDDCEnabled: true,
                    fallbackAvailable: fakeMediaSender.isSupported,
                    fallbackKeyPoster: { isUp in
                        fakeMediaSender.sendNXKey(
                            isUp ? MediaKeySender.nxKeyBrightnessUp : MediaKeySender.nxKeyBrightnessDown
                        )
                    }
                )

                try expectEqual(ddcAndKeys.isSupported, true)
                try expectEqual(ddcAndKeys.externalDDCSupported, true)
                try expectNil(ddcAndKeys.currentBrightness())
                try expectEqual(ddcAndKeys.setBrightness(0.5), false)

                // External DDC enabled -> uses DDC without firing fallback media keys
                let ddcUp = try expectNotNil(ddcAndKeys.adjustBrightness(delta: 0.3))
                try expectApproxEqual(ddcUp, 0.7)
                try expectEqual(postedNXKeys.snapshot(), [])

                // Toggle externalDDCEnabled off -> falls back to brightness NX media keys!
                ddcAndKeys.externalDDCEnabled = false
                try expectEqual(ddcAndKeys.externalDDCEnabled, false)
                let fallbackZero = try expectNotNil(ddcAndKeys.adjustBrightness(delta: 0.0))
                try expectApproxEqual(fallbackZero, 0.5)
                try expectEqual(postedNXKeys.snapshot(), []) // delta == 0 posts no key

                let fallbackUp = try expectNotNil(ddcAndKeys.adjustBrightness(delta: 0.8))
                try expectApproxEqual(fallbackUp, 1.0) // clamped 0...1
                let fallbackDown = try expectNotNil(ddcAndKeys.adjustBrightness(delta: -1.5))
                try expectApproxEqual(fallbackDown, 0.0) // clamped 0...1
                try expectEqual(
                    postedNXKeys.snapshot(),
                    [MediaKeySender.nxKeyBrightnessUp, MediaKeySender.nxKeyBrightnessDown]
                )

                // Non-finite inputs rejected
                try expectNil(ddcAndKeys.adjustBrightness(delta: .nan))
                try expectNil(ddcAndKeys.adjustBrightness(delta: .infinity))
                try expectNil(ddcAndKeys.adjustBrightness(delta: -.infinity))

                // 2. Out-of-bounds built-in reading clamped to 0...1 & failing fallback poster returns nil
                let outOfRangeBuiltIn = CoverageFakeBuiltInBrightness(available: true, level: 1.4)
                let clampedController = BrightnessController(
                    builtInBackend: outOfRangeBuiltIn,
                    ddc: CoverageFakeDDC(supported: false, level: 0.5),
                    externalDDCEnabled: false,
                    fallbackAvailable: false
                )
                try expectApproxEqual(try expectNotNil(clampedController.currentBrightness()), 1.0)
                try expectEqual(clampedController.setBrightness(.infinity), false)
                try expectEqual(clampedController.setBrightness(-.infinity), false)

                let failingFallback = BrightnessController(
                    builtInBackend: builtInUnavailable,
                    ddc: CoverageFakeDDC(supported: false, level: 0.5),
                    externalDDCEnabled: false,
                    fallbackAvailable: true,
                    fallbackKeyPoster: { _ in false }
                )
                try expectNil(failingFallback.adjustBrightness(delta: 0.1))
            },
        ])
    }

    // MARK: - 5. VolumeController Coverage

    private static func volumeAndAudioCoverageSuite() -> TestSuite {
        TestSuite("PlatformCoverage.VolumeController", cases: [
            TestCase("clampingMutePreservationAtZeroAndFallbackEdgeCases") {
                // 1. Out-of-range scalar getVolume() clamped to 0...1; setting 0.0 while muted stays muted
                let audio = CoverageFakeAudioBackend(hasScalar: true, volume: 1.35, muted: true)
                let media = CoverageFakeMediaKeySender()
                let controller = VolumeController(backend: audio, mediaKeySender: media)

                try expectApproxEqual(try expectNotNil(controller.currentVolume()), 1.0)
                try expectEqual(controller.setVolume(0.0), true)
                try expectEqual(audio.muted, true, "Setting volume to 0 must not auto-unmute")
                try expectEqual(controller.setVolume(0.25), true)
                try expectEqual(audio.muted, false, "Setting positive volume while muted must auto-unmute")

                // Non-finite values rejected cleanly
                try expectEqual(controller.setVolume(.nan), false)
                try expectEqual(controller.setVolume(-.infinity), false)
                try expectNil(controller.adjustVolume(delta: .nan))
                try expectNil(controller.adjustVolume(delta: .infinity))

                // 2. Scalar control reports true, but getVolume() returns nil -> falls back to media keys
                let brokenScalar = CoverageFakeAudioBackend(hasScalar: true, volume: nil, muted: nil)
                let fallbackController = VolumeController(backend: brokenScalar, mediaKeySender: media)
                try expectNil(fallbackController.currentVolume())
                try expectApproxEqual(try expectNotNil(fallbackController.adjustVolume(delta: 0.0)), 0.5)
                try expectEqual(media.sent, [])
                try expectApproxEqual(try expectNotNil(fallbackController.adjustVolume(delta: 0.75)), 1.0)
                try expectApproxEqual(try expectNotNil(fallbackController.adjustVolume(delta: -1.5)), 0.0)
                try expectEqual(fallbackController.toggleMute(), true)
                try expectEqual(media.sent, [.volumeUp, .volumeDown, .mute])

                // 3. Neither scalar control nor media keys supported -> returns false / nil everywhere
                let unsupportedMedia = CoverageFakeMediaKeySender(isSupported: false, shouldSucceed: false)
                let noScalar = CoverageFakeAudioBackend(hasScalar: false, volume: nil, muted: nil)
                let deadController = VolumeController(backend: noScalar, mediaKeySender: unsupportedMedia)
                try expectEqual(deadController.isSupported, false)
                try expectNil(deadController.currentVolume())
                try expectEqual(deadController.setVolume(0.5), false)
                try expectNil(deadController.adjustVolume(delta: 0.1))
                try expectEqual(deadController.toggleMute(), false)
            },
        ])
    }

    // MARK: - 6. WindowManager & Multi-Monitor Geometry Coverage

    private static func windowManagerCoverageSuite() -> TestSuite {
        TestSuite("PlatformCoverage.WindowManager", cases: [
            TestCase("cocoaToAXAcrossNegativeOriginsAboveBelowAndLeftDisplays") {
                // Primary 1512x982 (MacBook Pro) with 38pt notch/menu bar and 70pt left Dock:
                // Cocoa visibleFrame: (70, 0, 1442, 944) -> AX visibleFrame: (70, 38, 1442, 944)
                let primaryHeight: CGFloat = 982
                let primaryVisibleCocoa = CGRect(x: 70, y: 0, width: 1442, height: 944)
                try expectEqual(
                    WindowFrameCalculator.cocoaToAX(primaryVisibleCocoa, primaryScreenHeight: primaryHeight),
                    CGRect(x: 70, y: 38, width: 1442, height: 944)
                )

                // External 2560x1440 monitor positioned ABOVE primary (Cocoa y = 982):
                // AX y = 982 - (982 + 1440) = -1440 (negative AX y!)
                let aboveCocoa = CGRect(x: -524, y: 982, width: 2560, height: 1440)
                try expectEqual(
                    WindowFrameCalculator.cocoaToAX(aboveCocoa, primaryScreenHeight: primaryHeight),
                    CGRect(x: -524, y: -1440, width: 2560, height: 1440)
                )

                // External 1920x1080 monitor positioned to the LEFT and slightly lower (Cocoa x = -1920, y = -100):
                // AX y = 982 - (-100 + 1080) = 2
                let leftCocoa = CGRect(x: -1920, y: -100, width: 1920, height: 1080)
                try expectEqual(
                    WindowFrameCalculator.cocoaToAX(leftCocoa, primaryScreenHeight: primaryHeight),
                    CGRect(x: -1920, y: 2, width: 1920, height: 1080)
                )
            },

            TestCase("multiMonitorPlacementNegativeOriginsOddWidthsAndOversizedWindows") {
                // 3-screen topology: left negative-origin screen, primary with left Dock + menu bar, top-right 4K display
                let leftScreen = WindowScreenGeometry(
                    fullFrame: CGRect(x: -1920, y: -180, width: 1920, height: 1080),
                    visibleFrame: CGRect(x: -1920, y: -155, width: 1920, height: 1055)
                )
                let primaryOdd = WindowScreenGeometry(
                    fullFrame: CGRect(x: 0, y: 0, width: 1511, height: 982),
                    visibleFrame: CGRect(x: 60, y: 38, width: 1451, height: 880) // left Dock 60pt, menu 38pt, bottom Dock 64pt
                )
                let topScreen = WindowScreenGeometry(
                    fullFrame: CGRect(x: 0, y: -1440, width: 2560, height: 1440),
                    visibleFrame: CGRect(x: 0, y: -1415, width: 2560, height: 1415)
                )
                let screens = [leftScreen, primaryOdd, topScreen]

                // 1. Odd visible width (1451) snapLeft (725) + snapRight (726) = 1451 with zero gap/overlap
                let winOnPrimary = CGRect(x: 200, y: 120, width: 900, height: 600)
                let snappedLeft = try expectNotNil(
                    WindowFrameCalculator.targetFrame(for: .snapLeft, currentFrame: winOnPrimary, screens: screens)
                )
                let snappedRight = try expectNotNil(
                    WindowFrameCalculator.targetFrame(for: .snapRight, currentFrame: winOnPrimary, screens: screens)
                )
                try expectEqual(snappedLeft, CGRect(x: 60, y: 38, width: 725, height: 880))
                try expectEqual(snappedRight, CGRect(x: 785, y: 38, width: 726, height: 880))
                try expectEqual(snappedLeft.maxX, snappedRight.minX)
                try expectEqual(snappedLeft.width + snappedRight.width, primaryOdd.visibleFrame.width)

                // 2. Snap & center on negative-origin left display
                let oversizedOnLeft = CGRect(x: -1800, y: -100, width: 2400, height: 1600)
                let centeredLeft = try expectNotNil(
                    WindowFrameCalculator.targetFrame(for: .center, currentFrame: oversizedOnLeft, screens: screens)
                )
                try expectEqual(centeredLeft, leftScreen.visibleFrame)

                // 3. 3-display moveToNextScreen wrap-around (leftScreen -> primaryOdd -> topScreen -> leftScreen)
                let startOnLeft = CGRect(x: -1440, y: 100, width: 800, height: 500)
                let onPrimary = try expectNotNil(
                    WindowFrameCalculator.targetFrame(for: .moveToNextScreen, currentFrame: startOnLeft, screens: screens)
                )
                try expect(primaryOdd.visibleFrame.contains(onPrimary))
                let onTop = try expectNotNil(
                    WindowFrameCalculator.targetFrame(for: .moveToNextScreen, currentFrame: onPrimary, screens: screens)
                )
                try expect(topScreen.visibleFrame.contains(onTop))
                let backOnLeft = try expectNotNil(
                    WindowFrameCalculator.targetFrame(for: .moveToNextScreen, currentFrame: onTop, screens: screens)
                )
                try expect(leftScreen.visibleFrame.contains(backOnLeft))

                // 4. Off-center straddling window resolves by largest overlap area; empty screens returns nil
                let straddling = CGRect(x: -200, y: 100, width: 1000, height: 500) // center at x=300 (on primary), test off-screen center too
                try expectEqual(WindowFrameCalculator.screenIndex(for: straddling, in: screens), 1)
                let mostlyLeftOffTop = CGRect(x: -1500, y: -600, width: 800, height: 600) // center (-1100, -300) outside leftScreen (-180..900), overlaps leftScreen by 800x180
                try expectEqual(WindowFrameCalculator.screenIndex(for: mostlyLeftOffTop, in: screens), 0)
                try expectNil(WindowFrameCalculator.screenIndex(for: winOnPrimary, in: []))
                try expectNil(WindowFrameCalculator.targetFrame(for: .maximize, currentFrame: winOnPrimary, screens: []))
            },

            TestCase("windowManagerFailureBranchesReturnFalseCleanly") {
                let screen = WindowScreenGeometry(
                    fullFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                    visibleFrame: CGRect(x: 0, y: 25, width: 1440, height: 875)
                )

                // Empty screens
                let noScreens = WindowManager(
                    backend: CoverageFakeWindowBackend(trusted: true, screens: [], frame: CGRect(x: 0, y: 0, width: 400, height: 300), setResult: true)
                )
                try expectEqual(noScreens.perform(.maximize), false)

                // No focused window
                let noWindow = WindowManager(
                    backend: CoverageFakeWindowBackend(trusted: true, screens: [screen], frame: nil, setResult: true)
                )
                try expectEqual(noWindow.perform(.maximize), false)

                // Single-screen moveToNextScreen
                let singleScreen = WindowManager(
                    backend: CoverageFakeWindowBackend(trusted: true, screens: [screen], frame: CGRect(x: 10, y: 30, width: 500, height: 400), setResult: true)
                )
                try expectEqual(singleScreen.perform(.moveToNextScreen), false)

                // AX setFocusedWindowFrame returns false (e.g. non-movable dialog)
                let unmovable = WindowManager(
                    backend: CoverageFakeWindowBackend(trusted: true, screens: [screen], frame: CGRect(x: 10, y: 30, width: 500, height: 400), setResult: false)
                )
                try expectEqual(unmovable.perform(.snapLeft), false)
            },
        ])
    }

    // MARK: - 7. ShortcutsRunner & PermissionsService Coverage

    private static func shortcutsAndPermissionsCoverageSuite() -> TestSuite {
        TestSuite("PlatformCoverage.ShortcutsAndPermissions", cases: [
            TestCase("shortcutsRunnerRejectsFlagsControlCharsUnlistedAndUnsupported") {
                let calls = CoverageLockedArray<[String]>()
                let runner = ShortcutsRunner(
                    listTimeout: 2.0,
                    runTimeout: 3.0,
                    supportedCheck: { true },
                    executor: { argv, _ in
                        calls.append(argv)
                        if argv == ["list"] {
                            return ShortcutsExecutionResult(
                                exitCode: 0,
                                stdout: "Focus On\n--help\n-i\n\u{0007}Bell\nMorning Focus\r\nFocus On\n"
                            )
                        }
                        return ShortcutsExecutionResult(exitCode: 0, stdout: "")
                    }
                )

                // listShortcuts strips flag-prefixed, control-char, blank, and duplicate entries
                try expectEqual(runner.listShortcuts(), ["Focus On", "Morning Focus"])
                try expectEqual(calls.snapshot().count, 1)

                // Rejects names starting with '-', control chars, empty/whitespace, >256 chars BEFORE invoking executor
                let rejectedBeforeExec = [
                    "-", "-i", "--help", "--version",
                    "", "   ", "\t",
                    "Focus\nOn", "Focus\rOn", "Focus\0On", "Focus\u{001B}On", "Focus\u{007F}On",
                    String(repeating: "X", count: 257),
                ]
                for bad in rejectedBeforeExec {
                    try expectEqual(runner.runShortcut(named: bad), false, "Expected '\(bad)' rejected before exec")
                }
                try expectEqual(calls.snapshot().count, 1, "Executor must not be called for invalid shortcut syntax")

                // Valid syntax absent from allowlist calls only ["list"], never ["run", ...]
                try expectEqual(runner.runShortcut(named: "Not Allowlisted"), false)
                try expectEqual(calls.snapshot(), [["list"], ["list"]])

                // Unsupported runner neither lists nor runs
                let unsupported = ShortcutsRunner(
                    supportedCheck: { false },
                    executor: { _, _ in
                        calls.append(["unexpected"])
                        return ShortcutsExecutionResult(exitCode: 0, stdout: "Focus On\n")
                    }
                )
                try expectEqual(unsupported.isSupported, false)
                try expectEqual(unsupported.listShortcuts(), [])
                try expectEqual(unsupported.runShortcut(named: "Focus On"), false)
                try expectEqual(calls.snapshot().count, 2)

                // Non-zero exit code & nil executor result on list and run
                let failingRun = ShortcutsRunner(
                    supportedCheck: { true },
                    executor: { argv, _ in
                        if argv == ["list"] {
                            return ShortcutsExecutionResult(exitCode: 0, stdout: "Broken Shortcut\n")
                        }
                        return ShortcutsExecutionResult(exitCode: 1, stdout: "")
                    }
                )
                try expectEqual(failingRun.runShortcut(named: "Broken Shortcut"), false)

                let nilExec = ShortcutsRunner(supportedCheck: { true }, executor: { _, _ in nil })
                try expectEqual(nilExec.listShortcuts(), [])
                try expectEqual(nilExec.runShortcut(named: "Focus On"), false)
            },

            TestCase("permissionsServiceNonPromptingReadChecksNeverTriggerPrompts") {
                let axPromptCalls = CoverageLockedCounter()
                let postPromptCalls = CoverageLockedCounter()
                let axState = CoverageLockedBool(false)
                let postState = CoverageLockedBool(true)

                let service = PermissionsService(
                    checkAccessibility: { axState.get() },
                    promptAccessibility: { axPromptCalls.increment() },
                    checkPostEvent: { postState.get() },
                    promptPostEvent: {
                        postPromptCalls.increment()
                        return true
                    }
                )

                // Repeated read checks must never invoke prompt closures
                for _ in 0..<5 {
                    try expectEqual(service.accessibilityTrusted, false)
                    try expectEqual(service.postEventAccessGranted, true)
                }
                axState.set(true)
                postState.set(false)
                try expectEqual(service.accessibilityTrusted, true)
                try expectEqual(service.postEventAccessGranted, false)
                try expectEqual(axPromptCalls.value, 0)
                try expectEqual(postPromptCalls.value, 0)

                // Live PermissionsService non-prompting reads (AXIsProcessTrusted + CGPreflightPostEventAccess)
                let live = PermissionsService()
                let liveAX = live.accessibilityTrusted
                let livePost = live.postEventAccessGranted
                try expect(liveAX == true || liveAX == false)
                try expect(livePost == true || livePost == false)
            },
        ])
    }

    // MARK: - 7b. Additional Adapter Failure & Fallback Branches

    private static func additionalAdapterEdgeCasesSuite() -> TestSuite {
        TestSuite("PlatformCoverage.AdapterEdgeBranches", cases: [
            TestCase("keyboardBacklightMediaKeyAppLauncherAndSystemActionsEdgeBranches") {
                // 1. KeyboardBacklightController: out-of-bounds clamping, NaN level, failed setLevel
                let kbClamped = KeyboardBacklightController(
                    backend: CoverageFakeBacklightBackend(available: true, level: 1.8, setSucceeds: false)
                )
                try expectEqual(kbClamped.isSupported, true)
                try expectApproxEqual(try expectNotNil(kbClamped.currentLevel()), 1.0)
                try expectNil(kbClamped.adjustLevel(delta: -0.2)) // setLevel failed -> nil
                try expectNil(kbClamped.adjustLevel(delta: .infinity))

                let kbNan = KeyboardBacklightController(
                    backend: CoverageFakeBacklightBackend(available: true, level: .nan, setSucceeds: true)
                )
                try expectNil(kbNan.currentLevel())
                try expectNil(kbNan.adjustLevel(delta: 0.1))

                // 2. MediaKeySender: sendNXKey when unsupported vs poster returning false
                let unsupportedSender = MediaKeySender(supported: false) { _ in true }
                try expectEqual(unsupportedSender.sendNXKey(MediaKeySender.nxKeyBrightnessDown), false)
                let failingPosterSender = MediaKeySender(supported: true) { _ in false }
                try expectEqual(failingPosterSender.send(.rewind), false)
                try expectEqual(failingPosterSender.sendNXKey(MediaKeySender.nxKeyBrightnessUp), false)

                // 3. AppLauncher: isSupported == true, installed app whose openApplication fails -> false
                let failingOpenLauncher = AppLauncher(
                    backend: CoverageFakeWorkspaceBackend(
                        focusSucceeds: false,
                        url: URL(fileURLWithPath: "/Applications/Test.app"),
                        openSucceeds: false
                    )
                )
                try expectEqual(failingOpenLauncher.isSupported, true)
                try expectEqual(failingOpenLauncher.launchOrFocus(bundleId: "com.example.Test"), false)

                // 4. SystemActions: missionControl falls back to CoreDock notification; screenshotWindow skips delayed key on failure
                let dockFallbackBackend = CoverageFakeSystemActionsBackend(
                    lockWorks: false,
                    dockWorks: true,
                    openWorks: false,
                    keyWorks: false
                )
                let dockFallbackSys = SystemActions(backend: dockFallbackBackend)
                try expectEqual(dockFallbackSys.isSupported, true)
                try expectEqual(dockFallbackSys.perform(.missionControl), true)
                try expectEqual(dockFallbackBackend.dockNotifications, [SystemActions.dockMissionControlNotification])
                try expectEqual(dockFallbackSys.perform(.screenshotWindow), false)
                try expectEqual(dockFallbackBackend.delayedKeyCount, 0)
                try expectEqual(dockFallbackSys.perform(.lockScreen), false)
                try expectEqual(dockFallbackSys.perform(.spotlight), false)
            },

            TestCase("configStoreLoadOrDefaultRefusesSymlinkConfigWithoutRotatingSymlink") {
                let tempRoot = FileManager.default.temporaryDirectory
                    .appendingPathComponent("mt-cov-storesym-\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: tempRoot) }

                let realSecret = tempRoot.appendingPathComponent("outside.json")
                try Data("{\"secret\":true}".utf8).write(to: realSecret)

                let configDir = tempRoot.appendingPathComponent("cfg", isDirectory: true)
                try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
                let symlinkConfig = configDir.appendingPathComponent(ConfigStore.configFileName)
                try FileManager.default.createSymbolicLink(at: symlinkConfig, withDestinationURL: realSecret)

                let store = ConfigStore(fileSystem: LocalFileSystem(directoryURL: configDir))
                try expectThrows(ConfigStoreError.self) {
                    _ = try store.load()
                }
                let fallback = store.loadOrDefault()
                try expectEqual(fallback.config, .defaultConfig())
                try expectEqual(fallback.recoveredFromCorruption, false)
                try expectEqual(fallback.loadedFromDisk, false)
                let warning = try expectNotNil(fallback.warning)
                try expect(!warning.isEmpty)
                // Symlink must remain untouched (never moved or overwritten)
                try expectThrows(ConfigStoreError.self) {
                    try store.save(.defaultConfig())
                }
            },
        ])
    }

    // MARK: - 8. Adversarial Config & ConfigStore Size-Cap / Malformed Input Tests

    private static func adversarialConfigStoreSuite() -> TestSuite {
        TestSuite("PlatformCoverage.AdversarialConfigStore", cases: [
            TestCase("oversizedFiles1048577And2000000RejectedBeforeReadAndRotatedToCorruptBackup") {
                let fixedDate = Date(timeIntervalSince1970: 1_766_620_800) // 2025-12-25 00:00:00 UTC
                let expectedStamp = ConfigStore.formatBackupTimestamp(fixedDate)

                // Part A: SpyFileSystem proves readData() is NEVER called when fileSize > 1_048_576
                for oversizeBytes: UInt64 in [1_048_577, 2_000_000] {
                    let spy = CoverageSpyFileSystem(reportedSize: oversizeBytes)
                    let store = ConfigStore(fileSystem: spy, dateProvider: { fixedDate })
                    let result = store.loadOrDefault()

                    try expectEqual(result.config, .defaultConfig())
                    try expectEqual(result.recoveredFromCorruption, true)
                    try expectEqual(result.loadedFromDisk, false)
                    try expectEqual(spy.readDataCalls, 0, "Oversized \(oversizeBytes)-byte file must be rejected BEFORE reading bytes")
                    let backup = try expectNotNil(result.backupURL)
                    try expectEqual(backup.lastPathComponent, "config.corrupt-\(expectedStamp).json")
                    try expectEqual(spy.movedPairs.count, 1)
                }

                // Part B: Real LocalFileSystem on disk rotates 1_048_577 and 2_000_000 byte files
                let tempDir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("mt-cov-oversize-\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: tempDir) }

                let localFS = LocalFileSystem(directoryURL: tempDir)
                let store = ConfigStore(fileSystem: localFS, dateProvider: { fixedDate })

                for (idx, byteCount) in [1_048_577, 2_000_000].enumerated() {
                    var payload = Data(repeating: UInt8(ascii: " "), count: byteCount)
                    payload[0] = UInt8(ascii: "{")
                    payload[byteCount - 1] = UInt8(ascii: "}")
                    try payload.write(to: store.configFileURL)

                    let outcome = store.loadOrDefault()
                    try outcome.config.validate()
                    try expectEqual(outcome.config, .defaultConfig())
                    try expectEqual(outcome.recoveredFromCorruption, true)
                    try expectEqual(outcome.loadedFromDisk, false)
                    try expectEqual(FileManager.default.fileExists(atPath: store.configFileURL.path), false)

                    let backupURL = try expectNotNil(outcome.backupURL)
                    let expectedName = idx == 0
                        ? "config.corrupt-\(expectedStamp).json"
                        : "config.corrupt-\(expectedStamp)-\(idx).json"
                    try expectEqual(backupURL.lastPathComponent, expectedName)
                    let quarantinedSize = try FileManager.default.attributesOfItem(atPath: backupURL.path)[.size] as? Int
                    try expectEqual(quarantinedSize, byteCount)
                }

                // Part C: Exact 1_048_576-byte valid JSON IS accepted; TOCTOU growth to 1_048_577 after stat is rejected
                let validEncoded = try JSONEncoder().encode(MagicTrackConfig.defaultConfig())
                var exact1MB = validEncoded
                exact1MB.append(contentsOf: repeatElement(UInt8(ascii: " "), count: Int(ConfigStore.maxConfigFileBytes) - validEncoded.count))
                try expectEqual(UInt64(exact1MB.count), ConfigStore.maxConfigFileBytes)
                try exact1MB.write(to: store.configFileURL)

                let exactOutcome = try store.load()
                try expectEqual(exactOutcome.loadedFromDisk, true)
                try expectEqual(exactOutcome.recoveredFromCorruption, false)
                try expectEqual(exactOutcome.config, .defaultConfig())

                let toctouSpy = CoverageSpyFileSystem(
                    reportedSize: 512,
                    readPayload: Data(repeating: UInt8(ascii: " "), count: 1_048_577)
                )
                let toctouOutcome = ConfigStore(fileSystem: toctouSpy, dateProvider: { fixedDate }).loadOrDefault()
                try expectEqual(toctouOutcome.recoveredFromCorruption, true)
                try expectEqual(toctouOutcome.config, .defaultConfig())
            },

            TestCase("malformedTruncatedWrongRootUTF8GarbageAndNulBytesQuarantinedSafely") {
                let tempDir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("mt-cov-malformed-\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: tempDir) }

                let fixedDate = Date(timeIntervalSince1970: 1_766_620_900)
                let store = ConfigStore(
                    fileSystem: LocalFileSystem(directoryURL: tempDir),
                    dateProvider: { fixedDate }
                )

                let validBytes = try JSONEncoder().encode(MagicTrackConfig.defaultConfig())

                var adversarialRawPayloads: [Data] = [
                    Data(), // 0-byte empty file
                    Data("   \n\t\r  ".utf8),
                    Data("{".utf8),
                    Data("{\"schemaVersion\":1,".utf8),
                    validBytes.prefix(16),
                    validBytes.prefix(validBytes.count / 2),
                    validBytes.dropLast(1),
                    validBytes + Data("TRAILING_GARBAGE".utf8),
                    // Wrong JSON root types
                    Data("[]".utf8),
                    Data("[1, 2, 3]".utf8),
                    Data("1".utf8),
                    Data("-999.99".utf8),
                    Data("\"schemaVersion\"".utf8),
                    Data("null".utf8),
                    Data("true".utf8),
                    Data("false".utf8),
                    // Invalid UTF-8 byte sequences & BOM/surrogates
                    Data([0xFF, 0xFE, 0xFD, 0xFC, 0x80, 0xBF]),
                    Data([0xC3, 0x28, 0xA0, 0xA1]),
                    Data([0xE2, 0x28, 0xA1]),
                    Data([0xF0, 0x28, 0x8C, 0xBC]),
                    Data("{\"schemaVersion\":\"\\uD800\"}".utf8),
                    // Embedded NUL bytes & raw NUL buffers
                    Data(repeating: 0x00, count: 64),
                    Data("{\"schemaVersion\":1,\u{0000}\"general\":{\"enabled\":true}}".utf8),
                    // Deeply nested brackets
                    Data((String(repeating: "[", count: 256) + String(repeating: "]", count: 256)).utf8),
                ]

                // Also add NUL-injected copy of an otherwise valid JSON document
                var nulInValid = validBytes
                nulInValid[nulInValid.count / 3] = 0x00
                adversarialRawPayloads.append(nulInValid)

                for (index, rawPayload) in adversarialRawPayloads.enumerated() {
                    try rawPayload.write(to: store.configFileURL)
                    let outcome = store.loadOrDefault()
                    try outcome.config.validate()
                    try expectEqual(outcome.config, .defaultConfig(), "Payload #\(index) must yield defaultConfig")
                    try expectEqual(outcome.recoveredFromCorruption, true, "Payload #\(index) must mark recovery")
                    try expectEqual(outcome.loadedFromDisk, false)
                    try expectEqual(FileManager.default.fileExists(atPath: store.configFileURL.path), false)

                    let backupURL = try expectNotNil(outcome.backupURL, "Payload #\(index) must rotate to backup")
                    try expect(backupURL.lastPathComponent.hasPrefix("config.corrupt-"))
                    try expect(backupURL.lastPathComponent.hasSuffix(".json"))
                    try expectEqual(try Data(contentsOf: backupURL), rawPayload)
                }
            },
        ])
    }

    // MARK: - 9. Deterministic Seeded Fuzz Suite (250+ Mutated Payloads)

    private static func seededConfigFuzzSuite() -> TestSuite {
        TestSuite("PlatformCoverage.SeededConfigFuzz", cases: [
            TestCase("deterministicSeededFuzz250PlusAdversarialPayloadsNeverCrashAndAlwaysQuarantine") {
                let tempDir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("mt-cov-fuzz-\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: tempDir) }

                let fixedDate = Date(timeIntervalSince1970: 1_766_621_000)
                let store = ConfigStore(
                    fileSystem: LocalFileSystem(directoryURL: tempDir),
                    dateProvider: { fixedDate }
                )

                let baseData = try JSONEncoder().encode(MagicTrackConfig.defaultConfig())
                guard let baseRoot = try JSONSerialization.jsonObject(with: baseData) as? [String: Any] else {
                    try fail("Expected base MagicTrackConfig to serialize as JSON dictionary")
                }

                var payloads: [(label: String, data: Data)] = []

                func addJSON(_ label: String, mutate: (inout [String: Any]) -> Void) throws {
                    var copy = baseRoot
                    mutate(&copy)
                    let encoded = try JSONSerialization.data(withJSONObject: copy, options: [.sortedKeys])
                    payloads.append((label, encoded))
                }

                // 1. Unknown schemaVersion mutations (0, 2, -1, 99, Int.max)
                for ver in [0, 2, -1, 99, 999_999] {
                    try addJSON("schemaVersion=\(ver)") { root in
                        root["schemaVersion"] = ver
                    }
                }

                // 2. Out-of-range geometry & overlapping left+right >= 0.8 / top+bottom >= 0.8
                let badGeometries: [(Double, Double, Double, Double, Int)] = [
                    (0.01, 0.12, 0.18, 0.18, 6),  // left < 0.02
                    (0.61, 0.12, 0.18, 0.18, 6),  // left > 0.60
                    (-0.5, 0.12, 0.18, 0.18, 6),  // negative left
                    (0.12, 0.0, 0.18, 0.18, 6),   // right == 0
                    (0.12, 0.75, 0.18, 0.18, 6),  // right > 0.60
                    (0.12, 0.12, 0.019, 0.18, 6), // top < 0.02
                    (0.12, 0.12, 0.18, 0.65, 6),  // bottom > 0.60
                    (0.40, 0.40, 0.18, 0.18, 6),  // left + right == 0.80 (must be strictly < 0.8)
                    (0.50, 0.35, 0.18, 0.18, 6),  // left + right == 0.85
                    (0.12, 0.12, 0.40, 0.40, 6),  // top + bottom == 0.80
                    (0.12, 0.12, 0.55, 0.30, 6),  // top + bottom == 0.85
                ]
                for (idx, g) in badGeometries.enumerated() {
                    try addJSON("badGeometry-\(idx)") { root in
                        root["zones"] = [
                            "leftEdgeWidth": g.0,
                            "rightEdgeWidth": g.1,
                            "topRowHeight": g.2,
                            "bottomCornerHeight": g.3,
                            "buttonCount": g.4,
                        ]
                    }
                }

                // 3. Invalid buttonCounts: 0, 4, 7, 999, -1
                for badButtons in [0, 4, 7, 999, -1] {
                    try addJSON("buttonCount=\(badButtons)") { root in
                        var zones = (root["zones"] as? [String: Any]) ?? [:]
                        zones["buttonCount"] = badButtons
                        root["zones"] = zones
                    }
                }

                // 4. NaN / Infinity / -Infinity strings and raw unquoted literals
                let baseString = String(decoding: baseData, as: UTF8.self)
                for nonFiniteToken in ["\"NaN\"", "\"Infinity\"", "\"-Infinity\"", "NaN", "Infinity", "-Infinity", "1e999"] {
                    let replaced = baseString.replacingOccurrences(of: "0.12", with: nonFiniteToken)
                    payloads.append(("nonFinite-\(nonFiniteToken)", Data(replaced.utf8)))
                }

                // 5. Negative cooldowns & out-of-range engine/slider tuning
                let badEngineMutations: [[String: Any]] = [
                    ["actionCooldownMs": -1],
                    ["actionCooldownMs": -50_000],
                    ["actionCooldownMs": 5001],
                    ["maxActionsPerSecond": 0],
                    ["maxActionsPerSecond": -5],
                    ["maxActionsPerSecond": 61],
                    ["forcePressPressureThreshold": 0.05],
                    ["forcePressPressureThreshold": 1.05],
                    ["tapMaxDuration": 0.01],
                    ["tapMaxDuration": 3.0],
                    ["tapMaxMovement": 0.0],
                    ["tapMaxMovement": 0.75],
                ]
                for (idx, patch) in badEngineMutations.enumerated() {
                    try addJSON("badEngine-\(idx)") { root in
                        var engine = (root["engine"] as? [String: Any]) ?? [:]
                        for (k, v) in patch { engine[k] = v }
                        root["engine"] = engine
                    }
                }

                let badSliderMutations: [[String: Any]] = [
                    ["brightnessStep": 0.0],
                    ["brightnessStep": -0.1],
                    ["brightnessStep": 0.5],
                    ["brightnessSensitivity": 0.05],
                    ["brightnessSensitivity": 5.5],
                    ["volumeStep": 0.001],
                    ["volumeSensitivity": -1.0],
                    ["twoFingerSensitivity": 99.0],
                ]
                for (idx, patch) in badSliderMutations.enumerated() {
                    try addJSON("badSlider-\(idx)") { root in
                        var sliders = (root["sliders"] as? [String: Any]) ?? [:]
                        for (k, v) in patch { sliders[k] = v }
                        root["sliders"] = sliders
                    }
                }

                // 6. Empty modifiers while general.enabled == true
                try addJSON("emptyModifiersWhileEnabled") { root in
                    root["general"] = ["enabled": true, "launchAtLogin": false]
                    root["activation"] = ["modifiers": [String]()]
                }

                // 7. Unknown ActionKind discriminators ("shell", "appleScript", "exec", etc.)
                let forbiddenKinds = [
                    "shell", "appleScript", "exec", "osascript", "bash", "openURL", "process", "", "NONE",
                ]
                for kindName in forbiddenKinds {
                    try addJSON("unknownActionKind-\(kindName)") { root in
                        var corners = (root["corners"] as? [String: Any]) ?? [:]
                        corners["topLeft"] = ["kind": kindName, "command": "id"]
                        root["corners"] = corners
                    }
                }

                // 8. Adversarial bundle IDs (path traversal, spaces, shell metacharacters)
                let adversarialBundleIds = [
                    "../../bin/sh",
                    "../../../usr/bin/env",
                    "com.apple.Safari;id",
                    "com.apple.Safari|cat /etc/passwd",
                    "com.apple.Safari && whoami",
                    "com.apple.`uname`",
                    "com.apple.$(id)",
                    "com.apple. Safari",
                    "Safari",
                    "",
                    "com..Safari",
                    "com.apple_bad.App",
                    "com.apple.Safari\nEvil",
                    "com." + String(repeating: "b", count: 260),
                ]
                for (idx, badBundle) in adversarialBundleIds.enumerated() {
                    try addJSON("badBundleId-\(idx)") { root in
                        var corners = (root["corners"] as? [String: Any]) ?? [:]
                        corners["topRight"] = ["kind": "launchApp", "bundleId": badBundle]
                        root["corners"] = corners
                    }
                }

                // 9. Adversarial shortcut names (--help, -i, \n, \0, control chars, >256 chars)
                let adversarialShortcuts = [
                    "--help",
                    "-i",
                    "-",
                    "--input-path=/etc/hosts",
                    "",
                    "   ",
                    "Run\nEvil",
                    "Run\rEvil",
                    "Run\tEvil",
                    "Run\u{0000}Evil",
                    "Run\u{001B}Evil",
                    "Run\u{007F}Evil",
                    String(repeating: "Q", count: 257),
                ]
                for (idx, badShortcut) in adversarialShortcuts.enumerated() {
                    try addJSON("badShortcut-\(idx)") { root in
                        var corners = (root["corners"] as? [String: Any]) ?? [:]
                        corners["bottomLeft"] = ["kind": "runShortcut", "name": badShortcut]
                        root["corners"] = corners
                    }
                }

                // 10. Custom gesture violations: 0/1/2/17 samples, 0/1/513 points, out-of-range coords, >16,384 total points
                let validPoint: [String: Double] = ["x": 0.4, "y": 0.5]
                let validSample: [[String: Double]] = [validPoint, ["x": 0.6, "y": 0.7]]

                for badSampleCount in [0, 1, 2, 17] {
                    try addJSON("gestureSamples=\(badSampleCount)") { root in
                        var gestures = (root["gestures"] as? [String: Any]) ?? [:]
                        gestures["customGestures"] = [[
                            "id": UUID().uuidString,
                            "name": "BadSamples",
                            "samples": Array(repeating: validSample, count: badSampleCount),
                            "action": ["kind": "none"],
                            "enabled": true,
                        ]]
                        root["gestures"] = gestures
                    }
                }

                for badPointCount in [0, 1, 513] {
                    try addJSON("gesturePoints=\(badPointCount)") { root in
                        var gestures = (root["gestures"] as? [String: Any]) ?? [:]
                        let badStroke = Array(repeating: validPoint, count: badPointCount)
                        gestures["customGestures"] = [[
                            "id": UUID().uuidString,
                            "name": "BadPoints",
                            "samples": [badStroke, validSample, validSample],
                            "action": ["kind": "none"],
                            "enabled": true,
                        ]]
                        root["gestures"] = gestures
                    }
                }

                for badCoord in [-0.26, 1.26, -999.0, 999.0] {
                    try addJSON("gestureCoord=\(badCoord)") { root in
                        var gestures = (root["gestures"] as? [String: Any]) ?? [:]
                        let outOfBoundsSample: [[String: Double]] = [["x": badCoord, "y": 0.5], validPoint]
                        gestures["customGestures"] = [[
                            "id": UUID().uuidString,
                            "name": "OutOfBoundsCoord",
                            "samples": [outOfBoundsSample, validSample, validSample],
                            "action": ["kind": "none"],
                            "enabled": true,
                        ]]
                        root["gestures"] = gestures
                    }
                }

                // > 16,384 total custom gesture points (11 gestures * 3 samples * 500 points = 16,500 > 16,384)
                try addJSON("gestureTotalPointsExceed16384") { root in
                    var gestures = (root["gestures"] as? [String: Any]) ?? [:]
                    let stroke500 = Array(repeating: validPoint, count: 500)
                    var many: [[String: Any]] = []
                    for idx in 0..<11 {
                        many.append([
                            "id": UUID().uuidString,
                            "name": "Heavy-\(idx)",
                            "samples": [stroke500, stroke500, stroke500],
                            "action": ["kind": "none"],
                            "enabled": true,
                        ])
                    }
                    gestures["customGestures"] = many
                    root["gestures"] = gestures
                }

                // > 32 custom gestures (33 valid custom gestures) & duplicate custom gesture UUID
                try addJSON("tooManyCustomGestures33") { root in
                    var gestures = (root["gestures"] as? [String: Any]) ?? [:]
                    gestures["customGestures"] = (0..<33).map { idx in
                        [
                            "id": UUID().uuidString,
                            "name": "G-\(idx)",
                            "samples": [validSample, validSample, validSample],
                            "action": ["kind": "none"],
                            "enabled": true,
                        ] as [String: Any]
                    }
                    root["gestures"] = gestures
                }

                try addJSON("duplicateTopButtonIds") { root in
                    root["topButtons"] = [
                        ["id": 0, "label": "A", "primaryAction": ["kind": "none"], "forcePressAction": ["kind": "none"]],
                        ["id": 0, "label": "B", "primaryAction": ["kind": "none"], "forcePressAction": ["kind": "none"]],
                    ]
                }

                // 11. Deterministic SplitMix64 PRNG fuzz loop to push total > 240 mutated payloads
                var rng = SplitMix64(seed: 0x4D61_6769_6354_726B) // "MagicTrk"
                let topLevelKeys = Array(baseRoot.keys).sorted()

                for iteration in 0..<160 {
                    switch iteration % 5 {
                    case 0:
                        // Delete a required top-level key
                        let droppedKey = topLevelKeys[Int(rng.next() % UInt64(topLevelKeys.count))]
                        try addJSON("prng-dropKey-\(iteration)-\(droppedKey)") { root in
                            root.removeValue(forKey: droppedKey)
                        }
                    case 1:
                        // Replace a required top-level section with wrong JSON type
                        let targetKey = topLevelKeys[Int(rng.next() % UInt64(topLevelKeys.count))]
                        let wrongValues: [Any] = [NSNull(), "corrupt", 12345, [1, 2, 3], false]
                        let chosen = wrongValues[Int(rng.next() % UInt64(wrongValues.count))]
                        try addJSON("prng-wrongType-\(iteration)-\(targetKey)") { root in
                            root[targetKey] = chosen
                        }
                    case 2:
                        // Random out-of-bounds numerical mutations on zones/sliders/engine/gestures
                        let sign: Double = (rng.next() & 1) == 0 ? -1.0 : 1.0
                        let extreme = sign * (10.0 + Double(rng.next() % 100_000))
                        try addJSON("prng-extremeNumber-\(iteration)") { root in
                            var gestures = (root["gestures"] as? [String: Any]) ?? [:]
                            gestures["scoreThreshold"] = extreme
                            root["gestures"] = gestures
                        }
                    case 3:
                        // Random truncation + byte bit-flips of valid JSON
                        let cut = max(1, Int(rng.next() % UInt64(baseData.count)))
                        var slice = Data(baseData.prefix(cut))
                        let flipCount = 1 + Int(rng.next() % 6)
                        for _ in 0..<flipCount {
                            let pos = Int(rng.next() % UInt64(slice.count))
                            slice[pos] ^= UInt8(truncatingIfNeeded: (rng.next() % 255) + 1)
                        }
                        payloads.append(("prng-truncatedBitFlip-\(iteration)", slice))
                    default:
                        // Random binary garbage / control-byte buffer
                        let length = 1 + Int(rng.next() % 512)
                        var raw = Data(count: length)
                        for idx in 0..<length {
                            raw[idx] = UInt8(truncatingIfNeeded: rng.next())
                        }
                        payloads.append(("prng-randomBytes-\(iteration)", raw))
                    }
                }

                try expect(payloads.count >= 240, "Expected at least 240 adversarial fuzz payloads, got \(payloads.count)")

                var seenBackups = Set<String>()
                for (index, entry) in payloads.enumerated() {
                    try entry.data.write(to: store.configFileURL)

                    let outcome = store.loadOrDefault()
                    try outcome.config.validate()
                    try expectEqual(
                        outcome.config,
                        .defaultConfig(),
                        "Fuzz case #\(index) (\(entry.label)) must recover to defaultConfig"
                    )
                    try expectEqual(
                        outcome.recoveredFromCorruption,
                        true,
                        "Fuzz case #\(index) (\(entry.label)) must quarantine and report corruption recovery"
                    )
                    try expectEqual(outcome.loadedFromDisk, false)
                    try expectEqual(
                        FileManager.default.fileExists(atPath: store.configFileURL.path),
                        false,
                        "Fuzz case #\(index) (\(entry.label)) must move bad config.json aside"
                    )

                    let backupURL = try expectNotNil(
                        outcome.backupURL,
                        "Fuzz case #\(index) (\(entry.label)) must record backupURL"
                    )
                    try expect(backupURL.lastPathComponent.hasPrefix("config.corrupt-"))
                    try expect(backupURL.lastPathComponent.hasSuffix(".json"))
                    try expect(
                        seenBackups.insert(backupURL.lastPathComponent).inserted,
                        "Backup filename \(backupURL.lastPathComponent) must never overwrite an existing backup"
                    )
                    try expectEqual(try Data(contentsOf: backupURL), entry.data)
                }
            },
        ])
    }
}

// MARK: - Deterministic PRNG (SplitMix64)

private struct SplitMix64: Sendable {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

// MARK: - Thread-Safe Test Fakes & Spies (Zero Real Hardware / OS Side Effects)

private final class CoverageLockedBool: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Bool

    init(_ initial: Bool) {
        self.value = initial
    }

    func get() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func set(_ newValue: Bool) {
        lock.lock()
        value = newValue
        lock.unlock()
    }
}

private final class CoverageLockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    func increment() {
        lock.lock()
        count += 1
        lock.unlock()
    }
}

private final class CoverageLockedArray<Element: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Element] = []

    func append(_ element: Element) {
        lock.lock()
        storage.append(element)
        lock.unlock()
    }

    func snapshot() -> [Element] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

private final class CoverageFakeClock: ClockProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Double

    init(now: Double) {
        self.current = now
    }

    func now() -> Double {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func advance(by delta: Double) {
        lock.lock()
        current += delta
        lock.unlock()
    }
}

private final class CoverageFakeMediaKeySender: MediaKeySending, @unchecked Sendable {
    private let lock = NSLock()
    private var _sent: [MediaKeyAction] = []
    let isSupported: Bool
    private let shouldSucceed: Bool

    init(isSupported: Bool = true, shouldSucceed: Bool = true) {
        self.isSupported = isSupported
        self.shouldSucceed = shouldSucceed
    }

    var sent: [MediaKeyAction] {
        lock.lock()
        defer { lock.unlock() }
        return _sent
    }

    func send(_ key: MediaKeyAction) -> Bool {
        guard isSupported, shouldSucceed else { return false }
        lock.lock()
        _sent.append(key)
        lock.unlock()
        return true
    }
}

private final class CoverageFakeAppLauncher: AppLaunching, @unchecked Sendable {
    private let lock = NSLock()
    private var _launched: [String] = []
    private let shouldSucceed: Bool
    var isSupported: Bool { true }

    init(shouldSucceed: Bool = true) {
        self.shouldSucceed = shouldSucceed
    }

    var launched: [String] {
        lock.lock()
        defer { lock.unlock() }
        return _launched
    }

    func launchOrFocus(bundleId: String) -> Bool {
        guard ActionKind.isValidBundleId(bundleId), shouldSucceed else { return false }
        lock.lock()
        _launched.append(bundleId)
        lock.unlock()
        return true
    }
}

private final class CoverageFakeShortcutsRunner: ShortcutsRunning, @unchecked Sendable {
    private let lock = NSLock()
    private let allowed: [String]
    private let shouldSucceed: Bool
    private var _ran: [String] = []
    var isSupported: Bool { true }

    init(allowed: [String] = [], shouldSucceed: Bool = true) {
        self.allowed = allowed
        self.shouldSucceed = shouldSucceed
    }

    var ran: [String] {
        lock.lock()
        defer { lock.unlock() }
        return _ran
    }

    func listShortcuts() -> [String] {
        allowed.filter(ActionKind.isValidShortcutName)
    }

    func runShortcut(named name: String) -> Bool {
        guard ActionKind.isValidShortcutName(name), listShortcuts().contains(name), shouldSucceed else {
            return false
        }
        lock.lock()
        _ran.append(name)
        lock.unlock()
        return true
    }
}

private final class CoverageFakeWindowManager: WindowManaging, @unchecked Sendable {
    private let lock = NSLock()
    private var _performed: [WindowAction] = []
    private let shouldSucceed: Bool
    var isSupported: Bool { true }

    init(shouldSucceed: Bool = true) {
        self.shouldSucceed = shouldSucceed
    }

    var performed: [WindowAction] {
        lock.lock()
        defer { lock.unlock() }
        return _performed
    }

    func perform(_ action: WindowAction) -> Bool {
        guard shouldSucceed else { return false }
        lock.lock()
        _performed.append(action)
        lock.unlock()
        return true
    }
}

private final class CoverageFakeSystemActions: SystemActionPerforming, @unchecked Sendable {
    private let lock = NSLock()
    private var _performed: [SystemAction] = []
    private let shouldSucceed: Bool
    var isSupported: Bool { true }

    init(shouldSucceed: Bool = true) {
        self.shouldSucceed = shouldSucceed
    }

    var performed: [SystemAction] {
        lock.lock()
        defer { lock.unlock() }
        return _performed
    }

    func perform(_ action: SystemAction) -> Bool {
        guard shouldSucceed else { return false }
        lock.lock()
        _performed.append(action)
        lock.unlock()
        return true
    }
}

private final class CoverageFakeTapHandle: PointerTapHandle, @unchecked Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (reenables: 0, invalidates: 0))

    var reenableCount: Int { state.withLock { $0.reenables } }
    var invalidateCount: Int { state.withLock { $0.invalidates } }

    func reenable() {
        state.withLock { $0.reenables += 1 }
    }

    func invalidate() {
        state.withLock { $0.invalidates += 1 }
    }
}

private final class CoverageFakeTapBackend: PointerTapBackend, @unchecked Sendable {
    struct State {
        var shouldSucceed: Bool
        var createCount = 0
        var lastMask: CGEventMask = 0
        var lastFallbackMask: CGEventMask = 0
        var lastHandle: CoverageFakeTapHandle?
        var lastHandler: (@Sendable (UInt32) -> PointerTapDecision)?
    }

    private let state: OSAllocatedUnfairLock<State>

    init(shouldSucceed: Bool) {
        self.state = OSAllocatedUnfairLock(initialState: State(shouldSucceed: shouldSucceed))
    }

    var createCount: Int { state.withLock { $0.createCount } }
    var lastMask: CGEventMask { state.withLock { $0.lastMask } }
    var lastFallbackMask: CGEventMask { state.withLock { $0.lastFallbackMask } }
    var lastHandle: CoverageFakeTapHandle? { state.withLock { $0.lastHandle } }

    func setShouldSucceed(_ value: Bool) {
        state.withLock { $0.shouldSucceed = value }
    }

    func simulateEvent(rawType: UInt32) -> PointerTapDecision? {
        let handler = state.withLock { $0.lastHandler }
        return handler?(rawType)
    }

    func createTap(
        mask: CGEventMask,
        fallbackMask: CGEventMask,
        handler: @escaping @Sendable (UInt32) -> PointerTapDecision
    ) -> (any PointerTapHandle)? {
        state.withLock { s in
            s.createCount += 1
            s.lastMask = mask
            s.lastFallbackMask = fallbackMask
            s.lastHandler = handler
            guard s.shouldSucceed else { return nil }
            let handle = CoverageFakeTapHandle()
            s.lastHandle = handle
            return handle
        }
    }
}

private final class CoverageSpyDDCTransport: DDCTransporting, @unchecked Sendable {
    let isAvailable: Bool
    private let ids: [String]
    private let readings: [String: DDCPacket.VCPReading?]
    private let writable: Set<String>
    private let lock = NSLock()
    private var _written: [String: UInt16] = [:]
    private var _readCounts: [String: Int] = [:]

    init(
        available: Bool,
        displayIds: [String],
        readings: [String: DDCPacket.VCPReading?],
        writableIds: Set<String>
    ) {
        self.isAvailable = available
        self.ids = displayIds
        self.readings = readings
        self.writable = writableIds
    }

    var written: [String: UInt16] {
        lock.lock()
        defer { lock.unlock() }
        return _written
    }

    var readCounts: [String: Int] {
        lock.lock()
        defer { lock.unlock() }
        return _readCounts
    }

    func displayIdentifiers() -> [String] {
        ids
    }

    func readBrightness(displayId: String) -> DDCPacket.VCPReading? {
        lock.lock()
        _readCounts[displayId, default: 0] += 1
        lock.unlock()
        return readings[displayId] ?? nil
    }

    func writeBrightness(displayId: String, rawValue: UInt16) -> Bool {
        guard writable.contains(displayId) else { return false }
        lock.lock()
        _written[displayId] = rawValue
        lock.unlock()
        return true
    }
}

private final class CoverageFakeDDC: DDCControlling, @unchecked Sendable {
    private let lock = NSLock()
    let isSupported: Bool
    private var level: Double

    init(supported: Bool, level: Double) {
        self.isSupported = supported
        self.level = level
    }

    func connectedDisplayCount() -> Int {
        isSupported ? 1 : 0
    }

    func adjustExternalBrightness(delta: Double) -> Double? {
        guard isSupported, delta.isFinite else { return nil }
        lock.lock()
        defer { lock.unlock() }
        level = min(max(level + delta, 0.0), 1.0)
        return level
    }
}

private final class CoverageFakeBuiltInBrightness: BuiltInBrightnessBackend, @unchecked Sendable {
    private let lock = NSLock()
    let isAvailable: Bool
    private var level: Double

    init(available: Bool, level: Double) {
        self.isAvailable = available
        self.level = level
    }

    func getBrightness() -> Double? {
        guard isAvailable else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return level
    }

    func setBrightness(_ value: Double) -> Bool {
        guard isAvailable, value.isFinite else { return false }
        lock.lock()
        level = value
        lock.unlock()
        return true
    }
}

private final class CoverageFakeAudioBackend: CoreAudioVolumeBackend, @unchecked Sendable {
    private let lock = NSLock()
    let hasScalarVolumeControl: Bool
    private var volume: Double?
    private var _muted: Bool?

    init(hasScalar: Bool, volume: Double?, muted: Bool?) {
        self.hasScalarVolumeControl = hasScalar
        self.volume = volume
        self._muted = muted
    }

    var muted: Bool? {
        lock.lock()
        defer { lock.unlock() }
        return _muted
    }

    func getVolume() -> Double? {
        lock.lock()
        defer { lock.unlock() }
        return volume
    }

    func setVolume(_ value: Double) -> Bool {
        guard hasScalarVolumeControl, value.isFinite else { return false }
        lock.lock()
        volume = value
        lock.unlock()
        return true
    }

    func isMuted() -> Bool? {
        lock.lock()
        defer { lock.unlock() }
        return _muted
    }

    func setMuted(_ muted: Bool) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard _muted != nil else { return false }
        _muted = muted
        return true
    }
}

private final class CoverageFakeWindowBackend: FocusedWindowBackend, @unchecked Sendable {
    let isAccessibilityTrusted: Bool
    private let screens: [WindowScreenGeometry]
    private let frame: CGRect?
    private let setResult: Bool

    init(trusted: Bool, screens: [WindowScreenGeometry], frame: CGRect?, setResult: Bool) {
        self.isAccessibilityTrusted = trusted
        self.screens = screens
        self.frame = frame
        self.setResult = setResult
    }

    func currentScreens() -> [WindowScreenGeometry] {
        screens
    }

    func focusedWindowFrame() -> CGRect? {
        frame
    }

    func setFocusedWindowFrame(_ frame: CGRect) -> Bool {
        setResult
    }
}

private final class CoverageFakeBacklightBackend: KeyboardBacklightBackend, @unchecked Sendable {
    let isAvailable: Bool
    private let level: Double?
    private let setSucceeds: Bool

    init(available: Bool, level: Double?, setSucceeds: Bool) {
        self.isAvailable = available
        self.level = level
        self.setSucceeds = setSucceeds
    }

    func getLevel() -> Double? {
        level
    }

    func setLevel(_ value: Double) -> Bool {
        setSucceeds
    }
}

private final class CoverageFakeWorkspaceBackend: WorkspaceAppBackend, @unchecked Sendable {
    private let focusSucceeds: Bool
    private let url: URL?
    private let openSucceeds: Bool

    init(focusSucceeds: Bool, url: URL?, openSucceeds: Bool) {
        self.focusSucceeds = focusSucceeds
        self.url = url
        self.openSucceeds = openSucceeds
    }

    func focusRunningApp(bundleId: String) -> Bool {
        focusSucceeds
    }

    func applicationURL(bundleId: String) -> URL? {
        url
    }

    func openApplication(at url: URL) -> Bool {
        openSucceeds
    }
}

private final class CoverageFakeSystemActionsBackend: SystemActionsBackend, @unchecked Sendable {
    private let lock = NSLock()
    private let lockWorks: Bool
    private let dockWorks: Bool
    private let openWorks: Bool
    private let keyWorks: Bool
    private var _dockNotifications: [String] = []
    private var _delayedKeyCount = 0

    init(lockWorks: Bool, dockWorks: Bool, openWorks: Bool, keyWorks: Bool) {
        self.lockWorks = lockWorks
        self.dockWorks = dockWorks
        self.openWorks = openWorks
        self.keyWorks = keyWorks
    }

    var dockNotifications: [String] {
        lock.lock()
        defer { lock.unlock() }
        return _dockNotifications
    }

    var delayedKeyCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _delayedKeyCount
    }

    func lockScreenImmediate() -> Bool {
        lockWorks
    }

    func sendDockNotification(_ notification: String) -> Bool {
        guard dockWorks else { return false }
        lock.lock()
        _dockNotifications.append(notification)
        lock.unlock()
        return true
    }

    func openApplication(at url: URL) -> Bool {
        openWorks
    }

    func postKeyCombo(keyCode: CGKeyCode, flags: CGEventFlags) -> Bool {
        keyWorks
    }

    func postDelayedKey(keyCode: CGKeyCode, flags: CGEventFlags, delaySeconds: TimeInterval) {
        lock.lock()
        _delayedKeyCount += 1
        lock.unlock()
    }
}

private final class CoverageSpyFileSystem: SymlinkCheckingFileSystem, @unchecked Sendable {
    let directoryURL = URL(fileURLWithPath: "/tmp/magictrack-spy-fs", isDirectory: true)
    private let lock = NSLock()
    private let reportedSize: UInt64
    private let readPayload: Data
    private var existingPaths: Set<String>
    private var _readDataCalls = 0
    private var _movedPairs: [(String, String)] = []

    init(reportedSize: UInt64, readPayload: Data = Data()) {
        self.reportedSize = reportedSize
        self.readPayload = readPayload
        let configPath = directoryURL.appendingPathComponent(ConfigStore.configFileName).path
        self.existingPaths = [directoryURL.path, configPath]
    }

    var readDataCalls: Int {
        lock.lock()
        defer { lock.unlock() }
        return _readDataCalls
    }

    var movedPairs: [(String, String)] {
        lock.lock()
        defer { lock.unlock() }
        return _movedPairs
    }

    func isSymlink(at url: URL) -> Bool {
        false
    }

    func fileExists(at url: URL) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return existingPaths.contains(url.path)
    }

    func fileSize(at url: URL) throws -> UInt64 {
        reportedSize
    }

    func readData(at url: URL) throws -> Data {
        lock.lock()
        _readDataCalls += 1
        lock.unlock()
        return readPayload
    }

    func writeAtomicData(_ data: Data, to url: URL, permissions: Int) throws {
        lock.lock()
        existingPaths.insert(url.path)
        lock.unlock()
    }

    func createDirectoryWithPermissions(at url: URL, permissions: Int) throws {
        lock.lock()
        existingPaths.insert(url.path)
        lock.unlock()
    }

    func setPermissions(_ permissions: Int, at url: URL) throws {}

    func moveItem(at source: URL, to destination: URL) throws {
        lock.lock()
        existingPaths.remove(source.path)
        existingPaths.insert(destination.path)
        _movedPairs.append((source.path, destination.path))
        lock.unlock()
    }
}
