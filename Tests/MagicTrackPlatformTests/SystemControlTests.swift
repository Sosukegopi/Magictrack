import CoreGraphics
import Foundation
import MagicTrackCore
import MagicTrackPlatform
import MagicTrackTestKit

public enum SystemControlTests {
    public static func suites() -> [TestSuite] {
        [
            actionDispatcherSuite(),
            ddcSuite(),
            brightnessSuite(),
            volumeSuite(),
            keyboardBacklightSuite(),
            mediaKeySenderSuite(),
            appLauncherSuite(),
            shortcutsRunnerSuite(),
            windowManagerSuite(),
            systemActionsSuite(),
            permissionsAndHardwareSuite(),
        ]
    }

    // MARK: - ActionDispatcher

    private static func actionDispatcherSuite() -> TestSuite {
        TestSuite("ActionDispatcher", cases: [
            TestCase("noneIsNoOpAndDoesNotConsumeRateLimit") {
                let media = FakeMediaKeySender()
                let launcher = FakeAppLauncher()
                let shortcuts = FakeShortcutsRunner()
                let windows = FakeWindowManager()
                let system = FakeSystemActions()
                let limiter = FakeRateLimiter(allow: true)
                let dispatcher = ActionDispatcher(
                    mediaKeySender: media,
                    appLauncher: launcher,
                    shortcutsRunner: shortcuts,
                    windowManager: windows,
                    systemActions: system,
                    rateLimiter: { limiter.check($0) }
                )

                try expectEqual(dispatcher.dispatch(.none), false)
                try expectEqual(limiter.checkedActions.count, 0)
                try expectEqual(media.sent.count, 0)
            },
            TestCase("routesEveryActionKindCase") {
                let media = FakeMediaKeySender()
                let launcher = FakeAppLauncher()
                let shortcuts = FakeShortcutsRunner(allowed: ["Focus On"])
                let windows = FakeWindowManager()
                let system = FakeSystemActions()
                let dispatcher = ActionDispatcher(
                    mediaKeySender: media,
                    appLauncher: launcher,
                    shortcutsRunner: shortcuts,
                    windowManager: windows,
                    systemActions: system
                )

                for key in MediaKeyAction.allCases {
                    try expect(dispatcher.dispatch(.mediaKey(key)))
                }
                try expectEqual(media.sent, MediaKeyAction.allCases)

                try expect(dispatcher.dispatch(.launchApp(bundleId: "com.apple.Safari")))
                try expectEqual(launcher.launched, ["com.apple.Safari"])

                try expect(dispatcher.dispatch(.runShortcut(name: "Focus On")))
                try expectEqual(shortcuts.ran, ["Focus On"])

                for action in WindowAction.allCases {
                    try expect(dispatcher.dispatch(.windowAction(action)))
                }
                try expectEqual(windows.performed, WindowAction.allCases)

                for action in SystemAction.allCases {
                    try expect(dispatcher.dispatch(.systemAction(action)))
                }
                try expectEqual(system.performed, SystemAction.allCases)
            },
            TestCase("rejectsInvalidPayloadsBeforeRateLimiterOrAdapter") {
                let launcher = FakeAppLauncher()
                let shortcuts = FakeShortcutsRunner(allowed: ["-evil"])
                let limiter = FakeRateLimiter(allow: true)
                let dispatcher = ActionDispatcher(
                    mediaKeySender: FakeMediaKeySender(),
                    appLauncher: launcher,
                    shortcutsRunner: shortcuts,
                    windowManager: FakeWindowManager(),
                    systemActions: FakeSystemActions(),
                    rateLimiter: { limiter.check($0) }
                )

                let invalidActions: [ActionKind] = [
                    .launchApp(bundleId: ""),
                    .launchApp(bundleId: "Safari"),
                    .launchApp(bundleId: "com.apple..Safari"),
                    .launchApp(bundleId: "com.apple.Safari;id"),
                    .runShortcut(name: ""),
                    .runShortcut(name: "   "),
                    .runShortcut(name: "-evil"),
                    .runShortcut(name: "line\nbreak"),
                    .runShortcut(name: "nul\u{0000}byte"),
                ]

                for action in invalidActions {
                    try expectEqual(dispatcher.dispatch(action), false)
                }
                try expectEqual(limiter.checkedActions.count, 0)
                try expectEqual(launcher.launched.count, 0)
                try expectEqual(shortcuts.ran.count, 0)
            },
            TestCase("rateLimiterBlocksDispatch") {
                let media = FakeMediaKeySender()
                let limiter = FakeRateLimiter(allow: false)
                let dispatcher = ActionDispatcher(
                    mediaKeySender: media,
                    appLauncher: FakeAppLauncher(),
                    shortcutsRunner: FakeShortcutsRunner(),
                    windowManager: FakeWindowManager(),
                    systemActions: FakeSystemActions(),
                    rateLimiter: { limiter.check($0) }
                )

                try expectEqual(dispatcher.dispatch(.mediaKey(.playPause)), false)
                try expectEqual(limiter.checkedActions, [.mediaKey(.playPause)])
                try expectEqual(media.sent.count, 0)

                limiter.allow = true
                try expectEqual(dispatcher.dispatch(.mediaKey(.playPause)), true)
                try expectEqual(media.sent, [.playPause])
            },
        ])
    }

