import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct DiagnosticsView: View {
    @ObservedObject var model: AppModel

    private static let timeFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm:ss"
        return fmt
    }()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top) {
                    SectionPageHeader(
                        title: "Diagnostics",
                        subtitle: "Adapter availability, opt-in fixture recording, and recent in-memory engine events."
                    )
                    Button {
                        model.refreshPermissionsAndCapabilities()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                }

                // Adapter Capabilities Matrix
                GroupBox("Adapter Capabilities") {
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 12),
                            GridItem(.flexible(), spacing: 12),
                        ],
                        spacing: 10
                    ) {
                        capabilityRow("Multitouch Hardware", supported: model.capabilities.multitouchSupported)
                        capabilityRow("Built-in Brightness", supported: model.capabilities.brightnessSupported)
                        capabilityRow(
                            "External DDC Brightness",
                            supported: model.capabilities.externalDDCSupported,
                            detail: model.capabilities.externalDDCSupported ? "\(model.capabilities.externalDisplayCount) display(s)" : nil
                        )
                        capabilityRow("System Volume", supported: model.capabilities.volumeSupported)
                        capabilityRow("Keyboard Backlight", supported: model.capabilities.keyboardBacklightSupported)
                        capabilityRow("Media Key Synthesis", supported: model.capabilities.mediaKeysSupported)
                        capabilityRow("Pointer Event Tap", supported: model.capabilities.pointerSuppressionSupported)
                        capabilityRow("Accessibility Trust", supported: model.permissions.accessibilityTrusted)
                        capabilityRow("Post-Event Access", supported: model.permissions.postEventAccessGranted)
                        capabilityRow("Shortcuts Runner", supported: model.capabilities.shortcutsSupported)
                        capabilityRow("Window Manager", supported: model.capabilities.windowManagerSupported)
                        capabilityRow("App Launcher", supported: model.capabilities.appLauncherSupported)
                    }
                    .padding(6)
                }

                // Opt-in Touch Fixture Recorder
                GroupBox("Opt-In Touch Fixture Recording") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Record Touch Fixtures")
                                    .font(.subheadline.weight(.medium))
                                Text("Explicitly capture raw touch frames to a JSON file you choose for replay tests. Touch coordinates are never logged or saved unless you start recording here.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()

                            if model.isRecordingFixtures {
                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(.red)
                                        .frame(width: 8, height: 8)
                                    Text("\(model.recordedFixtureFrames) frames")
                                        .font(.callout.monospacedDigit().weight(.medium))
                                    Button("Stop Recording") {
                                        model.stopFixtureRecording()
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(.red)
                                }
                            } else {
                                Button("Record Touch Fixtures…") {
                                    promptAndStartFixtureRecording()
                                }
                                .disabled(!model.capabilities.multitouchSupported)
                                .accessibilityHint("Opens a save dialog to choose a JSON file path and start recording touch frames.")
                            }
                        }

                        if let err = model.fixtureRecordingError {
                            Text(err)
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }
                    .padding(6)
                }

                // Recent Engine Events (in-memory ring buffer, no touch coordinates)
                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Recent Engine Events (In-Memory, Last 30)")
                                .font(.headline)
                            Spacer()
                            Button("Clear") {
                                model.clearDiagnostics()
                            }
                            .controlSize(.small)
                            .disabled(model.recentEvents.isEmpty)
                        }

                        if model.recentEvents.isEmpty {
                            Text("No events recorded yet during this session.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 8)
                        } else {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(model.recentEvents) { event in
                                    HStack(spacing: 10) {
                                        Text(Self.timeFormatter.string(from: event.timestamp))
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                            .frame(width: 62, alignment: .leading)

                                        Text(event.category)
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(
                                                Capsule()
                                                    .fill(Color.primary.opacity(0.08))
                                            )
                                            .frame(width: 82, alignment: .leading)

                                        Text(event.summary)
                                            .font(.caption)
                                            .lineLimit(1)

                                        Spacer()
                                    }
                                }
                            }
                        }
                    }
                    .padding(6)
                }
            }
            .padding(24)
        }
    }

    private func capabilityRow(_ title: String, supported: Bool, detail: String? = nil) -> some View {
        HStack(spacing: 8) {
            Image(systemName: supported ? "checkmark.circle.fill" : "minus.circle.fill")
                .foregroundStyle(supported ? .green : .secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.subheadline)
                if let detail {
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(supported ? "Supported" : "Unavailable")
                .font(.caption2.weight(.medium))
                .foregroundStyle(supported ? .green : .secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.03))
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title): \(supported ? "Supported" : "Unavailable")")
    }

    private func promptAndStartFixtureRecording() {
        let panel = NSSavePanel()
        panel.title = "Save Touch Fixture Recording"
        panel.prompt = "Start Recording"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true

        let stamp = DateFormatter()
        stamp.dateFormat = "yyyyMMdd-HHmmss"
        panel.nameFieldStringValue = "touch-fixture-\(stamp.string(from: Date())).json"

        if panel.runModal() == .OK, let url = panel.url {
            model.startFixtureRecording(to: url)
        }
    }
}
