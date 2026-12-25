import Combine
import Foundation
import MagicTrackCore
import MagicTrackPlatform
import os
import ServiceManagement

// MARK: - Sidebar Navigation

enum SidebarSection: String, CaseIterable, Identifiable, Hashable {
    case overview
    case activation
    case sliders
    case buttons
    case corners
    case gestures
    case permissions
    case general
    case diagnostics

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .activation: return "Activation"
        case .sliders: return "Sliders"
        case .buttons: return "Buttons"
        case .corners: return "Corners"
        case .gestures: return "Gestures"
        case .permissions: return "Permissions"
        case .general: return "General"
        case .diagnostics: return "Diagnostics"
        }
    }

    var symbolName: String {
        switch self {
        case .overview: return "rectangle.and.hand.point.up.left"
        case .activation: return "command"
        case .sliders: return "slider.vertical.3"
        case .buttons: return "rectangle.split.3x1"
        case .corners: return "viewfinder"
        case .gestures: return "scribble.variable"
        case .permissions: return "lock.shield"
        case .general: return "gearshape"
        case .diagnostics: return "waveform.path.ecg"
        }
    }
}

// MARK: - Supporting UI Models

struct CapabilitiesSnapshot: Equatable, Sendable {
    var multitouchSupported: Bool
    var brightnessSupported: Bool
    var externalDDCSupported: Bool
    var externalDisplayCount: Int
    var volumeSupported: Bool
    var keyboardBacklightSupported: Bool
    var mediaKeysSupported: Bool
    var pointerSuppressionSupported: Bool
    var shortcutsSupported: Bool
    var windowManagerSupported: Bool
    var systemActionsSupported: Bool
    var appLauncherSupported: Bool
}

struct PermissionsSnapshot: Equatable, Sendable {
    var accessibilityTrusted: Bool
    var postEventAccessGranted: Bool

    var allGranted: Bool { accessibilityTrusted && postEventAccessGranted }
}

struct DiagnosticEvent: Identifiable, Equatable, Sendable {
    let id: UUID
    let timestamp: Date
    let category: String
    let summary: String

    init(id: UUID = UUID(), timestamp: Date = Date(), category: String, summary: String) {
        self.id = id
        self.timestamp = timestamp
        self.category = category
        self.summary = summary
    }
}

struct GestureMatchResult: Equatable, Sendable {
    let id: String
    let name: String
    let score: Double
    let passedThreshold: Bool
    let isCustom: Bool
    let isEnabled: Bool
}

struct ConfigLoadOutcome: Sendable {
    let config: MagicTrackConfig
    let recoveredFromCorruption: Bool
    let backupFileName: String?
    let warning: String?
}

/// Abstracts config persistence so `AppModel` works cleanly against `ConfigStore`.
protocol ConfigPersisting: Sendable {
    func loadConfig() -> ConfigLoadOutcome
    func saveConfig(_ config: MagicTrackConfig) throws
}

/// Abstracts the frame engine so `AppModel` can drive either live `GestureEngine` or a placeholder.
protocol TouchEngineRunning: Sendable {
    var isInteractionActive: Bool { get }
    func handleFrame(_ frame: TouchFrame, modifiers: ModifierCombination, config: MagicTrackConfig) -> [EngineEvent]
    func reset()
}

/// Abstracts gesture recognition and preset stroke previews so UI works cleanly against Core recognizer.
protocol GestureRecognizing: Sendable {
    func presetStrokes(for presetId: String) -> [[Point2D]]
    func recognize(
        stroke: [Point2D],
        config: GestureRecognitionConfig,
        includeDisabled: Bool
    ) -> GestureMatchResult?
}

/// Dedicated high-frequency observable for live trackpad contacts and stroke previews.
/// Isolated from `AppModel` so 60 Hz touch updates NEVER invalidate Settings forms or Pickers.
@MainActor
final class LiveTouchState: ObservableObject {
    @Published var liveTouches: [Touch] = []
    @Published var capturedLiveStroke: [Point2D] = []
}

/// Full `Sendable` dependency bag injected into `AppModel`.
struct AppDependencies: Sendable {
    let configStore: any ConfigPersisting
    let engine: any TouchEngineRunning
    let recognizer: any GestureRecognizing
    let multitouch: any MultitouchProviding
    let modifierMonitor: any ModifierMonitoring
    let pointerSuppressor: any PointerSuppressing
    let brightness: any BrightnessControlling
    let ddc: any DDCControlling
    let volume: any VolumeControlling
    let keyboardBacklight: any KeyboardBacklightControlling
    let mediaKeys: any MediaKeySending
    let appLauncher: any AppLaunching
    let shortcuts: any ShortcutsRunning
    let windowManager: any WindowManaging
    let systemActions: any SystemActionPerforming
    let permissions: any PermissionsChecking
    let actionDispatcher: any ActionDispatching
    let touchRecorder: any TouchFrameRecording
    let setExternalDDCEnabled: @Sendable (Bool) -> Void
    let updateRateLimits: @Sendable (Int, Int) -> Void
}