    // MARK: - DDCController

    private static func ddcSuite() -> TestSuite {
        TestSuite("DDCController", cases: [
            TestCase("packetEncodingAndChecksums") {
                let setPayload = DDCPacket.setVCPPayload(code: 0x10, value: 0x004B)
                try expectEqual(setPayload.count, 6)
                try expectEqual(Array(setPayload.prefix(5)), [0x84, 0x03, 0x10, 0x00, 0x4B])
                let expectedSetChecksum: UInt8 = 0x6E ^ 0x51 ^ 0x84 ^ 0x03 ^ 0x10 ^ 0x00 ^ 0x4B
                try expectEqual(setPayload[5], expectedSetChecksum)

                let getPayload = DDCPacket.getVCPPayload(code: 0x10)
                try expectEqual(getPayload.count, 4)
                try expectEqual(Array(getPayload.prefix(3)), [0x82, 0x01, 0x10])
                let expectedGetChecksum: UInt8 = 0x6E ^ 0x51 ^ 0x82 ^ 0x01 ^ 0x10
                try expectEqual(getPayload[3], expectedGetChecksum)
            },
            TestCase("replyParsingValidAndInvalid") {
                var valid: [UInt8] = [0x6E, 0x88, 0x02, 0x00, 0x10, 0x00, 0x00, 0x64, 0x00, 0x32, 0x00]
                var xor: UInt8 = 0x50
                for i in 0..<10 { xor ^= valid[i] }
                valid[10] = xor

                let reading = try expectNotNil(DDCPacket.parseVCPReply(valid, expectedCode: 0x10))
                try expectEqual(reading.current, 50)
                try expectEqual(reading.maximum, 100)
                try expectApproxEqual(reading.normalized, 0.5)

                // Bad checksum rejected
                var badChecksum = valid
                badChecksum[10] ^= 0xFF
                try expectNil(DDCPacket.parseVCPReply(badChecksum, expectedCode: 0x10))

                // Wrong VCP code rejected
                try expectNil(DDCPacket.parseVCPReply(valid, expectedCode: 0x12))

                // Short packet rejected
                try expectNil(DDCPacket.parseVCPReply(Array(valid.prefix(8)), expectedCode: 0x10))
            },
            TestCase("adjustsMultipleExternalDisplaysAndClamps") {
                let transport = FakeDDCTransport(
                    available: true,
                    displays: [
                        "disp-1": DDCPacket.VCPReading(current: 80, maximum: 100),
                        "disp-2": DDCPacket.VCPReading(current: 10, maximum: 100),
                    ]
                )
                let controller = DDCController(transport: transport)
                try expect(controller.isSupported)
                try expectEqual(controller.connectedDisplayCount(), 2)

                let firstAfterUp = try expectNotNil(controller.adjustExternalBrightness(delta: 0.3))
                try expectApproxEqual(firstAfterUp, 1.0)
                try expectEqual(transport.writtenValues["disp-1"], 100)
                try expectEqual(transport.writtenValues["disp-2"], 40)

                let firstAfterDown = try expectNotNil(controller.adjustExternalBrightness(delta: -1.5))
                try expectApproxEqual(firstAfterDown, 0.0)
                try expectEqual(transport.writtenValues["disp-1"], 0)
                try expectEqual(transport.writtenValues["disp-2"], 0)

                try expectNil(controller.adjustExternalBrightness(delta: .nan))
            },
            TestCase("unavailableTransportFailsGracefully") {
                let transport = FakeDDCTransport(available: false, displays: [:])
                let controller = DDCController(transport: transport)
                try expectEqual(controller.isSupported, false)
                try expectEqual(controller.connectedDisplayCount(), 0)
                try expectNil(controller.adjustExternalBrightness(delta: 0.1))
            },
        ])
    }

    // MARK: - BrightnessController

