import MagicTrackCore
import SwiftUI

struct GeneralView: View {
    @ObservedObject var model: AppModel
    @State private var showResetConfirmation = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                SectionPageHeader(
                    title: "General",
                    subtitle: "Startup behavior, gesture engine timing tolerances, and configuration management."
                )

                if let warning = model.configRecoveryWarning {
                    StatusBanner(
                        style: .warning,
                        title: "Corrupt Configuration Recovered",
                        message: warning,
                        actionTitle: "Dismiss"
                    ) {
                        model.dismissRecoveryWarning()
                    }
                }

                if let saveError = model.saveErrorMessage {
                    StatusBanner(
                        style: .error,
                        title: "Could Not Save Settings",
                        message: saveError
                    )
                }

                // Launch at Login
                GroupBox("Startup") {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle(isOn: Binding(
                            get: { model.config.general.launchAtLogin },
                            set: { enabled in
                                model.setLaunchAtLogin(enabled)
                            }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Launch MagicTrack at login")
                                    .font(.subheadline.weight(.medium))
                                Text("Uses macOS Service Management (SMAppService). Off by default.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .toggleStyle(.switch)
                        .accessibilityLabel("Launch MagicTrack at login")

                        if let loginError = model.launchAtLoginError {
                            StatusBanner(
                                style: .warning,
                                title: "Launch at Login Unavailable",
                                message: loginError
                            )
                        }
                    }
                    .padding(6)
                }

                // Engine Tuning
                GroupBox("Engine Tuning") {
                    VStack(alignment: .leading, spacing: 14) {
                        doubleSliderRow(
                            title: "Tap Max Duration",
                            subtitle: "Maximum contact time for a top button or corner tap.",
                            value: Binding(
                                get: { model.config.engine.tapMaxDuration },
                                set: { val in model.updateConfig { $0.engine.tapMaxDuration = val } }
                            ),
                            range: EngineTuningConfig.tapMaxDurationRange,
                            formatted: String(format: "%.2f s", model.config.engine.tapMaxDuration)
                        )

                        Divider()

                        doubleSliderRow(
                            title: "Tap Max Movement",
                            subtitle: "Maximum normalized travel allowed before a touch becomes a drag.",
                            value: Binding(
                                get: { model.config.engine.tapMaxMovement },
                                set: { val in model.updateConfig { $0.engine.tapMaxMovement = val } }
                            ),
                            range: EngineTuningConfig.tapMaxMovementRange,
                            formatted: String(format: "%.3f", model.config.engine.tapMaxMovement)
                        )

                        Divider()

                        intSliderRow(
                            title: "Action Cooldown",
                            subtitle: "Minimum debounce delay between repeated dispatches of the same trigger.",
                            value: Binding(
                                get: { model.config.engine.actionCooldownMs },
                                set: { val in model.updateConfig { $0.engine.actionCooldownMs = val } }
                            ),
                            range: EngineTuningConfig.actionCooldownMsRange,
                            step: 25,
                            formatted: "\(model.config.engine.actionCooldownMs) ms"
                        )

                        Divider()

                        intSliderRow(
                            title: "Max Actions / Second",
                            subtitle: "Global rate limit protecting the system against runaway triggers.",
                            value: Binding(
                                get: { model.config.engine.maxActionsPerSecond },
                                set: { val in model.updateConfig { $0.engine.maxActionsPerSecond = val } }
                            ),
                            range: EngineTuningConfig.maxActionsPerSecondRange,
                            step: 1,
                            formatted: "\(model.config.engine.maxActionsPerSecond) / s"
                        )
                    }
                    .padding(6)
                }

                // Reset
                GroupBox("Reset") {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Reset All Settings to Defaults")
                                .font(.subheadline.weight(.medium))
                            Text("Restores default zone layout, sliders, top buttons, corners, presets, and clears custom gestures.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Reset to Defaults…", role: .destructive) {
                            showResetConfirmation = true
                        }
                        .accessibilityHint("Shows a confirmation dialog before restoring default settings.")
                    }
                    .padding(6)
                }
            }
            .padding(24)
        }
        .alert("Reset MagicTrack to Defaults?", isPresented: $showResetConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Reset", role: .destructive) {
                model.resetToDefaults()
            }
        } message: {
            Text("This replaces your zone sizes, button actions, corners, and custom gestures with the factory defaults.")
        }
    }

    private func doubleSliderRow(
        title: String,
        subtitle: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        formatted: String
    ) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Slider(value: value, in: range)
                .frame(width: 170)
                .accessibilityLabel(title)
                .accessibilityValue(formatted)
            Text(formatted)
                .font(.callout.monospacedDigit())
                .frame(width: 60, alignment: .trailing)
        }
    }

    private func intSliderRow(
        title: String,
        subtitle: String,
        value: Binding<Int>,
        range: ClosedRange<Int>,
        step: Int,
        formatted: String
    ) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Slider(
                value: Binding(
                    get: { Double(value.wrappedValue) },
                    set: { value.wrappedValue = Int(($0 / Double(step)).rounded()) * step }
                ),
                in: Double(range.lowerBound)...Double(range.upperBound)
            )
            .frame(width: 170)
            .accessibilityLabel(title)
            .accessibilityValue(formatted)
            Text(formatted)
                .font(.callout.monospacedDigit())
                .frame(width: 60, alignment: .trailing)
        }
    }
}
