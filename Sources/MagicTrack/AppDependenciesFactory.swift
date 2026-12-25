import Foundation
import MagicTrackCore
import MagicTrackPlatform
import os

/// Constructs the live production dependency container for `AppModel`.
@MainActor
enum AppDependenciesFactory {
    private static let logger = Logger(subsystem: "io.magictrack.MagicTrack", category: "AppWiring")

    static func makeLiveDependencies() -> (dependencies: AppDependencies, hud: any HUDPresenting) {
        let configStore = LiveConfigStoreAdapter(store: ConfigStore())
        let engine = LiveTouchEngineAdapter(engine: GestureEngine())
        let recognizer = LiveGestureRecognizerAdapter(recognizer: PointCloudRecognizer())

        let multitouch = MultitouchBridge()
        let modifierMonitor = ModifierMonitor()
        let pointerSuppressor = PointerSuppressor()

        let ddc = DDCController()
        let mediaKeys = MediaKeySender()
        let brightness = BrightnessController(ddc: ddc, mediaKeySender: mediaKeys, externalDDCEnabled: true)
        let volume = VolumeController(mediaKeySender: mediaKeys)
        let keyboardBacklight = KeyboardBacklightController()

        let appLauncher = AppLauncher()
        let shortcuts = ShortcutsRunner()
        let windowManager = WindowManager()
        let systemActions = SystemActions()
        let permissions = PermissionsService()
        let hud = HUDPresenter()
        let touchRecorder = TouchFrameRecorder()

        let rateLimiter = RateLimiter()
        let actionDispatcher = ActionDispatcher(
            mediaKeySender: mediaKeys,
            appLauncher: appLauncher,
            shortcutsRunner: shortcuts,
            windowManager: windowManager,
            systemActions: systemActions,
            rateLimiter: { action in
                rateLimiter.allow(key: Self.rateLimitKey(for: action))
            }
        )

        Self.logger.info("Initialized live MagicTrack dependencies")

        let dependencies = AppDependencies(
            configStore: configStore,
            engine: engine,
            recognizer: recognizer,
            multitouch: multitouch,
            modifierMonitor: modifierMonitor,
            pointerSuppressor: pointerSuppressor,
            brightness: brightness,
            ddc: ddc,
            volume: volume,
            keyboardBacklight: keyboardBacklight,
            mediaKeys: mediaKeys,
            appLauncher: appLauncher,
            shortcuts: shortcuts,
            windowManager: windowManager,
            systemActions: systemActions,
            permissions: permissions,
            actionDispatcher: actionDispatcher,
            touchRecorder: touchRecorder,
            setExternalDDCEnabled: { enabled in
                brightness.externalDDCEnabled = enabled
            },
            updateRateLimits: { cooldownMs, maxPerSec in
                rateLimiter.updateLimits(cooldownMs: cooldownMs, maxActionsPerSecond: maxPerSec)
            }
        )
        return (dependencies, hud)
    }

    private nonisolated static func rateLimitKey(for action: ActionKind) -> String {
        switch action {
        case .none:
            return "none"
        case .mediaKey(let key):
            return "mediaKey:\(key.rawValue)"
        case .launchApp(let bundleId):
            return "launchApp:\(bundleId)"
        case .runShortcut(let name):
            return "runShortcut:\(name)"
        case .windowAction(let windowAction):
            return "windowAction:\(windowAction.rawValue)"
        case .systemAction(let systemAction):
            return "systemAction:\(systemAction.rawValue)"
        }
    }
}

// MARK: - Live Core Adapters

private final class LiveConfigStoreAdapter: ConfigPersisting, @unchecked Sendable {
    private static let logger = Logger(subsystem: "io.magictrack.MagicTrack", category: "ConfigStoreAdapter")
    private let store: ConfigStore

    init(store: ConfigStore) {
        self.store = store
    }

    func loadConfig() -> ConfigLoadOutcome {
        let result = store.loadOrDefault()
        if let warning = result.warning {
            Self.logger.warning("ConfigStore load warning: \(warning, privacy: .private)")
        }
        return ConfigLoadOutcome(
            config: result.config,
            recoveredFromCorruption: result.recoveredFromCorruption,
            backupFileName: result.backupURL?.lastPathComponent,
            warning: result.warning
        )
    }

    func saveConfig(_ config: MagicTrackConfig) throws {
        try store.save(config)
    }
}

private final class LiveTouchEngineAdapter: TouchEngineRunning, @unchecked Sendable {
    private let engine: GestureEngine

    init(engine: GestureEngine) {
        self.engine = engine
    }

    var isInteractionActive: Bool {
        engine.isInteractionActive
    }

    func handleFrame(
        _ frame: TouchFrame,
        modifiers: ModifierCombination,
        config: MagicTrackConfig
    ) -> [EngineEvent] {
        engine.handle(frame: frame, modifiers: modifiers, config: config)
    }

    func reset() {
        engine.reset()
    }
}

private final class LiveGestureRecognizerAdapter: GestureRecognizing, Sendable {
    private struct TemplateCache: Sendable {
        var enabledConfig: GestureRecognitionConfig?
        var enabledTemplates: [GestureTemplate] = []
        var allConfig: GestureRecognitionConfig?
        var allTemplates: [GestureTemplate] = []
    }

    private let recognizer: PointCloudRecognizer
    private let cache = OSAllocatedUnfairLock(initialState: TemplateCache())

    init(recognizer: PointCloudRecognizer) {
        self.recognizer = recognizer
    }

    func presetStrokes(for presetId: String) -> [[Point2D]] {
        if let preset = PresetGestures.preset(id: presetId), !preset.previewStrokes.isEmpty {
            return preset.previewStrokes
        }
        return [PresetPreviewFallback.points(for: presetId)]
    }

    func recognize(
        stroke: [Point2D],
        config: GestureRecognitionConfig,
        includeDisabled: Bool
    ) -> GestureMatchResult? {
        let templates = cachedTemplates(for: config, includeDisabled: includeDisabled)
        guard !templates.isEmpty else { return nil }
        guard let best = recognizer.recognize(points: stroke, templates: templates, scoreThreshold: 0.0) else {
            return nil
        }
        let isCustom = config.customGestures.contains { $0.id.uuidString == best.id }
        let isEnabled: Bool
        if isCustom {
            isEnabled = config.customGestures.first(where: { $0.id.uuidString == best.id })?.enabled ?? false
        } else {
            isEnabled = config.presetBindings.first(where: { $0.presetId == best.id })?.enabled ?? false
        }
        return GestureMatchResult(
            id: best.id,
            name: best.name,
            score: best.score,
            passedThreshold: best.score >= config.scoreThreshold,
            isCustom: isCustom,
            isEnabled: isEnabled
        )
    }

    private func cachedTemplates(
        for config: GestureRecognitionConfig,
        includeDisabled: Bool
    ) -> [GestureTemplate] {
        if let hit = cache.withLock({ state -> [GestureTemplate]? in
            if includeDisabled {
                return state.allConfig == config ? state.allTemplates : nil
            } else {
                return state.enabledConfig == config ? state.enabledTemplates : nil
            }
        }) {
            return hit
        }

        let built = recognizer.templates(from: config, includeDisabled: includeDisabled)
        cache.withLock { state in
            if includeDisabled {
                state.allConfig = config
                state.allTemplates = built
            } else {
                state.enabledConfig = config
                state.enabledTemplates = built
            }
        }
        return built
    }
}
