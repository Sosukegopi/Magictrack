import MagicTrackCore
import SwiftUI

struct GesturesView: View {
    @ObservedObject var model: AppModel
    @State private var showRecordSheet = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top, spacing: 12) {
                    SectionPageHeader(
                        title: "Center Pad Gestures",
                        subtitle: "Draw a shape with one finger in the center zone while holding your activation modifier."
                    )
                    Button {
                        showRecordSheet = true
                    } label: {
                        Label("Record New Gesture", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .fixedSize()
                    .disabled(model.config.gestures.customGestures.count >= GestureRecognitionConfig.maxCustomGestures)
                    .accessibilityHint("Opens a sheet to record a custom trackpad gesture with 3 or more samples.")
                }

                // Master Settings
                GroupBox("Recognition Settings") {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle(isOn: Binding(
                            get: { model.config.gestures.enabled },
                            set: { val in model.updateConfig { $0.gestures.enabled = val } }
                        )) {
                            Text("Enable center-pad gesture recognition")
                                .font(.subheadline.weight(.medium))
                        }
                        .toggleStyle(.switch)

                        Toggle(isOn: Binding(
                            get: { model.config.gestures.showToast },
                            set: { val in model.updateConfig { $0.gestures.showToast = val } }
                        )) {
                            Text("Show brief toast notification when a gesture is recognized")
                                .font(.subheadline)
                        }
                        .toggleStyle(.switch)

                        Divider()

                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Score Threshold")
                                    .font(.subheadline)
                                Text("Strokes scoring below this confidence level are ignored.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Slider(
                                value: Binding(
                                    get: { model.config.gestures.scoreThreshold },
                                    set: { val in model.updateConfig { $0.gestures.scoreThreshold = val } }
                                ),
                                in: GestureRecognitionConfig.scoreThresholdRange
                            )
                            .frame(width: 180)
                            .accessibilityLabel("Gesture score threshold")
                            .accessibilityValue("\(Int((model.config.gestures.scoreThreshold * 100).rounded())) percent")

                            Text("\(Int((model.config.gestures.scoreThreshold * 100).rounded()))%")
                                .font(.callout.monospacedDigit())
                                .frame(width: 44, alignment: .trailing)
                        }
                    }
                    .padding(6)
                }

                // Interactive Test Pad
                GestureTestPadView(model: model)

                // Custom Gestures
                GroupBox("Custom Gestures (\(model.config.gestures.customGestures.count)/\(GestureRecognitionConfig.maxCustomGestures))") {
                    if model.config.gestures.customGestures.isEmpty {
                        HStack {
                            Text("No custom gestures yet. Click \"Record New Gesture\" to train your own shape.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(10)
                    } else {
                        VStack(spacing: 10) {
                            ForEach(model.config.gestures.customGestures) { custom in
                                customGestureRow(custom)
                                if custom.id != model.config.gestures.customGestures.last?.id {
                                    Divider()
                                }
                            }
                        }
                        .padding(6)
                    }
                }

                // Built-in Presets (all 12)
                GroupBox("Built-In Presets (12)") {
                    VStack(spacing: 10) {
                        ForEach(PresetGestureBinding.builtInPresetIds, id: \.self) { presetId in
                            presetRow(for: presetId)
                            if presetId != PresetGestureBinding.builtInPresetIds.last {
                                Divider()
                            }
                        }
                    }
                    .padding(6)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .sheet(isPresented: $showRecordSheet) {
            RecordGestureSheet(model: model)
        }
    }

    private func presetBinding(for presetId: String) -> PresetGestureBinding {
        model.config.gestures.presetBindings.first(where: { $0.presetId == presetId })
            ?? PresetGestureBinding(presetId: presetId, action: .none, enabled: false)
    }

    private func updatePreset(_ presetId: String, mutate: (inout PresetGestureBinding) -> Void) {
        model.updateConfig { cfg in
            if let idx = cfg.gestures.presetBindings.firstIndex(where: { $0.presetId == presetId }) {
                mutate(&cfg.gestures.presetBindings[idx])
            } else {
                var fresh = PresetGestureBinding(presetId: presetId, action: .none, enabled: false)
                mutate(&fresh)
                cfg.gestures.presetBindings.append(fresh)
            }
        }
    }

    private func presetRow(for presetId: String) -> some View {
        let binding = presetBinding(for: presetId)
        let previewStrokes = model.presetPreviewStrokes(for: presetId)

        return HStack(alignment: .center, spacing: 10) {
            GestureStrokePreview(
                strokes: previewStrokes,
                strokeColor: binding.enabled ? .accentColor : .secondary
            )
            .equatable()
            .frame(width: 38, height: 38)

            Toggle("", isOn: Binding(
                get: { binding.enabled },
                set: { enabled in
                    updatePreset(presetId) { $0.enabled = enabled }
                }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .accessibilityLabel("Enable \(AppModel.presetDisplayName(presetId)) preset")

            Text(AppModel.presetDisplayName(presetId))
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
                .frame(width: 96, alignment: .leading)

            ActionKindPicker(
                label: "",
                selection: Binding(
                    get: { binding.action },
                    set: { action in
                        updatePreset(presetId) {
                            $0.action = action
                            if action != .none {
                                $0.enabled = true
                            }
                        }
                    }
                ),
                model: model,
                showDNDTip: false
            )

            Spacer(minLength: 0)
        }
    }

    private func customGestureRow(_ custom: CustomGestureConfig) -> some View {
        HStack(alignment: .center, spacing: 10) {
            GestureStrokePreview(
                points: custom.samples.first ?? [],
                strokeColor: custom.enabled ? .purple : .secondary
            )
            .equatable()
            .frame(width: 38, height: 38)

            Toggle("", isOn: Binding(
                get: { custom.enabled },
                set: { enabled in
                    model.updateConfig { cfg in
                        if let idx = cfg.gestures.customGestures.firstIndex(where: { $0.id == custom.id }) {
                            cfg.gestures.customGestures[idx].enabled = enabled
                        }
                    }
                }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .accessibilityLabel("Enable custom gesture \(custom.name)")

            VStack(alignment: .leading, spacing: 2) {
                Text(custom.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Text("\(custom.samples.count) samples")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(width: 96, alignment: .leading)

            ActionKindPicker(
                label: "",
                selection: Binding(
                    get: { custom.action },
                    set: { action in
                        model.updateConfig { cfg in
                            if let idx = cfg.gestures.customGestures.firstIndex(where: { $0.id == custom.id }) {
                                cfg.gestures.customGestures[idx].action = action
                            }
                        }
                    }
                ),
                model: model,
                showDNDTip: false
            )

            Spacer(minLength: 4)

            Button(role: .destructive) {
                model.updateConfig { cfg in
                    cfg.gestures.customGestures.removeAll { $0.id == custom.id }
                }
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Delete custom gesture")
            .accessibilityLabel("Delete custom gesture \(custom.name)")
        }
    }
}

// MARK: - Isolated Live Capture Canvas

private struct LiveCapturedStrokeCanvas: View {
    @ObservedObject var liveTouchState: LiveTouchState
    let fallbackPoints: [Point2D]
    let strokeColor: Color
    let emptySymbol: String
    let emptyPrompt: String

    var body: some View {
        let displayPoints = !liveTouchState.capturedLiveStroke.isEmpty
            ? liveTouchState.capturedLiveStroke
            : fallbackPoints

        if displayPoints.count >= 2 {
            Canvas { context, canvasSize in
                var path = Path()
                let mapped = displayPoints.map { pt in
                    CGPoint(
                        x: CGFloat(pt.x) * canvasSize.width,
                        y: CGFloat(1.0 - pt.y) * canvasSize.height
                    )
                }
                path.move(to: mapped[0])
                for p in mapped.dropFirst() {
                    path.addLine(to: p)
                }
                context.stroke(
                    path,
                    with: .color(strokeColor),
                    style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)
                )
            }
            .allowsHitTesting(false)
        } else {
            VStack(spacing: 4) {
                Image(systemName: emptySymbol)
                    .font(.title2)
                    .foregroundStyle(.secondary)
                Text(emptyPrompt)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .allowsHitTesting(false)
        }
    }
}

// MARK: - Live Test Pad (Recognizes Without Executing)

private struct GestureTestPadView: View {
    @ObservedObject var model: AppModel
    @State private var isListeningTrackpad = false
    @State private var isDragging = false
    @State private var drawnPoints: [Point2D] = []
    @State private var lastResult: GestureMatchResult?
    @State private var didEvaluateStroke = false

    private var modifierLabel: String {
        let display = model.config.activation.modifiers.displayString
        return display.isEmpty ? "your activation modifier" : display
    }

    var body: some View {
        GroupBox("Test Pad (Dry Run — Actions Are Not Executed)") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text(isListeningTrackpad
                         ? "Hold \(modifierLabel) and draw on your trackpad, or drag inside the box below."
                         : "Drag directly with your pointer below, or enable Trackpad Capture to test physical strokes.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Toggle("Capture Trackpad", isOn: $isListeningTrackpad)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .fixedSize()
                        .disabled(!model.capabilities.multitouchSupported)
                        .accessibilityLabel("Capture physical trackpad strokes for testing")
                }

                GeometryReader { proxy in
                    let size = proxy.size

                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor))
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(
                                isListeningTrackpad ? Color.accentColor : Color.primary.opacity(0.15),
                                style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])
                            )

                        LiveCapturedStrokeCanvas(
                            liveTouchState: model.liveTouchState,
                            fallbackPoints: drawnPoints,
                            strokeColor: .accentColor,
                            emptySymbol: "scribble",
                            emptyPrompt: isListeningTrackpad
                                ? "Hold \(modifierLabel) and draw on your trackpad…"
                                : "Drag here to test a gesture"
                        )
                    }
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 2)
                            .onChanged { value in
                                let nx = min(max(Double(value.location.x / max(size.width, 1)), 0), 1)
                                // Convert visual y (top=0) to normalized trackpad y (bottom=0, top=1).
                                let ny = min(max(1.0 - Double(value.location.y / max(size.height, 1)), 0), 1)
                                let pt = Point2D(x: nx, y: ny)
                                if !isDragging {
                                    isDragging = true
                                    drawnPoints = [pt]
                                    lastResult = nil
                                    didEvaluateStroke = false
                                } else if let last = drawnPoints.last {
                                    if last.distance(to: pt) >= 0.01 {
                                        drawnPoints.append(pt)
                                    }
                                } else {
                                    drawnPoints = [pt]
                                }
                            }
                            .onEnded { _ in
                                isDragging = false
                                evaluateStroke(drawnPoints)
                            }
                    )
                }
                .frame(height: 150)

                HStack {
                    if let result = lastResult {
                        let pct = Int((result.score * 100).rounded())
                        let isActiveMatch = result.passedThreshold && result.isEnabled
                        Image(systemName: isActiveMatch ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .foregroundStyle(isActiveMatch ? .green : .orange)
                        if !result.passedThreshold {
                            Text("Closest: **\(result.name)** — \(pct)% (below threshold)")
                                .font(.subheadline)
                        } else if !result.isEnabled {
                            Text("Match: **\(result.name)** — \(pct)% (disabled below)")
                                .font(.subheadline)
                        } else {
                            Text("Match: **\(result.name)** — \(pct)% confidence")
                                .font(.subheadline)
                        }
                    } else if didEvaluateStroke {
                        Image(systemName: "questionmark.circle")
                            .foregroundStyle(.secondary)
                        Text("No matching gesture recognized.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Draw a gesture above to inspect match score.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if !drawnPoints.isEmpty || didEvaluateStroke {
                        Button("Clear") {
                            drawnPoints.removeAll()
                            lastResult = nil
                            didEvaluateStroke = false
                        }
                        .controlSize(.small)
                    }
                }
            }
            .padding(6)
        }
        .onValueChange(of: isListeningTrackpad) { active in
            if active {
                model.onCapturedTrackpadStroke = { stroke in
                    drawnPoints = stroke
                    evaluateStroke(stroke)
                }
                model.setGestureCaptureActive(true)
            } else {
                model.setGestureCaptureActive(false)
            }
        }
        .onDisappear {
            if isListeningTrackpad {
                isListeningTrackpad = false
                model.setGestureCaptureActive(false)
            }
        }
    }

    private func evaluateStroke(_ stroke: [Point2D]) {
        guard stroke.count >= 2 else { return }
        didEvaluateStroke = true
        lastResult = model.testRecognize(stroke: stroke)
    }
}

// MARK: - Record New Gesture Sheet

private struct RecordGestureSheet: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var name: String = ""
    @State private var action: ActionKind = .none
    @State private var recordedSamples: [[Point2D]] = []
    @State private var activeDragPoints: [Point2D] = []
    @State private var errorMessage: String?

    private let requiredSamples = CustomGestureConfig.sampleCountRange.lowerBound
    private let maxSamples = CustomGestureConfig.sampleCountRange.upperBound

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool {
        !trimmedName.isEmpty
            && trimmedName.count <= CustomGestureConfig.maxNameLength
            && recordedSamples.count >= requiredSamples
            && action.isValid
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Record New Gesture")
                    .font(.title3.weight(.semibold))
                Spacer()
                Text("\(recordedSamples.count)/\(requiredSamples) minimum samples")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(recordedSamples.count >= requiredSamples ? .green : .secondary)
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text("Name")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(width: 92, alignment: .leading)
                    TextField("e.g. Lightning Bolt", text: $name)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Custom gesture name")
                }

                ActionKindPicker(
                    label: "Action",
                    selection: $action,
                    model: model,
                    showDNDTip: false
                )
            }

            Divider()

            // Drawing / Live Trackpad Recording Pad
            VStack(alignment: .leading, spacing: 8) {
                let mod = model.config.activation.modifiers.displayString
                let modText = mod.isEmpty ? "your activation modifier" : mod
                Text(model.capabilities.multitouchSupported
                     ? "Drag inside the box below \(requiredSamples)+ times, or hold \(modText) and draw directly on your trackpad."
                     : "Drag inside the box below to draw the same shape \(requiredSamples)+ times.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                GeometryReader { proxy in
                    let size = proxy.size

                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor))
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.6), lineWidth: 1.5)

                        LiveCapturedStrokeCanvas(
                            liveTouchState: model.liveTouchState,
                            fallbackPoints: activeDragPoints,
                            strokeColor: .purple,
                            emptySymbol: "hand.draw",
                            emptyPrompt: "Sample \(min(recordedSamples.count + 1, maxSamples))"
                        )
                    }
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 2)
                            .onChanged { value in
                                guard recordedSamples.count < maxSamples else { return }
                                let nx = min(max(Double(value.location.x / max(size.width, 1)), 0), 1)
                                let ny = min(max(1.0 - Double(value.location.y / max(size.height, 1)), 0), 1)
                                let pt = Point2D(x: nx, y: ny)
                                if let last = activeDragPoints.last {
                                    if last.distance(to: pt) >= 0.01 {
                                        activeDragPoints.append(pt)
                                    }
                                } else {
                                    activeDragPoints = [pt]
                                }
                            }
                            .onEnded { _ in
                                appendRecordedStroke(activeDragPoints)
                                activeDragPoints.removeAll()
                            }
                    )
                }
                .frame(height: 180)

                // Recorded sample thumbnails
                HStack(spacing: 8) {
                    ForEach(Array(recordedSamples.enumerated()), id: \.offset) { idx, sample in
                        VStack(spacing: 2) {
                            GestureStrokePreview(points: sample, strokeColor: .purple, lineWidth: 1.5)
                                .frame(width: 42, height: 42)
                            Text("#\(idx + 1)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if !recordedSamples.isEmpty {
                        Button("Undo Last") {
                            recordedSamples.removeLast()
                        }
                        .controlSize(.small)
                        Button("Clear") {
                            recordedSamples.removeAll()
                        }
                        .controlSize(.small)
                    }
                }
                .frame(minHeight: 54)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Divider()

            HStack {
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("Save Gesture") {
                    saveGesture()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
        }
        .padding(20)
        .frame(width: 560)
        .onAppear {
            model.onCapturedTrackpadStroke = { stroke in
                appendRecordedStroke(stroke)
            }
            model.setGestureCaptureActive(true)
        }
        .onDisappear {
            model.setGestureCaptureActive(false)
        }
    }

    private func appendRecordedStroke(_ raw: [Point2D]) {
        guard recordedSamples.count < maxSamples else { return }
        guard raw.count >= 2 else { return }
        let resampled = StrokeGeometryHelper.resample(raw, targetCount: 64)
        guard resampled.count >= 2 else { return }
        recordedSamples.append(resampled)
        errorMessage = nil
    }

    private func saveGesture() {
        let gesture = CustomGestureConfig(
            name: trimmedName,
            samples: recordedSamples,
            action: action,
            enabled: true
        )
        do {
            try gesture.validate()
            model.updateConfig { cfg in
                cfg.gestures.customGestures.append(gesture)
            }
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