    private static func brightnessSuite() -> TestSuite {
        TestSuite("BrightnessController", cases: [
            TestCase("builtInClampingAndExternalToggle") {
                let builtIn = FakeBuiltInBrightness(available: true, level: 0.5)
                let ddc = FakeDDCController(supported: true, level: 0.5)
                let controller = BrightnessController(
                    builtInBackend: builtIn,
                    ddc: ddc,
                    externalDDCEnabled: true,
                    fallbackAvailable: false
                )

                try expect(controller.isSupported)
                try expect(controller.externalDDCSupported)
                try expectEqual(controller.setBrightness(1.5), true)
                try expectApproxEqual(try expectNotNil(controller.currentBrightness()), 1.0)
                try expectEqual(controller.setBrightness(-0.5), true)
                try expectApproxEqual(try expectNotNil(controller.currentBrightness()), 0.0)
                try expectEqual(controller.setBrightness(.nan), false)

                let adjusted = try expectNotNil(controller.adjustBrightness(delta: 0.25))
                try expectApproxEqual(adjusted, 0.25)
                try expectEqual(ddc.deltas.count, 1)

                controller.externalDDCEnabled = false
                _ = controller.adjustBrightness(delta: 0.1)
                try expectEqual(ddc.deltas.count, 1)
            },
            TestCase("fallsBackToBrightnessKeysWhenBackendsUnavailable") {
                let builtIn = FakeBuiltInBrightness(available: false, level: 0.5)
                let ddc = FakeDDCController(supported: false, level: 0.5)
                let keyEvents = LockedList<Bool>()
                let controller = BrightnessController(
                    builtInBackend: builtIn,
                    ddc: ddc,
                    externalDDCEnabled: true,
                    fallbackAvailable: true,
                    fallbackKeyPoster: { isUp in
                        keyEvents.append(isUp)
                        return true
                    }
                )

                try expect(controller.isSupported)
                try expectNil(controller.currentBrightness())
                let up = try expectNotNil(controller.adjustBrightness(delta: 0.1))
                try expectApproxEqual(up, 0.6)
                let down = try expectNotNil(controller.adjustBrightness(delta: -0.2))
                try expectApproxEqual(down, 0.4)
                try expectEqual(keyEvents.snapshot(), [true, false])
            },
            TestCase("reportsUnsupportedWhenNoPathAvailable") {
                let controller = BrightnessController(
                    builtInBackend: FakeBuiltInBrightness(available: false, level: 0.5),
                    ddc: FakeDDCController(supported: false, level: 0.5),
                    externalDDCEnabled: false,
                    fallbackAvailable: false
                )
                try expectEqual(controller.isSupported, false)
                try expectNil(controller.adjustBrightness(delta: 0.1))
            },
        ])
    }

    // MARK: - VolumeController

    private static func volumeSuite() -> TestSuite {
        TestSuite("VolumeController", cases: [
            TestCase("scalarClampingAndAutoUnmute") {
                let backend = FakeCoreAudioBackend(hasScalar: true, volume: 0.4, muted: true)
                let media = FakeMediaKeySender()
                let controller = VolumeController(backend: backend, mediaKeySender: media)

                try expect(controller.isSupported)
                try expectEqual(controller.setVolume(1.8), true)
                try expectApproxEqual(try expectNotNil(controller.currentVolume()), 1.0)
                try expectEqual(backend.muted, false)

                try expectEqual(controller.setVolume(-0.2), true)
                try expectApproxEqual(try expectNotNil(controller.currentVolume()), 0.0)
                try expectEqual(controller.setVolume(.infinity), false)

                let adjusted = try expectNotNil(controller.adjustVolume(delta: 0.35))
                try expectApproxEqual(adjusted, 0.35)
                try expectEqual(media.sent.count, 0)

                try expect(controller.toggleMute())
                try expectEqual(backend.muted, true)
                try expect(controller.toggleMute())
                try expectEqual(backend.muted, false)
            },
            TestCase("fallsBackToVolumeMediaKeysWhenNoScalarControl") {
                let backend = FakeCoreAudioBackend(hasScalar: false, volume: 0.5, muted: nil)
                let media = FakeMediaKeySender()
                let controller = VolumeController(backend: backend, mediaKeySender: media)

                try expect(controller.isSupported)
                try expectNil(controller.currentVolume())
                try expectEqual(controller.setVolume(0.5), false)

                let up = try expectNotNil(controller.adjustVolume(delta: 0.1))
                try expectApproxEqual(up, 0.6)
                let down = try expectNotNil(controller.adjustVolume(delta: -0.15))
                try expectApproxEqual(down, 0.45)
                try expect(controller.toggleMute())

                try expectEqual(media.sent, [.volumeUp, .volumeDown, .mute])
            },
        ])
    }

    // MARK: - KeyboardBacklightController

    private static func keyboardBacklightSuite() -> TestSuite {
        TestSuite("KeyboardBacklightController", cases: [
            TestCase("adjustsAndClampsWhenSupported") {
                let backend = FakeKeyboardBacklightBackend(available: true, level: 0.25)
                let controller = KeyboardBacklightController(backend: backend)

                try expect(controller.isSupported)
                try expectApproxEqual(try expectNotNil(controller.currentLevel()), 0.25)
                try expectApproxEqual(try expectNotNil(controller.adjustLevel(delta: 0.9)), 1.0)
                try expectApproxEqual(try expectNotNil(controller.adjustLevel(delta: -2.0)), 0.0)
                try expectNil(controller.adjustLevel(delta: .nan))
            },
            TestCase("unsupportedReturnsCleanFalseAndNil") {
                let backend = FakeKeyboardBacklightBackend(available: false, level: 0.5)
                let controller = KeyboardBacklightController(backend: backend)

                try expectEqual(controller.isSupported, false)
                try expectNil(controller.currentLevel())
                try expectNil(controller.adjustLevel(delta: 0.1))
            },
        ])
    }

    // MARK: - MediaKeySender