// MARK: - Thread-safe Runtime State Bridge

/// Holds the latest config, visibility, throttling, and capture state for the off-main-thread
/// multitouch callback queue so idle frames perform zero MainActor dispatches.
private final class RuntimeStateBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _config: MagicTrackConfig
    private var _isCapturingGesture: Bool = false
    private var _isMainWindowVisible: Bool = true
    private var _isOverviewVisible: Bool = true
    private var _mediaScrubAccumulator: Double = 0
    private var _recordedFrameCount: Int = 0
    private var _captureStrokePoints: [Point2D] = []
    private var _captureActiveTouchId: Int?
    private var _lastPublishedModifiers: ModifierCombination = .none
    private var _lastPublishedSatisfied: Bool = false
    private var _lastPreviewTimestamp: Double = 0
    private var _lastPreviewHadTouches: Bool = false
    private var _lastCapturePublishTimestamp: Double = 0
    private var _lastCapturePublishedCount: Int = 0
    private var _lastHUDTimestamp: Double = 0

    init(config: MagicTrackConfig) {
        self._config = config
    }

    var config: MagicTrackConfig {
        get { lock.withLock { _config } }
        set { lock.withLock { _config = newValue } }
    }

    var isMainWindowVisible: Bool {
        get { lock.withLock { _isMainWindowVisible } }
        set { lock.withLock { _isMainWindowVisible = newValue } }
    }

    var isOverviewVisible: Bool {
        get { lock.withLock { _isOverviewVisible } }
        set { lock.withLock { _isOverviewVisible = newValue } }
    }

    var isCapturingGesture: Bool {
        get { lock.withLock { _isCapturingGesture } }
        set {
            lock.withLock {
                _isCapturingGesture = newValue
                if !newValue {
                    _captureStrokePoints.removeAll()
                    _captureActiveTouchId = nil
                    _lastCapturePublishedCount = 0
                    _lastCapturePublishTimestamp = 0
                }
            }
        }
    }

    func shouldPublishModifierChange(modifiers: ModifierCombination, satisfied: Bool) -> Bool {
        lock.withLock {
            guard _isMainWindowVisible else { return false }
            if modifiers != _lastPublishedModifiers || satisfied != _lastPublishedSatisfied {
                _lastPublishedModifiers = modifiers
                _lastPublishedSatisfied = satisfied
                return true
            }
            return false
        }
    }

    func shouldPublishOverviewTouches(hasTouches: Bool, timestamp: Double) -> Bool {
        lock.withLock {
            guard _isMainWindowVisible && _isOverviewVisible else { return false }
            if !hasTouches && !_lastPreviewHadTouches {
                return false
            }
            let transition = hasTouches != _lastPreviewHadTouches
            let intervalElapsed = (timestamp - _lastPreviewTimestamp) >= (1.0 / 60.0) || timestamp < _lastPreviewTimestamp
            if transition || intervalElapsed {
                _lastPreviewTimestamp = timestamp
                _lastPreviewHadTouches = hasTouches
                return true
            }
            return false
        }
    }

    func shouldPublishSliderHUD(timestamp: Double) -> Bool {
        lock.withLock {
            if (timestamp - _lastHUDTimestamp) >= (1.0 / 60.0) || timestamp < _lastHUDTimestamp {
                _lastHUDTimestamp = timestamp
                return true
            }
            return false
        }
    }

    func resetScrubAccumulator() {
        lock.withLock { _mediaScrubAccumulator = 0 }
    }

    func accumulateScrub(delta: Double, threshold: Double) -> Int {
        lock.withLock {
            _mediaScrubAccumulator += delta
            var steps = 0
            while _mediaScrubAccumulator >= threshold {
                _mediaScrubAccumulator -= threshold
                steps += 1
            }
            while _mediaScrubAccumulator <= -threshold {
                _mediaScrubAccumulator += threshold
                steps -= 1
            }
            return steps
        }
    }

    func incrementRecordedFrames() -> Int {
        lock.withLock {
            _recordedFrameCount += 1
            return _recordedFrameCount
        }
    }

    func resetRecordedFrames() {
        lock.withLock { _recordedFrameCount = 0 }
    }

    private static let maxCaptureStrokePoints = 2048

    struct CaptureOutcome {
        let shouldPublishLive: Bool
        let livePoints: [Point2D]
        let completed: [Point2D]?
        let isDrawingNow: Bool
    }

    /// Captures a single-finger trackpad stroke while the Record/Test gesture pad is active
    /// AND the activation modifier is held (so normal cursor movement never triggers accidental samples).
    func ingestCaptureFrame(_ frame: TouchFrame, modifierHeld: Bool) -> CaptureOutcome {
        lock.withLock {
            if !modifierHeld {
                let wasDrawing = _captureActiveTouchId != nil || !_captureStrokePoints.isEmpty
                _captureStrokePoints.removeAll()
                _captureActiveTouchId = nil
                _lastCapturePublishedCount = 0
                return CaptureOutcome(
                    shouldPublishLive: wasDrawing,
                    livePoints: [],
                    completed: nil,
                    isDrawingNow: false
                )
            }

            let contacts = frame.contacts.filter { $0.position.isFinite }
            if let activeId = _captureActiveTouchId {
                if let contact = contacts.first(where: { $0.id == activeId }) {
                    var appended = false
                    if _captureStrokePoints.count < Self.maxCaptureStrokePoints {
                        if let last = _captureStrokePoints.last {
                            if last.distance(to: contact.position) >= 0.008 {
                                _captureStrokePoints.append(contact.position)
                                appended = true
                            }
                        } else {
                            _captureStrokePoints.append(contact.position)
                            appended = true
                        }
                    }
                    let countChanged = appended && _captureStrokePoints.count != _lastCapturePublishedCount
                    let intervalElapsed = (frame.timestamp - _lastCapturePublishTimestamp) >= (1.0 / 60.0)
                        || frame.timestamp < _lastCapturePublishTimestamp
                    let publish = countChanged && intervalElapsed
                    if publish {
                        _lastCapturePublishedCount = _captureStrokePoints.count
                        _lastCapturePublishTimestamp = frame.timestamp
                    }
                    return CaptureOutcome(
                        shouldPublishLive: publish,
                        livePoints: publish ? _captureStrokePoints : [],
                        completed: nil,
                        isDrawingNow: true
                    )
                } else {
                    let finished = _captureStrokePoints
                    _captureStrokePoints.removeAll()
                    _captureActiveTouchId = nil
                    _lastCapturePublishedCount = 0
                    return CaptureOutcome(
                        shouldPublishLive: true,
                        livePoints: [],
                        completed: finished.count >= 2 ? finished : nil,
                        isDrawingNow: false
                    )
                }
            } else if contacts.count == 1, let first = contacts.first {
                _captureActiveTouchId = first.id
                _captureStrokePoints = [first.position]
                _lastCapturePublishedCount = 1
                _lastCapturePublishTimestamp = frame.timestamp
                return CaptureOutcome(
                    shouldPublishLive: true,
                    livePoints: _captureStrokePoints,
                    completed: nil,
                    isDrawingNow: true
                )
            }
            return CaptureOutcome(
                shouldPublishLive: false,
                livePoints: [],
                completed: nil,
                isDrawingNow: false
            )
        }
    }
}

