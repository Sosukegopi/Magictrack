import MagicTrackCore
import SwiftUI

struct SlidersView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                SectionPageHeader(
                    title: "Edge Sliders",
                    subtitle: "Hold your activation modifier and slide vertically along the left or right trackpad edges."
                )

                // Left Edge 1-Finger: Display Brightness
                GroupBox {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Label("Left Edge · 1-Finger — Display Brightness", systemImage: "sun.max.fill")
                                .font(.headline)
                            Spacer()
                            Toggle("", isOn: binding(\.brightnessEnabled))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .accessibilityLabel("Enable left edge display brightness slider")
                        }

                        if model.config.sliders.brightnessEnabled {
                            sliderRow(
                                title: "Sensitivity",
                                value: binding(\.brightnessSensitivity),
                                range: SliderConfig.sensitivityRange,
                                display: String(format: "%.2f×", model.config.sliders.brightnessSensitivity)
                            )

                            sliderRow(
                                title: "Step Size (fallback)",
                                value: binding(\.brightnessStep),
                                range: SliderConfig.stepRange,
                                display: "\(Int((model.config.sliders.brightnessStep * 100).rounded()))%"
                            )

                            Divider()

                            HStack(alignment: .center, spacing: 10) {
                                Toggle(isOn: binding(\.externalDisplayBrightnessEnabled)) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Adjust external displays via DDC/CI")
                                            .font(.subheadline)
                                        Text("Also updates connected external monitors that support DDC/CI brightness control.")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .toggleStyle(.switch)
                                .accessibilityLabel("Enable external monitor DDC brightness")

                                Spacer()

                                availabilityBadge(
                                    available: model.capabilities.externalDDCSupported,
                                    availableText: model.capabilities.externalDisplayCount > 0
                                        ? "DDC Ready (\(model.capabilities.externalDisplayCount))"
                                        : "DDC Ready",
                                    unavailableText: "No DDC Display"
                                )
                            }
                        }
                    }
                    .padding(6)
                }

                // Right Edge 1-Finger: System Volume
                GroupBox {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Label("Right Edge · 1-Finger — System Volume", systemImage: "speaker.wave.3.fill")
                                .font(.headline)
                            Spacer()
                            Toggle("", isOn: binding(\.volumeEnabled))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .accessibilityLabel("Enable right edge system volume slider")
                        }

                        if model.config.sliders.volumeEnabled {
                            sliderRow(
                                title: "Sensitivity",
                                value: binding(\.volumeSensitivity),
                                range: SliderConfig.sensitivityRange,
                                display: String(format: "%.2f×", model.config.sliders.volumeSensitivity)
                            )

                            sliderRow(
                                title: "Step Size (fallback)",
                                value: binding(\.volumeStep),
                                range: SliderConfig.stepRange,
                                display: "\(Int((model.config.sliders.volumeStep * 100).rounded()))%"
                            )
                        }
                    }
                    .padding(6)
                }

                // Left Edge 2-Finger: Keyboard Backlight (hidden completely if unsupported!)
                if model.capabilities.keyboardBacklightSupported {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Label("Left Edge · 2-Finger — Keyboard Backlight", systemImage: "light.max")
                                    .font(.headline)
                                Spacer()
                                Toggle("", isOn: binding(\.keyboardBacklightEnabled))
                                    .labelsHidden()
                                    .toggleStyle(.switch)
                                    .accessibilityLabel("Enable left edge two-finger keyboard backlight slider")
                            }
                            Text("Slide two fingers vertically on the left edge to adjust built-in keyboard illumination.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(6)
                    }
                }

                // Right Edge 2-Finger: Media Scrub
                GroupBox {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Label("Right Edge · 2-Finger — Media Scrub", systemImage: "forward.frame.fill")
                                .font(.headline)
                            Spacer()
                            Toggle("", isOn: binding(\.mediaScrubEnabled))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .accessibilityLabel("Enable right edge two-finger media scrub")
                        }

                        Text("Slide two fingers up or down on the right edge to send Fast Forward / Rewind media events.")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        if model.config.sliders.mediaScrubEnabled || (model.capabilities.keyboardBacklightSupported && model.config.sliders.keyboardBacklightEnabled) {
                            sliderRow(
                                title: "2-Finger Sensitivity",
                                value: binding(\.twoFingerSensitivity),
                                range: SliderConfig.sensitivityRange,
                                display: String(format: "%.2f×", model.config.sliders.twoFingerSensitivity)
                            )
                        }
                    }
                    .padding(6)
                }

                // Slider HUD
                GroupBox("Feedback HUD") {
                    Toggle(isOn: binding(\.showHUD)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Show floating slider HUD")
                                .font(.subheadline.weight(.medium))
                            Text("Displays a compact translucent overlay with level feedback while adjusting sliders.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.switch)
                    .padding(6)
                    .accessibilityLabel("Show floating slider HUD")
                }
            }
            .padding(24)
        }
    }

    private func binding<T>(_ keyPath: WritableKeyPath<SliderConfig, T>) -> Binding<T> {
        Binding(
            get: { model.config.sliders[keyPath: keyPath] },
            set: { newValue in
                model.updateConfig { $0.sliders[keyPath: keyPath] = newValue }
            }
        )
    }

    private func sliderRow(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        display: String
    ) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(width: 140, alignment: .leading)
            Slider(value: value, in: range)
                .accessibilityLabel(title)
                .accessibilityValue(display)
            Text(display)
                .font(.callout.monospacedDigit())
                .frame(width: 54, alignment: .trailing)
        }
    }

    private func availabilityBadge(available: Bool, availableText: String, unavailableText: String) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(available ? Color.green : Color.secondary.opacity(0.6))
                .frame(width: 7, height: 7)
            Text(available ? availableText : unavailableText)
                .font(.caption2.weight(.medium))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            Capsule()
                .fill(available ? Color.green.opacity(0.12) : Color.primary.opacity(0.06))
        )
    }
}