    private static func mediaKeySenderSuite() -> TestSuite {
        TestSuite("MediaKeySender", cases: [
            TestCase("mapsAllActionsToExpectedNXKeys") {
                let posted = LockedList<Int32>()
                let sender = MediaKeySender(supported: true) { code in
                    posted.append(code)
                    return true
                }

                for action in MediaKeyAction.allCases {
                    try expect(sender.send(action))
                }
                let expected: [Int32] = [
                    MediaKeySender.nxKeyPlay,
                    MediaKeySender.nxKeyNext,
                    MediaKeySender.nxKeyPrevious,
                    MediaKeySender.nxKeyMute,
                    MediaKeySender.nxKeySoundUp,
                    MediaKeySender.nxKeySoundDown,
                    MediaKeySender.nxKeyRewind,
                    MediaKeySender.nxKeyFastForward,
                ]
                try expectEqual(posted.snapshot(), expected)

                try expect(sender.sendNXKey(MediaKeySender.nxKeyBrightnessUp))
                try expectEqual(posted.snapshot().last, MediaKeySender.nxKeyBrightnessUp)
            },
            TestCase("unsupportedSenderDoesNotPost") {
                let posted = LockedList<Int32>()
                let sender = MediaKeySender(supported: false) { code in
                    posted.append(code)
                    return true
                }
                try expectEqual(sender.isSupported, false)
                try expectEqual(sender.send(.playPause), false)
                try expectEqual(posted.snapshot().count, 0)
            },
        ])
    }

    // MARK: - AppLauncher

    private static func appLauncherSuite() -> TestSuite {
        TestSuite("AppLauncher", cases: [
            TestCase("rejectsInvalidBundleIds") {
                let backend = FakeWorkspaceAppBackend(running: ["com.apple.Safari"], installed: [:])
                let launcher = AppLauncher(backend: backend)

                let invalid = ["", "Safari", "com..Safari", "com.apple.Safari/evil", "com.apple.Safari ", "com.app_name"]
                for id in invalid {
                    try expectEqual(launcher.launchOrFocus(bundleId: id), false)
                }
                try expectEqual(backend.focusedIds.count, 0)
                try expectEqual(backend.openedURLs.count, 0)
            },
            TestCase("focusesRunningAppOrLaunchesInstalled") {
                let safariURL = URL(fileURLWithPath: "/Applications/Safari.app")
                let notesURL = URL(fileURLWithPath: "/System/Applications/Notes.app")
                let backend = FakeWorkspaceAppBackend(
                    running: ["com.apple.Safari"],
                    installed: ["com.apple.Safari": safariURL, "com.apple.Notes": notesURL]
                )
                let launcher = AppLauncher(backend: backend)

                try expect(launcher.launchOrFocus(bundleId: "com.apple.Safari"))
                try expectEqual(backend.focusedIds, ["com.apple.Safari"])
                try expectEqual(backend.openedURLs.count, 0)

                try expect(launcher.launchOrFocus(bundleId: "com.apple.Notes"))
                try expectEqual(backend.openedURLs, [notesURL])

                try expectEqual(launcher.launchOrFocus(bundleId: "com.example.NotInstalled"), false)
            },
        ])
    }

    // MARK: - ShortcutsRunner

    private static func shortcutsRunnerSuite() -> TestSuite {
        TestSuite("ShortcutsRunner", cases: [
            TestCase("listsAndFiltersInvalidNames") {
                let invocations = LockedList<[String]>()
                let runner = ShortcutsRunner(
                    supportedCheck: { true },
                    executor: { args, _ in
                        invocations.append(args)
                        return ShortcutsExecutionResult(
                            exitCode: 0,
                            stdout: "Focus On\n-badFlag\n\nFocus On\nMorning Routine\r\n"
                        )
                    }
                )

                try expectEqual(runner.listShortcuts(), ["Focus On", "Morning Routine"])
                try expectEqual(invocations.snapshot(), [["list"]])
            },
            TestCase("enforcesValidationAndAllowlistBeforeRun") {
                let invocations = LockedList<[String]>()
                let runner = ShortcutsRunner(
                    supportedCheck: { true },
                    executor: { args, _ in
                        invocations.append(args)
                        if args == ["list"] {
                            return ShortcutsExecutionResult(exitCode: 0, stdout: "Focus On\nWork Mode\n")
                        }
                        return ShortcutsExecutionResult(exitCode: 0, stdout: "")
                    }
                )

                // Invalid syntax rejected before calling executor at all
                try expectEqual(runner.runShortcut(named: "-inject"), false)
                try expectEqual(runner.runShortcut(named: ""), false)
                try expectEqual(runner.runShortcut(named: "bad\nline"), false)
                try expectEqual(invocations.snapshot().count, 0)

                // Valid syntax but NOT in listShortcuts() allowlist -> only ["list"] called, never ["run", ...]
                try expectEqual(runner.runShortcut(named: "Unknown Shortcut"), false)
                try expectEqual(invocations.snapshot(), [["list"]])

                // Valid AND allowlisted -> ["list"] then ["run", "Focus On"]
                try expectEqual(runner.runShortcut(named: "Focus On"), true)
                try expectEqual(invocations.snapshot(), [["list"], ["list"], ["run", "Focus On"]])
            },
            TestCase("handlesTimeoutAndFailureCleanly") {
                let runner = ShortcutsRunner(
                    supportedCheck: { true },
                    executor: { args, _ in
                        if args == ["list"] {
                            return ShortcutsExecutionResult(exitCode: 0, stdout: "Slow Shortcut\n")
                        }
                        return ShortcutsExecutionResult(exitCode: -1, stdout: "", timedOut: true)
                    }
                )
                try expectEqual(runner.runShortcut(named: "Slow Shortcut"), false)
            },
        ])
    }