// MARK: - AppModel

@MainActor
final class AppModel: ObservableObject {
    private static let logger = Logger(subsystem: "io.magictrack.MagicTrack", category: "AppModel")
    private static let maxDiagnosticEvents = 30

    @Published var selectedSection: SidebarSection = .overview {
        didSet {
            runtimeState.isOverviewVisible = (selectedSection == .overview)
            if selectedSection != .overview && !liveTouchState.liveTouches.isEmpty {
                liveTouchState.liveTouches = []
            }
        }
    }
    @Published var config: MagicTrackConfig
    @Published private(set) var heldModifiers: ModifierCombination = .none
    @Published private(set) var isModifierSatisfied: Bool = false
    @Published private(set) var activeZone: ZoneID?
    @Published private(set) var capabilities: CapabilitiesSnapshot
    @Published private(set) var permissions: PermissionsSnapshot
    @Published private(set) var availableShortcuts: [String] = []
    @Published private(set) var isRefreshingShortcuts: Bool = false
    @Published private(set) var recentEvents: [DiagnosticEvent] = []
    @Published private(set) var configRecoveryWarning: String?
    @Published private(set) var saveErrorMessage: String?
    @Published private(set) var launchAtLoginError: String?
    @Published private(set) var isRecordingFixtures: Bool = false
    @Published private(set) var recordedFixtureFrames: Int = 0
    @Published private(set) var fixtureRecordingError: String?
    @Published var isFullScreen: Bool = false
    @Published var isSidebarVisible: Bool = true

    /// Dedicated high-frequency touch state observed ONLY by live canvas overlays.
    let liveTouchState = LiveTouchState()
    /// Callback invoked on main actor when a physical trackpad stroke finishes during capture mode.
    var onCapturedTrackpadStroke: (([Point2D]) -> Void)?

    nonisolated let dependencies: AppDependencies
    private let hud: any HUDPresenting
    private nonisolated let runtimeState: RuntimeStateBox
    private let saveQueue = DispatchQueue(label: "io.magictrack.MagicTrack.config-io", qos: .utility)
    private var pendingSaveWorkItem: DispatchWorkItem?
    private var pendingConfigToSave: MagicTrackConfig?
    private var isStarted = false

