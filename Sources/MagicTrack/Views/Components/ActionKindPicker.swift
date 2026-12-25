import AppKit
import MagicTrackCore
import SwiftUI
import UniformTypeIdentifiers

/// Reusable closed-set `ActionKind` editor used across Buttons, Corners, and Gestures.
///
/// Supports ONLY the six spec-approved kinds: None, Media Key, Launch/Focus App,
/// Run Shortcut, Window Action, and System Action.
struct ActionKindPicker: View {
    let label: String
    @Binding var selection: ActionKind
    @ObservedObject var model: AppModel
    var showDNDTip: Bool = true

    @State private var bundleIdDraft: String = ""
    @State private var shortcutDraft: String = ""

    private var selectedKind: ActionKind.Kind {
        selection.kind
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                if !label.isEmpty {
                    Text(label)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(width: 92, alignment: .leading)
                }

                Picker("Action Category", selection: kindBinding) {
                    Text("None").tag(ActionKind.Kind.none)
                    Text("Media Key").tag(ActionKind.Kind.mediaKey)
                    Text("Launch / Focus App").tag(ActionKind.Kind.launchApp)
                    Text("Run Shortcut").tag(ActionKind.Kind.runShortcut)
                    Text("Window Action").tag(ActionKind.Kind.windowAction)
                    Text("System Action").tag(ActionKind.Kind.systemAction)
                }
                .labelsHidden()
                .frame(minWidth: 120, idealWidth: 145, maxWidth: 165)
                .accessibilityLabel(label.isEmpty ? "Action category" : "\(label) action category")

                secondaryControl
            }

            if showDNDTip && (selectedKind == .systemAction || selectedKind == .runShortcut) {
                HStack(spacing: 6) {
                    Image(systemName: "moon.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("Tip: For Do Not Disturb / Focus, create a \"Set Focus\" shortcut in Shortcuts.app and select it under Run Shortcut.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.leading, label.isEmpty ? 0 : 102)
            }
        }
        .onAppear {
            syncDrafts(from: selection)
        }
        .onValueChange(of: selection) { updated in
            syncDrafts(from: updated)
        }
    }

    private var kindBinding: Binding<ActionKind.Kind> {
        Binding(
            get: { selection.kind },
            set: { newKind in
                guard newKind != selection.kind else { return }
                switch newKind {
                case .none:
                    selection = .none
                case .mediaKey:
                    selection = .mediaKey(.playPause)
                case .launchApp:
                    let fallback = ActionKind.isValidBundleId(bundleIdDraft) ? bundleIdDraft : "com.apple.Finder"
                    bundleIdDraft = fallback
                    selection = .launchApp(bundleId: fallback)
                case .runShortcut:
                    let candidate = model.availableShortcuts.first
                        ?? (ActionKind.isValidShortcutName(shortcutDraft) ? shortcutDraft : "Set Focus")
                    shortcutDraft = candidate
                    selection = .runShortcut(name: candidate)
                case .windowAction:
                    selection = .windowAction(.snapLeft)
                case .systemAction:
                    selection = .systemAction(.missionControl)
                }
            }
        )
    }

    @ViewBuilder
    private var secondaryControl: some View {
        switch selection {
        case .none:
            EmptyView()

        case .mediaKey(let key):
            Picker("Media Key", selection: Binding(
                get: { key },
                set: { selection = .mediaKey($0) }
            )) {
                ForEach(MediaKeyAction.allCases, id: \.self) { mediaKey in
                    Text(mediaKey.displayName).tag(mediaKey)
                }
            }
            .labelsHidden()
            .frame(minWidth: 125, idealWidth: 155, maxWidth: 190)
            .accessibilityLabel("Media key choice")

        case .windowAction(let action):
            Picker("Window Action", selection: Binding(
                get: { action },
                set: { selection = .windowAction($0) }
            )) {
                ForEach(WindowAction.allCases, id: \.self) { item in
                    Text(item.displayName).tag(item)
                }
            }
            .labelsHidden()
            .frame(minWidth: 125, idealWidth: 155, maxWidth: 190)
            .accessibilityLabel("Window action choice")

        case .systemAction(let action):
            Picker("System Action", selection: Binding(
                get: { action },
                set: { selection = .systemAction($0) }
            )) {
                ForEach(SystemAction.allCases, id: \.self) { item in
                    Text(item.displayName).tag(item)
                }
            }
            .labelsHidden()
            .frame(minWidth: 125, idealWidth: 155, maxWidth: 190)
            .accessibilityLabel("System action choice")

        case .launchApp:
            launchAppControl

        case .runShortcut:
            shortcutControl
        }
    }