    // MARK: - WindowManager

    private static func windowManagerSuite() -> TestSuite {
        TestSuite("WindowManager", cases: [
            TestCase("cocoaToAXCoordinateConversion") {
                // Primary 1440x900 with 25pt menu bar at top and 50pt dock at bottom:
                // In Cocoa: visibleFrame = (0, 50, 1440, 825)
                // In AX (top-left origin): y = 900 - (50 + 825) = 25
                let cocoaVisible = CGRect(x: 0, y: 50, width: 1440, height: 825)
                let axVisible = WindowFrameCalculator.cocoaToAX(cocoaVisible, primaryScreenHeight: 900)
                try expectEqual(axVisible, CGRect(x: 0, y: 25, width: 1440, height: 825))

                // Secondary display directly to the right, 1920x1080 aligned at bottom (Cocoa y=0):
                // In AX: y = 900 - 1080 = -180
                let secondaryCocoa = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
                let secondaryAX = WindowFrameCalculator.cocoaToAX(secondaryCocoa, primaryScreenHeight: 900)
                try expectEqual(secondaryAX, CGRect(x: 1440, y: -180, width: 1920, height: 1080))

                // Round-trip AX -> Cocoa for both primary and secondary displays.
                try expectEqual(WindowFrameCalculator.axToCocoa(axVisible, primaryScreenHeight: 900), cocoaVisible)
                try expectEqual(WindowFrameCalculator.axToCocoa(secondaryAX, primaryScreenHeight: 900), secondaryCocoa)
            },
            TestCase("frameCalculationsSingleAndMultiDisplay") {
                let screen1 = WindowScreenGeometry(
                    fullFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                    visibleFrame: CGRect(x: 0, y: 25, width: 1440, height: 825)
                )
                let screen2 = WindowScreenGeometry(
                    fullFrame: CGRect(x: 1440, y: 0, width: 1920, height: 1080),
                    visibleFrame: CGRect(x: 1440, y: 25, width: 1920, height: 1055)
                )
                let current = CGRect(x: 100, y: 100, width: 800, height: 600)

                try expectEqual(
                    WindowFrameCalculator.targetFrame(for: .snapLeft, currentFrame: current, screens: [screen1]),
                    CGRect(x: 0, y: 25, width: 720, height: 825)
                )
                try expectEqual(
                    WindowFrameCalculator.targetFrame(for: .snapRight, currentFrame: current, screens: [screen1]),
                    CGRect(x: 720, y: 25, width: 720, height: 825)
                )
                try expectEqual(
                    WindowFrameCalculator.targetFrame(for: .maximize, currentFrame: current, screens: [screen1]),
                    screen1.visibleFrame
                )
                try expectEqual(
                    WindowFrameCalculator.targetFrame(for: .center, currentFrame: current, screens: [screen1]),
                    CGRect(x: 320, y: 137, width: 800, height: 600)
                )
                // Single screen moveToNextScreen returns nil
                try expectNil(
                    WindowFrameCalculator.targetFrame(for: .moveToNextScreen, currentFrame: current, screens: [screen1])
                )

                // Multi screen moveToNextScreen moves onto screen2 inside its visible frame
                let moved = try expectNotNil(
                    WindowFrameCalculator.targetFrame(for: .moveToNextScreen, currentFrame: current, screens: [screen1, screen2])
                )
                try expect(screen2.visibleFrame.contains(moved))
                try expectEqual(moved.size, current.size)
            },
            TestCase("windowManagerRespectsAccessibilityAndWritesFrame") {
                let screen = WindowScreenGeometry(
                    fullFrame: CGRect(x: 0, y: 0, width: 1000, height: 800),
                    visibleFrame: CGRect(x: 0, y: 20, width: 1000, height: 780)
                )
                let untrusted = FakeWindowBackend(trusted: false, screens: [screen], frame: CGRect(x: 50, y: 50, width: 400, height: 400))
                let deniedManager = WindowManager(backend: untrusted)
                try expectEqual(deniedManager.isSupported, false)
                try expectEqual(deniedManager.perform(.maximize), false)
                try expectEqual(untrusted.appliedFrames.count, 0)

                let trusted = FakeWindowBackend(trusted: true, screens: [screen], frame: CGRect(x: 50, y: 50, width: 400, height: 400))
                let manager = WindowManager(backend: trusted)
                try expect(manager.isSupported)
                try expect(manager.perform(.snapLeft))
                try expectEqual(trusted.appliedFrames, [CGRect(x: 0, y: 20, width: 500, height: 780)])
            },
        ])
    }

    // MARK: - SystemActions