    init(dependencies: AppDependencies, hud: any HUDPresenting) {
        self.dependencies = dependencies
        self.hud = hud

        let outcome = dependencies.configStore.loadConfig()
        var loaded = outcome.config
        Self.ensureAllTopButtonsPresent(in: &loaded)
        Self.ensureAllPresetBindingsPresent(in: &loaded)

        self.config = loaded
        self.runtimeState = RuntimeStateBox(config: loaded)

        if outcome.recoveredFromCorruption {
            if let backup = outcome.backupFileName {
                self.configRecoveryWarning = "Your previous config was invalid and moved to \(backup). Default settings were restored."
            } else {
                self.configRecoveryWarning = outcome.warning ?? "Your previous config could not be loaded. Default settings were restored."
            }
        } else if let warning = outcome.warning {
            self.configRecoveryWarning = warning
        }

        self.permissions = PermissionsSnapshot(
            accessibilityTrusted: dependencies.permissions.accessibilityTrusted,
            postEventAccessGranted: dependencies.permissions.postEventAccessGranted
        )
        self.capabilities = CapabilitiesSnapshot(
            multitouchSupported: dependencies.multitouch.isSupported,
            brightnessSupported: dependencies.brightness.isSupported,
            externalDDCSupported: dependencies.brightness.externalDDCSupported || dependencies.ddc.isSupported,
            externalDisplayCount: dependencies.ddc.connectedDisplayCount(),
            volumeSupported: dependencies.volume.isSupported,
            keyboardBacklightSupported: dependencies.keyboardBacklight.isSupported,
            mediaKeysSupported: dependencies.mediaKeys.isSupported,
            pointerSuppressionSupported: dependencies.pointerSuppressor.isSupported,
            shortcutsSupported: dependencies.shortcuts.isSupported,
            windowManagerSupported: dependencies.windowManager.isSupported,
            systemActionsSupported: dependencies.systemActions.isSupported,
            appLauncherSupported: dependencies.appLauncher.isSupported
        )

        syncLaunchAtLoginStateFromSystem()
        dependencies.setExternalDDCEnabled(loaded.sliders.externalDisplayBrightnessEnabled)
        dependencies.updateRateLimits(loaded.engine.actionCooldownMs, loaded.engine.maxActionsPerSecond)
    }

    // MARK: - Lifecycle

    func start() {
        guard !isStarted else { return }
        isStarted = true

        dependencies.pointerSuppressor.setEnabled(config.general.enabled && config.engine.suppressPointerDuringZone)

        let started = dependencies.multitouch.start { [weak self] frame in
            self?.handleMultitouchFrameOnWorkerQueue(frame)
        }
        if started {
            appendDiagnostic(category: "Input", summary: "Multitouch listener started")
        } else {
            appendDiagnostic(category: "Input", summary: "Multitouch hardware or framework unavailable")
        }

        refreshShortcuts()
    }

    func setMainWindowVisible(_ visible: Bool) {
        runtimeState.isMainWindowVisible = visible
        if !visible {
            if !liveTouchState.liveTouches.isEmpty {
                liveTouchState.liveTouches = []
            }
        }
    }

    func stop() {
        guard isStarted else { return }
        isStarted = false

        flushPendingConfigSave()
        dependencies.multitouch.stop()
        dependencies.pointerSuppressor.setSuppressing(false)
        dependencies.pointerSuppressor.setEnabled(false)
        dependencies.engine.reset()
        hud.hide()

        if dependencies.touchRecorder.isRecording {
            try? dependencies.touchRecorder.stopRecording()
            isRecordingFixtures = false
        }
    }

    // MARK: - Config Mutation & Persistence

    func updateConfig(_ mutate: (inout MagicTrackConfig) -> Void, debounceSave: Bool = false) {
        var next = config
        mutate(&next)
        Self.ensureAllTopButtonsPresent(in: &next)
        Self.ensureAllPresetBindingsPresent(in: &next)

        do {
            try next.validate()
            let pointerEnabledChanged = (next.general.enabled && next.engine.suppressPointerDuringZone)
                != (config.general.enabled && config.engine.suppressPointerDuringZone)
            let ddcChanged = next.sliders.externalDisplayBrightnessEnabled != config.sliders.externalDisplayBrightnessEnabled
            let rateLimitChanged = next.engine.actionCooldownMs != config.engine.actionCooldownMs
                || next.engine.maxActionsPerSecond != config.engine.maxActionsPerSecond

            config = next
            runtimeState.config = next

            if pointerEnabledChanged {
                let wantSuppression = next.general.enabled && next.engine.suppressPointerDuringZone
                if !wantSuppression || permissions.accessibilityTrusted {
                    dependencies.pointerSuppressor.setEnabled(wantSuppression)
                }
            }
            if ddcChanged {
                dependencies.setExternalDDCEnabled(next.sliders.externalDisplayBrightnessEnabled)
            }
            if rateLimitChanged {
                dependencies.updateRateLimits(next.engine.actionCooldownMs, next.engine.maxActionsPerSecond)
            }
            scheduleConfigSave(next, delay: debounceSave ? 0.2 : 0.0)
            saveErrorMessage = nil
        } catch {
            saveErrorMessage = error.localizedDescription
            Self.logger.error("Failed to validate config: \(error.localizedDescription, privacy: .private)")
        }
    }

