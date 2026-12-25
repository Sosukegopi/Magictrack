import MagicTrackCore
import SwiftUI

struct ButtonsView: View {
    @ObservedObject var model: AppModel

    private var buttonCount: Int {
        model.config.zones.buttonCount
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                SectionPageHeader(
                    title: "Top Row Buttons",
                    subtitle: "Tap a top-row zone for its primary action, or press harder (force press) for its secondary action."
                )

                // Count & Force-Press Threshold
                GroupBox("Top Row Settings") {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text("Number of Buttons")
                                .font(.subheadline)
                            Spacer()
                            Picker("Number of Buttons", selection: Binding(
                                get: { model.config.zones.buttonCount },
                                set: { count in
                                    model.updateConfig { $0.zones.buttonCount = count }
                                }
                            )) {
                                Text("5 Buttons").tag(5)
                                Text("6 Buttons").tag(6)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 220)
                            .accessibilityLabel("Top row button count")
                        }

                        Divider()

                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Force-Press Pressure Threshold")
                                    .font(.subheadline)
                                Text("Higher values require a firmer press to trigger secondary actions.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Slider(
                                value: Binding(
                                    get: { model.config.engine.forcePressPressureThreshold },
                                    set: { val in
                                        model.updateConfig { $0.engine.forcePressPressureThreshold = val }
                                    }
                                ),
                                in: EngineTuningConfig.forcePressPressureThresholdRange
                            )
                            .frame(width: 180)
                            .accessibilityLabel("Force-press pressure threshold")
                            .accessibilityValue("\(Int((model.config.engine.forcePressPressureThreshold * 100).rounded())) percent")

                            Text("\(Int((model.config.engine.forcePressPressureThreshold * 100).rounded()))%")
                                .font(.callout.monospacedDigit())
                                .frame(width: 44, alignment: .trailing)
                        }

                        // Compact visual preview strip
                        HStack(spacing: 4) {
                            ForEach(0..<buttonCount, id: \.self) { index in
                                let button = buttonConfig(at: index)
                                VStack(spacing: 2) {
                                    Text("\(index + 1)")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(.secondary)
                                    Text(button.label.isEmpty ? "Button \(index + 1)" : button.label)
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .padding(.horizontal, 4)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(Color.teal.opacity(0.12))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(Color.teal.opacity(0.3), lineWidth: 1)
                                )
                            }
                        }
                    }
                    .padding(6)
                }

                // Individual Button Editors
                VStack(spacing: 12) {
                    ForEach(0..<buttonCount, id: \.self) { index in
                        TopButtonEditorCard(
                            index: index,
                            button: buttonBinding(at: index),
                            model: model
                        )
                    }
                }
            }
            .padding(24)
        }
    }

    private func buttonConfig(at index: Int) -> TopButtonConfig {
        model.config.topButton(at: index) ?? TopButtonConfig(id: index, label: "Button \(index + 1)", primaryAction: .none)
    }

    private func buttonBinding(at index: Int) -> Binding<TopButtonConfig> {
        Binding(
            get: { buttonConfig(at: index) },
            set: { updated in
                model.updateConfig { cfg in
                    if let pos = cfg.topButtons.firstIndex(where: { $0.id == index }) {
                        cfg.topButtons[pos] = updated
                    } else {
                        cfg.topButtons.append(updated)
                    }
                }
            }
        )
    }
}

private struct TopButtonEditorCard: View {
    let index: Int
    @Binding var button: TopButtonConfig
    @ObservedObject var model: AppModel

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text("Button \(index + 1)")
                        .font(.headline)
                        .frame(width: 82, alignment: .leading)

                    TextField("Label", text: labelBinding)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 240)
                        .accessibilityLabel("Button \(index + 1) label")

                    Spacer()

                    Text("\(button.label.count)/\(TopButtonConfig.maxLabelLength)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Divider()

                ActionKindPicker(
                    label: "Tap",
                    selection: Binding(
                        get: { button.primaryAction },
                        set: { newAction in
                            var copy = button
                            copy.primaryAction = newAction
                            button = copy
                        }
                    ),
                    model: model,
                    showDNDTip: false
                )

                ActionKindPicker(
                    label: "Force Press",
                    selection: Binding(
                        get: { button.forcePressAction },
                        set: { newAction in
                            var copy = button
                            copy.forcePressAction = newAction
                            button = copy
                        }
                    ),
                    model: model,
                    showDNDTip: index == 0
                )
            }
            .padding(6)
        }
    }

    private var labelBinding: Binding<String> {
        Binding(
            get: { button.label },
            set: { raw in
                let filtered = String(
                    raw.unicodeScalars
                        .filter { $0.properties.generalCategory != .control }
                        .prefix(TopButtonConfig.maxLabelLength)
                )
                var copy = button
                copy.label = filtered
                button = copy
            }
        )
    }
}