    private static func systemActionsSuite() -> TestSuite {
        TestSuite("SystemActions", cases: [
            TestCase("primaryPathsForAllSystemActions") {
                let backend = FakeSystemActionsBackend(
                    lockWorks: true,
                    dockWorks: true,
                    openAppWorks: true,
                    keyComboWorks: true
                )
                let actions = SystemActions(backend: backend)

                for action in SystemAction.allCases {
                    try expect(actions.perform(action), "Expected \(action) to succeed")
                }

                try expectEqual(backend.lockCount, 1)
                try expectEqual(backend.openedURLs, [SystemActions.missionControlAppURL])
                try expectEqual(backend.dockNotifications, [
                    SystemActions.dockAppExposeNotification,
                    SystemActions.dockShowDesktopNotification,
                ])
                // screenshotArea (4), screenshotFull (3), screenshotWindow (4 + delayed space), spotlight (space)
                try expectEqual(backend.keyCombos.map(\.keyCode), [
                    SystemActions.keyCode4,
                    SystemActions.keyCode3,
                    SystemActions.keyCode4,
                    SystemActions.keyCodeSpace,
                ])
                try expectEqual(backend.delayedKeys.map(\.keyCode), [SystemActions.keyCodeSpace])
            },
            TestCase("fallbackPathsWhenPrivateSymbolsUnavailable") {
                let backend = FakeSystemActionsBackend(
                    lockWorks: false,
                    dockWorks: false,
                    openAppWorks: false,
                    keyComboWorks: true
                )
                let actions = SystemActions(backend: backend)

                try expect(actions.perform(.lockScreen))
                try expect(actions.perform(.appExpose))
                try expect(actions.perform(.showDesktop))
                try expectEqual(actions.perform(.missionControl), false)

                try expectEqual(backend.keyCombos.map(\.keyCode), [
                    SystemActions.keyCodeQ,
                    SystemActions.keyCodeDownArrow,
                    SystemActions.keyCodeF3,
                ])
            },
        ])
    }

    // MARK: - Permissions & Safe Live Probes

    private static func permissionsAndHardwareSuite() -> TestSuite {
        TestSuite("PermissionsAndProbes", cases: [
            TestCase("permissionsServiceDelegatesChecksAndPrompts") {
                let promptedAX = LockedFlag(false)
                let promptedPost = LockedFlag(false)
                let service = PermissionsService(
                    checkAccessibility: { true },
                    promptAccessibility: { promptedAX.set(true) },
                    checkPostEvent: { false },
                    promptPostEvent: {
                        promptedPost.set(true)
                        return true
                    }
                )

                try expect(service.accessibilityTrusted)
                try expectEqual(service.postEventAccessGranted, false)
                service.requestAccessibilityPermission()
                try expect(promptedAX.get())
                try expect(service.requestPostEventAccess())
                try expect(promptedPost.get())
            },
            TestCase("liveAdaptersInstantiateWithoutCrashing") {
                let ddc = DDCController()
                _ = ddc.isSupported
                _ = ddc.connectedDisplayCount()

                let brightness = BrightnessController(ddc: ddc)
                _ = brightness.isSupported
                _ = brightness.externalDDCSupported
                _ = brightness.currentBrightness()

                let volume = VolumeController()
                _ = volume.isSupported
                _ = volume.currentVolume()

                let kb = KeyboardBacklightController()
                _ = kb.isSupported
                _ = kb.currentLevel()

                let perms = PermissionsService()
                _ = perms.accessibilityTrusted
                _ = perms.postEventAccessGranted

                let shortcuts = ShortcutsRunner()
                _ = shortcuts.isSupported

                let windows = WindowManager()
                _ = windows.isSupported

                let sys = SystemActions()
                try expect(sys.isSupported)

                let dispatcher = ActionDispatcher()
                try expectEqual(dispatcher.dispatch(.none), false)
            },
            TestCase("hudPresenterHeadlessSafety") {
                if Thread.isMainThread {
                    MainActor.assumeIsolated {
                        let hud = HUDPresenter(autoHideDelay: 0.2)
                        hud.showSlider(title: "Brightness", symbolName: "sun.max.fill", value: 0.5)
                        hud.showToast(title: "Circle", subtitle: "Play / Pause")
                        hud.hide()
                    }
                }
            },
            TestCase("optionalHardwareRoundTrip") {
                guard ProcessInfo.processInfo.environment["MAGICTRACK_HW_TESTS"] == "1" else {
                    return
                }

                let brightness = BrightnessController()
                if let original = brightness.currentBrightness() {
                    defer { _ = brightness.setBrightness(original) }
                    let target = original > 0.5 ? original - 0.05 : original + 0.05
                    try expect(brightness.setBrightness(target))
                }

                let volume = VolumeController()
                if let original = volume.currentVolume() {
                    defer { _ = volume.setVolume(original) }
                    let target = original > 0.5 ? original - 0.05 : original + 0.05
                    try expect(volume.setVolume(target))
                }
            },
        ])
    }
}

// MARK: - Test Fakes

private final class LockedList<Element: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Element] = []

    func append(_ item: Element) {
        lock.lock()
        items.append(item)
        lock.unlock()
    }

    func snapshot() -> [Element] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Bool

    init(_ initial: Bool) {
        self.value = initial
    }

    func set(_ newValue: Bool) {
        lock.lock()
        value = newValue
        lock.unlock()
    }

    func get() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

private final class FakeRateLimiter: @unchecked Sendable {
    private let lock = NSLock()
    private var _allow: Bool
    private var _checked: [ActionKind] = []