    private var launchAppControl: some View {
        let isValid = ActionKind.isValidBundleId(bundleIdDraft)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                TextField("com.apple.Safari", text: $bundleIdDraft)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                    .frame(minWidth: 120, maxWidth: 195)
                    .accessibilityLabel("Application bundle identifier")
                    .accessibilityHint("Enter a reverse-DNS bundle identifier like com.apple.Safari or choose an application.")
                    .onValueChange(of: bundleIdDraft) { value in
                        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                        if ActionKind.isValidBundleId(trimmed) {
                            selection = .launchApp(bundleId: trimmed)
                        }
                    }

                Image(systemName: isValid ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(isValid ? .green : .red)
                    .help(isValid ? "Valid bundle identifier" : "Bundle ID must look like com.example.App (ASCII letters, digits, hyphens, dots).")
                    .accessibilityLabel(isValid ? "Valid bundle ID" : "Invalid bundle ID")

                Button("Choose…") {
                    chooseApplication()
                }
                .controlSize(.small)
                .fixedSize()
                .accessibilityHint("Opens a dialog to select a .app bundle and fill its bundle identifier.")
            }

            if !isValid {
                Text("Enter a valid bundle ID (e.g. com.apple.Safari)")
                    .font(.caption2)
                    .foregroundStyle(.red)
            }
        }
    }

    private var shortcutControl: some View {
        let shortcuts = model.availableShortcuts
        let isValid = ActionKind.isValidShortcutName(shortcutDraft)

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if !shortcuts.isEmpty {
                    let pickerSelection = Binding<String>(
                        get: {
                            if shortcuts.contains(shortcutDraft) {
                                return shortcutDraft
                            }
                            return shortcuts.first ?? shortcutDraft
                        },
                        set: { chosen in
                            shortcutDraft = chosen
                            if ActionKind.isValidShortcutName(chosen) {
                                selection = .runShortcut(name: chosen)
                            }
                        }
                    )
                    Picker("Shortcut", selection: pickerSelection) {
                        ForEach(shortcuts, id: \.self) { name in
                            Text(name).tag(name)
                        }
                        if !shortcuts.contains(shortcutDraft) && !shortcutDraft.isEmpty {
                            Text("\(shortcutDraft) (not found)").tag(shortcutDraft)
                        }
                    }
                    .labelsHidden()
                    .frame(minWidth: 120, idealWidth: 155, maxWidth: 195)
                    .accessibilityLabel("Shortcuts.app shortcut")
                } else {
                    TextField("Shortcut name", text: $shortcutDraft)
                        .textFieldStyle(.roundedBorder)
                        .frame(minWidth: 120, maxWidth: 185)
                        .accessibilityLabel("Shortcut name")
                        .onValueChange(of: shortcutDraft) { value in
                            if ActionKind.isValidShortcutName(value) {
                                selection = .runShortcut(name: value)
                            }
                        }
                }

                Button {
                    model.refreshShortcuts()
                } label: {
                    if model.isRefreshingShortcuts {
                        ProgressView()
                            .controlSize(.small)
                            .frame(width: 14, height: 14)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .controlSize(.small)
                .disabled(model.isRefreshingShortcuts || !model.capabilities.shortcutsSupported)
                .help("Refresh Shortcuts list from Shortcuts.app")
                .accessibilityLabel("Refresh Shortcuts list")
            }

            if !isValid {
                Text("Shortcut name cannot be empty, start with '-', or contain control characters.")
                    .font(.caption2)
                    .foregroundStyle(.red)
            } else if shortcuts.isEmpty {
                Text(model.capabilities.shortcutsSupported
                     ? "No shortcuts found. Create one in Shortcuts.app and click refresh."
                     : "Shortcuts runner is unavailable on this Mac.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func syncDrafts(from action: ActionKind) {
        switch action {
        case .launchApp(let bundleId):
            if bundleIdDraft != bundleId {
                bundleIdDraft = bundleId
            }
        case .runShortcut(let name):
            if shortcutDraft != name {
                shortcutDraft = name
            }
        default:
            break
        }
    }

    private func chooseApplication() {
        let panel = NSOpenPanel()
        panel.title = "Choose Application"
        panel.prompt = "Select"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)

        if panel.runModal() == .OK, let url = panel.url {
            if let identifier = Bundle(url: url)?.bundleIdentifier,
               ActionKind.isValidBundleId(identifier)
            {
                bundleIdDraft = identifier
                selection = .launchApp(bundleId: identifier)
            }
        }
    }
}
