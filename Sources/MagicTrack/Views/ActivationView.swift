import MagicTrackCore
import SwiftUI

struct ActivationView: View {
    @ObservedObject var model: AppModel
    @State private var attemptedEmptySelection = false

    private var selectedModifiers: ModifierCombination {
        model.config.activation.modifiers
    }

    private var isCommandAlone: Bool {
        selectedModifiers.keys == [.command]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                SectionPageHeader(
                    title: "Activation",
                    subtitle: "Control when MagicTrack zones wake up. With no modifier held, your trackpad behaves 100% natively."
                )

                GroupBox {
                    Toggle(isOn: Binding(
                        get: { model.config.general.enabled },
                        set: { enabled in
                            model.updateConfig { $0.general.enabled = enabled }
                        }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Enable MagicTrack")
                                .font(.headline)
                            Text("Turn off to temporarily suspend all sliders, top buttons, corners, and gestures.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.switch)
                    .padding(6)
                    .accessibilityLabel("Enable MagicTrack")
                }

                GroupBox("Activation Modifier") {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Hold the exact modifier combination below to activate trackpad zones. Default is ⌥ Option.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        HStack(spacing: 10) {
                            ForEach(ModifierKey.allCases, id: \.self) { key in
                                modifierKeycap(for: key)
                            }
                        }

                        HStack(spacing: 8) {
                            Text("Current combination:")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(selectedModifiers.displayString.isEmpty ? "None" : selectedModifiers.displayString)
                                .font(.callout.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(Color.accentColor.opacity(0.14))
                                )
                            Spacer()
                            if selectedModifiers != .defaultActivation {
                                Button("Use Default (⌥ Option)") {
                                    attemptedEmptySelection = false
                                    model.updateConfig { $0.activation.modifiers = .defaultActivation }
                                }
                                .controlSize(.small)
                            }
                        }

                        if attemptedEmptySelection {
                            StatusBanner(
                                style: .info,
                                title: "At Least One Modifier Required",
                                message: "MagicTrack requires a modifier key so everyday pointing and multi-finger gestures are never intercepted."
                            )
                        }

                        if isCommandAlone {
                            StatusBanner(
                                style: .warning,
                                title: "⌘ Command Alone May Conflict",
                                message: "Using Command by itself can clash with ⌘-Click in browsers, Finder, and editors. Consider adding another modifier (e.g. ⌥⌘) or using ⌥ Option."
                            )
                        }
                    }
                    .padding(6)
                }

                GroupBox("Pointer Suppression") {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle(isOn: Binding(
                            get: { model.config.engine.suppressPointerDuringZone },
                            set: { suppress in
                                model.updateConfig { $0.engine.suppressPointerDuringZone = suppress }
                            }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Suppress cursor & clicks during zone interactions")
                                    .font(.subheadline.weight(.medium))
                                Text("While your activation modifier is held and you slide, tap a zone button, or draw a gesture, pointer motion and clicks are suppressed so the active window isn't disturbed.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .toggleStyle(.switch)
                        .accessibilityLabel("Suppress pointer during zone interactions")

                        Divider()

                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "hand.raised.slash")
                                .foregroundStyle(.secondary)
                            Text("Zero interference guarantee: When your modifier is not held, MagicTrack passes every event through untouched. The pointer tap never listens to keyboard events and always fails open if Accessibility is disabled.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(6)
                }
            }
            .padding(24)
        }
    }

    private func modifierKeycap(for key: ModifierKey) -> some View {
        let isSelected = selectedModifiers.contains(key)
        return Button {
            toggleModifier(key)
        } label: {
            VStack(spacing: 4) {
                Text(key.symbol)
                    .font(.title3.weight(.semibold))
                Text(modifierName(key))
                    .font(.caption2)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.18) : Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: isSelected ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(modifierName(key)) modifier")
        .accessibilityValue(isSelected ? "Selected" : "Not selected")
        .accessibilityHint("Toggles \(modifierName(key)) in the activation modifier combination.")
    }

    private func toggleModifier(_ key: ModifierKey) {
        var nextKeys = selectedModifiers.keys
        if nextKeys.contains(key) {
            if nextKeys.count <= 1 {
                attemptedEmptySelection = true
                return
            }
            nextKeys.remove(key)
        } else {
            nextKeys.insert(key)
        }
        attemptedEmptySelection = false
        model.updateConfig { $0.activation.modifiers = ModifierCombination(nextKeys) }
    }

    private func modifierName(_ key: ModifierKey) -> String {
        switch key {
        case .option: return "Option"
        case .command: return "Command"
        case .control: return "Control"
        case .shift: return "Shift"
        case .fn: return "Fn"
        }
    }
}