    private func scheduleConfigSave(_ configToSave: MagicTrackConfig, delay: TimeInterval) {
        pendingConfigToSave = configToSave
        pendingSaveWorkItem?.cancel()

        let store = dependencies.configStore
        let item = DispatchWorkItem { [weak self] in
            do {
                try store.saveConfig(configToSave)
                Task { @MainActor [weak self] in
                    self?.saveErrorMessage = nil
                }
            } catch {
                let message = error.localizedDescription
                Self.logger.error("Failed to save config: \(message, privacy: .private)")
                Task { @MainActor [weak self] in
                    self?.saveErrorMessage = message
                }
            }
        }
        pendingSaveWorkItem = item
        if delay > 0 {
            saveQueue.asyncAfter(deadline: .now() + delay, execute: item)
        } else {
            saveQueue.async(execute: item)
        }
    }

    func flushPendingConfigSave() {
        pendingSaveWorkItem?.cancel()
        pendingSaveWorkItem = nil
        guard let toSave = pendingConfigToSave else { return }
        pendingConfigToSave = nil
        let store = dependencies.configStore
        saveQueue.sync {
            do {
                try store.saveConfig(toSave)
            } catch {
                Self.logger.error("Failed to flush config on shutdown: \(error.localizedDescription, privacy: .private)")
            }
        }
    }

    func resetToDefaults() {
        var defaults = MagicTrackConfig.defaultConfig()
        Self.ensureAllTopButtonsPresent(in: &defaults)
        Self.ensureAllPresetBindingsPresent(in: &defaults)
        defaults.general.launchAtLogin = false
        applyLaunchAtLogin(false)

        updateConfig { current in
            current = defaults
        }
        appendDiagnostic(category: "Config", summary: "Reset all settings to defaults")
    }

    func dismissRecoveryWarning() {
        configRecoveryWarning = nil
    }

    // MARK: - Launch at Login (SMAppService)