    init(allow: Bool) {
        self._allow = allow
    }

    var allow: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _allow }
        set { lock.lock(); _allow = newValue; lock.unlock() }
    }

    var checkedActions: [ActionKind] {
        lock.lock()
        defer { lock.unlock() }
        return _checked
    }

    func check(_ action: ActionKind) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        _checked.append(action)
        return _allow
    }
}

private final class FakeMediaKeySender: MediaKeySending, @unchecked Sendable {
    private let lock = NSLock()
    private var _sent: [MediaKeyAction] = []
    let isSupported: Bool

    init(isSupported: Bool = true) {
        self.isSupported = isSupported
    }

    var sent: [MediaKeyAction] {
        lock.lock()
        defer { lock.unlock() }
        return _sent
    }

    func send(_ key: MediaKeyAction) -> Bool {
        guard isSupported else { return false }
        lock.lock()
        _sent.append(key)
        lock.unlock()
        return true
    }
}

private final class FakeAppLauncher: AppLaunching, @unchecked Sendable {
    private let lock = NSLock()
    private var _launched: [String] = []
    var isSupported: Bool { true }

    var launched: [String] {
        lock.lock()
        defer { lock.unlock() }
        return _launched
    }

    func launchOrFocus(bundleId: String) -> Bool {
        lock.lock()
        _launched.append(bundleId)
        lock.unlock()
        return true
    }
}

private final class FakeShortcutsRunner: ShortcutsRunning, @unchecked Sendable {
    private let lock = NSLock()
    private let allowed: [String]
    private var _ran: [String] = []
    var isSupported: Bool { true }

    init(allowed: [String] = []) {
        self.allowed = allowed
    }

    var ran: [String] {
        lock.lock()
        defer { lock.unlock() }
        return _ran
    }

    func listShortcuts() -> [String] {
        allowed
    }

    func runShortcut(named name: String) -> Bool {
        guard allowed.contains(name) else { return false }
        lock.lock()
        _ran.append(name)
        lock.unlock()
        return true
    }
}

private final class FakeWindowManager: WindowManaging, @unchecked Sendable {
    private let lock = NSLock()
    private var _performed: [WindowAction] = []
    var isSupported: Bool { true }

    var performed: [WindowAction] {
        lock.lock()
        defer { lock.unlock() }
        return _performed
    }

    func perform(_ action: WindowAction) -> Bool {
        lock.lock()
        _performed.append(action)
        lock.unlock()
        return true
    }
}

private final class FakeSystemActions: SystemActionPerforming, @unchecked Sendable {
    private let lock = NSLock()
    private var _performed: [SystemAction] = []
    var isSupported: Bool { true }

    var performed: [SystemAction] {
        lock.lock()
        defer { lock.unlock() }
        return _performed
    }

    func perform(_ action: SystemAction) -> Bool {
        lock.lock()
        _performed.append(action)
        lock.unlock()
        return true
    }
}

private final class FakeDDCTransport: DDCTransporting, @unchecked Sendable {
    private let lock = NSLock()
    let isAvailable: Bool
    private let order: [String]
    private var readings: [String: DDCPacket.VCPReading]
    private var _written: [String: UInt16] = [:]

    init(available: Bool, displays: [String: DDCPacket.VCPReading]) {
        self.isAvailable = available
        self.order = displays.keys.sorted()
        self.readings = displays
    }

    var writtenValues: [String: UInt16] {
        lock.lock()
        defer { lock.unlock() }
        return _written
    }

    func displayIdentifiers() -> [String] {
        order
    }

    func readBrightness(displayId: String) -> DDCPacket.VCPReading? {
        lock.lock()
        defer { lock.unlock() }
        return readings[displayId]
    }

    func writeBrightness(displayId: String, rawValue: UInt16) -> Bool {
        lock.lock()
        _written[displayId] = rawValue
        lock.unlock()
        return true
    }
}

private final class FakeBuiltInBrightness: BuiltInBrightnessBackend, @unchecked Sendable {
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
        guard isAvailable else { return false }
        lock.lock()
        level = value
        lock.unlock()
        return true
    }
}

private final class FakeDDCController: DDCControlling, @unchecked Sendable {
    private let lock = NSLock()
    let isSupported: Bool
    private var level: Double
    private var _deltas: [Double] = []

    init(supported: Bool, level: Double) {
        self.isSupported = supported
        self.level = level
    }

    var deltas: [Double] {
        lock.lock()
        defer { lock.unlock() }
        return _deltas
    }

    func connectedDisplayCount() -> Int {
        isSupported ? 1 : 0
    }

    func adjustExternalBrightness(delta: Double) -> Double? {
        guard isSupported else { return nil }
        lock.lock()
        defer { lock.unlock() }
        _deltas.append(delta)
        level = min(max(level + delta, 0.0), 1.0)
        return level
    }
}

private final class FakeCoreAudioBackend: CoreAudioVolumeBackend, @unchecked Sendable {
    private let lock = NSLock()
    let hasScalarVolumeControl: Bool
    private var volume: Double
    private var _muted: Bool?

    init(hasScalar: Bool, volume: Double, muted: Bool?) {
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
        guard hasScalarVolumeControl else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return volume
    }