    private func syncLaunchAtLoginStateFromSystem() {
        let status = SMAppService.mainApp.status
        let isEnabled = (status == .enabled)
        if config.general.launchAtLogin != isEnabled {
            config.general.launchAtLogin = isEnabled
            runtimeState.config = config
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        applyLaunchAtLogin(enabled)
        updateConfig { cfg in
            cfg.general.launchAtLogin = enabled
        }
    }

    private func applyLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
                appendDiagnostic(category: "General", summary: "Registered Launch at Login")
            } else {
                try SMAppService.mainApp.unregister()
                appendDiagnostic(category: "General", summary: "Unregistered Launch at Login")
            }
        } catch {
            launchAtLoginError = "Could not update Launch at Login. Install MagicTrack.app in Applications and sign it to enable this setting."
            Self.logger.warning("SMAppService update failed: \(error.localizedDescription, privacy: .private)")
        }
    }

    // MARK: - Permissions & Capabilities

    /// Fast, lightweight permission-only poll (does not re-scan IOKit/DDC or spam PointerSuppressor logs).
    func refreshPermissionsOnly() {
        let newPermissions = PermissionsSnapshot(
            accessibilityTrusted: dependencies.permissions.accessibilityTrusted,
            postEventAccessGranted: dependencies.permissions.postEventAccessGranted
        )
        let becameTrusted = newPermissions.accessibilityTrusted && !permissions.accessibilityTrusted
        if newPermissions != permissions {
            permissions = newPermissions
        }
        let wantSuppression = config.general.enabled && config.engine.suppressPointerDuringZone
        if becameTrusted && wantSuppression {
            dependencies.pointerSuppressor.setEnabled(true)
            let tapSupported = dependencies.pointerSuppressor.isSupported
            if capabilities.pointerSuppressionSupported != tapSupported {
                capabilities.pointerSuppressionSupported = tapSupported
            }
        } else if !newPermissions.accessibilityTrusted && dependencies.pointerSuppressor.isEnabled {
            dependencies.pointerSuppressor.setEnabled(false)
        }
    }

    func refreshPermissionsAndCapabilities() {
        let newPermissions = PermissionsSnapshot(
            accessibilityTrusted: dependencies.permissions.accessibilityTrusted,
            postEventAccessGranted: dependencies.permissions.postEventAccessGranted
        )
        if newPermissions != permissions {
            permissions = newPermissions
        }
        let wantSuppression = config.general.enabled && config.engine.suppressPointerDuringZone
        if newPermissions.accessibilityTrusted && wantSuppression {
            dependencies.pointerSuppressor.setEnabled(true)
        } else if !wantSuppression || !newPermissions.accessibilityTrusted {
            if dependencies.pointerSuppressor.isEnabled {
                dependencies.pointerSuppressor.setEnabled(false)
            }
        }
        let newCaps = CapabilitiesSnapshot(
            multitouchSupported: dependencies.multitouch.isSupported,
            brightnessSupported: dependencies.brightness.isSupported,
            externalDDCSupported: dependencies.brightness.externalDDCSupported || dependencies.ddc.isSupported,
            externalDisplayCount: dependencies.ddc.connectedDisplayCount(),
            volumeSupported: dependencies.volume.isSupported,
            keyboardBacklightSupported: dependencies.keyboardBacklight.isSupported,
            mediaKeysSupported: dependencies.mediaKeys.isSupported,
            pointerSuppressionSupported: dependencies.pointerSuppressor.isSupported,
            shortcutsSupported: dependencies.shortcuts.isSupported,
            windowManagerSupported: dependencies.windowManager.isSupported,
            systemActionsSupported: dependencies.systemActions.isSupported,
            appLauncherSupported: dependencies.appLauncher.isSupported
        )
        if newCaps != capabilities {
            capabilities = newCaps
        }
    }

    func requestAccessibilityPermission() {
        dependencies.permissions.requestAccessibilityPermission()
        appendDiagnostic(category: "Permissions", summary: "Requested Accessibility permission")
        refreshPermissionsAndCapabilities()
    }

    func requestPostEventAccess() {
        let granted = dependencies.permissions.requestPostEventAccess()
        appendDiagnostic(category: "Permissions", summary: granted ? "Post-Event Access granted" : "Requested Post-Event Access")
        refreshPermissionsAndCapabilities()
    }

    // MARK: - Shortcuts

    func refreshShortcuts() {
        guard dependencies.shortcuts.isSupported else {
            availableShortcuts = []
            return
        }
        guard !isRefreshingShortcuts else { return }
        isRefreshingShortcuts = true

        let runner = dependencies.shortcuts
        Task.detached(priority: .userInitiated) {
            let names = runner.listShortcuts()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.availableShortcuts = names
                self.isRefreshingShortcuts = false
            }
        }
    }

    // MARK: - Gestures (Capture, Preview, Test)

    func setGestureCaptureActive(_ active: Bool) {
        runtimeState.isCapturingGesture = active
        if !active {
            liveTouchState.capturedLiveStroke = []
            onCapturedTrackpadStroke = nil
            dependencies.pointerSuppressor.setSuppressing(false)
        } else {
            dependencies.pointerSuppressor.setSuppressing(false)
            dependencies.engine.reset()
        }
    }

    func presetPreviewStrokes(for presetId: String) -> [[Point2D]] {
        dependencies.recognizer.presetStrokes(for: presetId)
    }

    func testRecognize(stroke: [Point2D]) -> GestureMatchResult? {
        dependencies.recognizer.recognize(stroke: stroke, config: config.gestures, includeDisabled: true)
    }

    // MARK: - Diagnostics & Opt-in Touch Fixtures Recording

    func startFixtureRecording(to url: URL) {
        fixtureRecordingError = nil
        do {
            runtimeState.resetRecordedFrames()
            try dependencies.touchRecorder.startRecording(to: url)
            isRecordingFixtures = true
            recordedFixtureFrames = 0
            appendDiagnostic(category: "Diagnostics", summary: "Started recording touch fixtures")
        } catch {
            fixtureRecordingError = error.localizedDescription
            isRecordingFixtures = false
            Self.logger.error("Failed to start fixture recording: \(error.localizedDescription, privacy: .private)")
        }
    }

    func stopFixtureRecording() {
        fixtureRecordingError = nil
        do {
            try dependencies.touchRecorder.stopRecording()
            let count = recordedFixtureFrames
            isRecordingFixtures = false
            appendDiagnostic(category: "Diagnostics", summary: "Saved touch fixture (\(count) frames)")
        } catch {
            fixtureRecordingError = error.localizedDescription
            isRecordingFixtures = false
            Self.logger.error("Failed to stop fixture recording: \(error.localizedDescription, privacy: .private)")
        }
    }

    func clearDiagnostics() {
        recentEvents.removeAll()
    }

    func appendDiagnostic(category: String, summary: String) {
        recentEvents.insert(DiagnosticEvent(category: category, summary: summary), at: 0)
        if recentEvents.count > Self.maxDiagnosticEvents {
            recentEvents.removeLast(recentEvents.count - Self.maxDiagnosticEvents)
        }
    }

    // MARK: - Frame Handling Pipeline (Off Main Thread)

    private nonisolated func handleMultitouchFrameOnWorkerQueue(_ frame: TouchFrame) {
        let deps = dependencies
        let currentConfig = runtimeState.config

        // Opt-in fixture recording (only when explicitly started by user).
        if deps.touchRecorder.isRecording {
            deps.touchRecorder.record(frame: frame)
            let count = runtimeState.incrementRecordedFrames()
            if count == 1 || count % 5 == 0 {
                Task { @MainActor [weak self] in
                    self?.recordedFixtureFrames = count
                }
            }
        }

        let modifiers = deps.modifierMonitor.currentModifiers()
        let satisfied = currentConfig.general.enabled && currentConfig.activation.modifiers.isSatisfied(by: modifiers)

        // Dedicated gesture capture / test mode: requires activation modifier held so normal
        // cursor movement to click Name / Action / Save never captures accidental strokes.
        if runtimeState.isCapturingGesture {
            let outcome = runtimeState.ingestCaptureFrame(frame, modifierHeld: satisfied)
            if currentConfig.engine.suppressPointerDuringZone {
                deps.pointerSuppressor.setSuppressing(outcome.isDrawingNow)
            }
            if outcome.shouldPublishLive || outcome.completed != nil {
                let livePoints = outcome.livePoints
                let completed = outcome.completed
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.liveTouchState.capturedLiveStroke = livePoints
                    if let completed {
                        self.onCapturedTrackpadStroke?(completed)
                    }
                }
            }
            if runtimeState.shouldPublishModifierChange(modifiers: modifiers, satisfied: satisfied) {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.heldModifiers = modifiers
                    self.isModifierSatisfied = satisfied
                }
            }
            return
        }

        // Fast-path: only invoke GestureEngine when modifier is satisfied or an interaction needs ending.
        if satisfied || deps.engine.isInteractionActive {
            let events = deps.engine.handleFrame(frame, modifiers: modifiers, config: currentConfig)
            for event in events {
                handleEngineEventOnWorkerQueue(event, config: currentConfig, timestamp: frame.timestamp)
            }
        }

        // Only notify AppModel when the Settings window is visible AND modifier state actually changed.
        if runtimeState.shouldPublishModifierChange(modifiers: modifiers, satisfied: satisfied) {
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.heldModifiers = modifiers
                self.isModifierSatisfied = satisfied
            }
        }

        // Only publish live touch dots to the isolated LiveTouchState when Overview is visible (max 60 Hz).
        let hasContacts = !frame.touches.isEmpty
        if runtimeState.shouldPublishOverviewTouches(hasTouches: hasContacts, timestamp: frame.timestamp) {
            let contacts = frame.contacts
            Task { @MainActor [weak self] in
                self?.liveTouchState.liveTouches = contacts
            }
        }
    }

    private nonisolated func handleEngineEventOnWorkerQueue(_ event: EngineEvent, config: MagicTrackConfig, timestamp: Double) {
        let deps = dependencies

        switch event {
        case .interactionBegan(let zone):
            if config.engine.suppressPointerDuringZone {
                deps.pointerSuppressor.setSuppressing(true)
            }
            runtimeState.resetScrubAccumulator()
            let zoneLabel = Self.zoneLabel(zone)
            Task { @MainActor [weak self] in
                self?.activeZone = zone
                self?.appendDiagnostic(category: "Engine", summary: "Interaction began: \(zoneLabel)")
            }

        case .interactionEnded:
            deps.pointerSuppressor.setSuppressing(false)
            runtimeState.resetScrubAccumulator()
            Task { @MainActor [weak self] in
                self?.activeZone = nil
                self?.appendDiagnostic(category: "Engine", summary: "Interaction ended")
            }

        case .sliderDelta(let edge, let delta):
            switch edge {
            case .left:
                guard config.sliders.brightnessEnabled else { return }
                let scaled = delta * config.sliders.brightnessSensitivity
                if let displayLevel = deps.brightness.adjustBrightness(delta: scaled),
                   config.sliders.showHUD,
                   runtimeState.shouldPublishSliderHUD(timestamp: timestamp)
                {
                    Task { @MainActor [weak self] in
                        self?.hud.showSlider(title: "Brightness", symbolName: "sun.max.fill", value: displayLevel)
                    }
                }
            case .right:
                guard config.sliders.volumeEnabled else { return }
                let scaled = delta * config.sliders.volumeSensitivity
                if let newLevel = deps.volume.adjustVolume(delta: scaled),
                   config.sliders.showHUD,
                   runtimeState.shouldPublishSliderHUD(timestamp: timestamp)
                {
                    let symbol = newLevel <= 0.001 ? "speaker.slash.fill" : "speaker.wave.3.fill"
                    Task { @MainActor [weak self] in
                        self?.hud.showSlider(title: "Volume", symbolName: symbol, value: newLevel)
                    }
                }
            }

        case .twoFingerSlide(let edge, let delta):
            let scaled = delta * config.sliders.twoFingerSensitivity
            switch edge {
            case .left:
                guard config.sliders.keyboardBacklightEnabled, deps.keyboardBacklight.isSupported else { return }
                if let newLevel = deps.keyboardBacklight.adjustLevel(delta: scaled),
                   config.sliders.showHUD,
                   runtimeState.shouldPublishSliderHUD(timestamp: timestamp)
                {
                    Task { @MainActor [weak self] in
                        self?.hud.showSlider(title: "Keyboard", symbolName: "light.max", value: newLevel)
                    }
                }
            case .right:
                guard config.sliders.mediaScrubEnabled else { return }
                let steps = runtimeState.accumulateScrub(delta: scaled, threshold: 0.08)
                if steps != 0 {
                    let key: MediaKeyAction = steps > 0 ? .fastForward : .rewind
                    for _ in 0..<abs(steps) {
                        deps.mediaKeys.send(key)
                    }
                    if config.sliders.showHUD {
                        let label = steps > 0 ? "Fast Forward" : "Rewind"
                        Task { @MainActor [weak self] in
                            self?.hud.showToast(title: label, subtitle: nil)
                        }
                    }
                }
            }

        case .buttonTap(let index):
            guard let button = config.topButton(at: index), button.primaryAction != .none else { return }
            let ok = deps.actionDispatcher.dispatch(button.primaryAction)
            let name = button.primaryAction.displayName
            Task { @MainActor [weak self] in
                self?.appendDiagnostic(category: "Button", summary: "Button \(index + 1) tap -> \(name)\(ok ? "" : " (blocked)")")
            }

        case .buttonForcePress(let index):
            guard let button = config.topButton(at: index), button.forcePressAction != .none else { return }
            let ok = deps.actionDispatcher.dispatch(button.forcePressAction)
            let name = button.forcePressAction.displayName
            Task { @MainActor [weak self] in
                self?.appendDiagnostic(category: "Button", summary: "Button \(index + 1) force press -> \(name)\(ok ? "" : " (blocked)")")
            }

        case .cornerTap(let position):
            let action = config.corners[position]
            guard action != .none else { return }
            let ok = deps.actionDispatcher.dispatch(action)
            let name = action.displayName
            Task { @MainActor [weak self] in
                self?.appendDiagnostic(category: "Corner", summary: "\(Self.cornerLabel(position)) -> \(name)\(ok ? "" : " (blocked)")")
            }

        case .strokeCompleted(let points):
            guard config.gestures.enabled else { return }
            guard let match = deps.recognizer.recognize(stroke: points, config: config.gestures, includeDisabled: false),
                  match.passedThreshold
            else {
                Task { @MainActor [weak self] in
                    self?.appendDiagnostic(category: "Gesture", summary: "Unrecognized stroke (below threshold)")
                }
                return
            }

            let action: ActionKind
            if match.isCustom, let custom = config.gestures.customGestures.first(where: { $0.id.uuidString == match.id }) {
                action = custom.action
            } else if let preset = config.gestures.presetBindings.first(where: { $0.presetId == match.id }) {
                action = preset.action
            } else {
                action = .none
            }

            guard action != .none else { return }
            let ok = deps.actionDispatcher.dispatch(action)
            let pct = Int((match.score * 100).rounded())
            let actionName = action.displayName
            let gestureName = match.name

            Task { @MainActor [weak self] in
                if ok && config.gestures.showToast {
                    self?.hud.showToast(title: gestureName, subtitle: actionName)
                }
                self?.appendDiagnostic(
                    category: "Gesture",
                    summary: "Recognized \(gestureName) (\(pct)%) -> \(actionName)\(ok ? "" : " (blocked)")"
                )
            }
        }
    }

    // MARK: - Helpers

    private static func ensureAllTopButtonsPresent(in config: inout MagicTrackConfig) {
        let defaults = MagicTrackConfig.defaultTopButtons()
        var byId: [Int: TopButtonConfig] = [:]
        for button in config.topButtons {
            byId[button.id] = button
        }
        var normalized: [TopButtonConfig] = []
        for id in 0..<MagicTrackConfig.maxTopButtons {
            if let existing = byId[id] {
                normalized.append(existing)
            } else if let fallback = defaults.first(where: { $0.id == id }) {
                normalized.append(fallback)
            } else {
                normalized.append(TopButtonConfig(id: id, label: "Button \(id + 1)", primaryAction: .none))
            }
        }
        config.topButtons = normalized
    }

    private static func ensureAllPresetBindingsPresent(in config: inout MagicTrackConfig) {
        let defaults = PresetGestureBinding.defaultBindings()
        var byId: [String: PresetGestureBinding] = [:]
        for binding in config.gestures.presetBindings {
            byId[binding.presetId] = binding
        }
        var normalized: [PresetGestureBinding] = []
        for presetId in PresetGestureBinding.builtInPresetIds {
            if let existing = byId[presetId] {
                normalized.append(existing)
            } else if let fallback = defaults.first(where: { $0.presetId == presetId }) {
                normalized.append(fallback)
            } else {
                normalized.append(PresetGestureBinding(presetId: presetId, action: .none, enabled: false))
            }
        }
        config.gestures.presetBindings = normalized
    }

    private nonisolated static func zoneLabel(_ zone: ZoneID) -> String {
        switch zone {
        case .leftEdge: return "Left Strip"
        case .rightEdge: return "Right Strip"
        case .topButton(let idx): return "Top Button \(idx + 1)"
        case .corner(let pos): return cornerLabel(pos)
        case .center: return "Center Pad"
        }
    }

    nonisolated static func cornerLabel(_ corner: CornerPosition) -> String {
        switch corner {
        case .topLeft: return "Top-Left"
        case .topRight: return "Top-Right"
        case .bottomLeft: return "Bottom-Left"
        case .bottomRight: return "Bottom-Right"
        }
    }

    static func presetDisplayName(_ presetId: String) -> String {
        switch presetId {
        case "circle": return "Circle"
        case "check": return "Check Mark"
        case "x": return "X"
        case "triangle": return "Triangle"
        case "arrowLeft": return "Arrow Left (←)"
        case "arrowRight": return "Arrow Right (→)"
        case "arrowUp": return "Arrow Up (↑)"
        case "arrowDown": return "Arrow Down (↓)"
        case "z": return "Z"
        case "s": return "S"
        case "m": return "M"
        case "l": return "L"
        default: return presetId
        }
    }
}