    func setVolume(_ value: Double) -> Bool {
        guard hasScalarVolumeControl else { return false }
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

private final class FakeKeyboardBacklightBackend: KeyboardBacklightBackend, @unchecked Sendable {
    private let lock = NSLock()
    let isAvailable: Bool
    private var level: Double

    init(available: Bool, level: Double) {
        self.isAvailable = available
        self.level = level
    }

    func getLevel() -> Double? {
        guard isAvailable else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return level
    }

    func setLevel(_ value: Double) -> Bool {
        guard isAvailable else { return false }
        lock.lock()
        level = value
        lock.unlock()
        return true
    }
}

private final class FakeWorkspaceAppBackend: WorkspaceAppBackend, @unchecked Sendable {
    private let lock = NSLock()
    private let running: Set<String>
    private let installed: [String: URL]
    private var _focusedIds: [String] = []
    private var _openedURLs: [URL] = []

    init(running: Set<String>, installed: [String: URL]) {
        self.running = running
        self.installed = installed
    }

    var focusedIds: [String] {
        lock.lock(); defer { lock.unlock() }; return _focusedIds
    }

    var openedURLs: [URL] {
        lock.lock(); defer { lock.unlock() }; return _openedURLs
    }

    func focusRunningApp(bundleId: String) -> Bool {
        guard running.contains(bundleId) else { return false }
        lock.lock()
        _focusedIds.append(bundleId)
        lock.unlock()
        return true
    }

    func applicationURL(bundleId: String) -> URL? {
        installed[bundleId]
    }

    func openApplication(at url: URL) -> Bool {
        lock.lock()
        _openedURLs.append(url)
        lock.unlock()
        return true
    }
}

private final class FakeWindowBackend: FocusedWindowBackend, @unchecked Sendable {
    private let lock = NSLock()
    let isAccessibilityTrusted: Bool
    private let screens: [WindowScreenGeometry]
    private let frame: CGRect?
    private var _applied: [CGRect] = []

    init(trusted: Bool, screens: [WindowScreenGeometry], frame: CGRect?) {
        self.isAccessibilityTrusted = trusted
        self.screens = screens
        self.frame = frame
    }

    var appliedFrames: [CGRect] {
        lock.lock(); defer { lock.unlock() }; return _applied
    }

    func currentScreens() -> [WindowScreenGeometry] { screens }
    func focusedWindowFrame() -> CGRect? { frame }

    func setFocusedWindowFrame(_ frame: CGRect) -> Bool {
        lock.lock()
        _applied.append(frame)
        lock.unlock()
        return true
    }
}

private final class FakeSystemActionsBackend: SystemActionsBackend, @unchecked Sendable {
    struct KeyEvent: Equatable, Sendable {
        let keyCode: CGKeyCode
        let flagsRaw: UInt64
    }

    private let lock = NSLock()
    let lockWorks: Bool
    let dockWorks: Bool
    let openAppWorks: Bool
    let keyComboWorks: Bool

    private var _lockCount = 0
    private var _dockNotifications: [String] = []
    private var _openedURLs: [URL] = []
    private var _keyCombos: [KeyEvent] = []
    private var _delayedKeys: [KeyEvent] = []

    init(lockWorks: Bool, dockWorks: Bool, openAppWorks: Bool, keyComboWorks: Bool) {
        self.lockWorks = lockWorks
        self.dockWorks = dockWorks
        self.openAppWorks = openAppWorks
        self.keyComboWorks = keyComboWorks
    }

    var lockCount: Int { lock.lock(); defer { lock.unlock() }; return _lockCount }
    var dockNotifications: [String] { lock.lock(); defer { lock.unlock() }; return _dockNotifications }
    var openedURLs: [URL] { lock.lock(); defer { lock.unlock() }; return _openedURLs }
    var keyCombos: [KeyEvent] { lock.lock(); defer { lock.unlock() }; return _keyCombos }
    var delayedKeys: [KeyEvent] { lock.lock(); defer { lock.unlock() }; return _delayedKeys }

    func lockScreenImmediate() -> Bool {
        guard lockWorks else { return false }
        lock.lock(); _lockCount += 1; lock.unlock()
        return true
    }

    func sendDockNotification(_ notification: String) -> Bool {
        guard dockWorks else { return false }
        lock.lock(); _dockNotifications.append(notification); lock.unlock()
        return true
    }

    func openApplication(at url: URL) -> Bool {
        guard openAppWorks else { return false }
        lock.lock(); _openedURLs.append(url); lock.unlock()
        return true
    }

    func postKeyCombo(keyCode: CGKeyCode, flags: CGEventFlags) -> Bool {
        guard keyComboWorks else { return false }
        lock.lock()
        _keyCombos.append(KeyEvent(keyCode: keyCode, flagsRaw: flags.rawValue))
        lock.unlock()
        return true
    }

    func postDelayedKey(keyCode: CGKeyCode, flags: CGEventFlags, delaySeconds: TimeInterval) {
        lock.lock()
        _delayedKeys.append(KeyEvent(keyCode: keyCode, flagsRaw: flags.rawValue))
        lock.unlock()
    }
}
