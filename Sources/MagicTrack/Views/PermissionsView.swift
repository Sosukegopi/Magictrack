import AppKit
import SwiftUI

struct PermissionsView: View {
    @ObservedObject var model: AppModel
    @State private var refreshTimer: Timer?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top) {
                    SectionPageHeader(
                        title: "Permissions",
                        subtitle: "MagicTrack uses macOS privacy permissions only for window management, media/system actions, and optional pointer suppression."
                    )
                    Button {
                        model.refreshPermissionsAndCapabilities()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .controlSize(.regular)
                    .accessibilityHint("Re-checks Accessibility and Post-Event Access status.")
                }

                // Accessibility
                permissionCard(
                    title: "Accessibility",
                    symbol: "accessibility",
                    granted: model.permissions.accessibilityTrusted,
                    explanation: "Required to snap, center, maximize, or move windows via Accessibility APIs, and to suppress trackpad pointer movement while holding your activation modifier.",
                    primaryButtonTitle: "Request Accessibility",
                    primaryAction: { model.requestAccessibilityPermission() },
                    settingsURLString: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
                )

                // Post-Event Access
                permissionCard(
                    title: "Post-Event Access",
                    symbol: "keyboard.badge.ellipsis",
                    granted: model.permissions.postEventAccessGranted,
                    explanation: "Required to send synthetic media keys (play/pause, volume, scrub) and system shortcuts (screenshots, Spotlight). On macOS, this is granted by enabling MagicTrack under Privacy & Security → Accessibility.",
                    primaryButtonTitle: "Request Post-Event Access",
                    primaryAction: { model.requestPostEventAccess() },
                    settingsURLString: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
                )

                if !model.permissions.allGranted {
                    StatusBanner(
                        style: .info,
                        title: "Already enabled in System Settings?",
                        message: "When an ad-hoc signed build is updated, macOS keeps the old toggle pointing to the previous binary. In System Settings → Privacy & Security → Accessibility, select MagicTrack, click '−' to remove the stale entry, re-add /Applications/MagicTrack.app with '+', then quit and reopen MagicTrack."
                    )
                }

                // Privacy & Security Note
                GroupBox("How MagicTrack Protects Your Privacy") {
                    VStack(alignment: .leading, spacing: 8) {
                        privacyBullet(
                            icon: "lock.fill",
                            text: "Zero keyboard event tap: MagicTrack never intercepts or logs keystrokes. Modifier keys are read by polling session flags only."
                        )
                        privacyBullet(
                            icon: "wifi.slash",
                            text: "100% offline: MagicTrack contains no networking code and never phones home."
                        )
                        privacyBullet(
                            icon: "hand.raised.fill",
                            text: "Fail-open safety: If Accessibility is revoked or disabled, pointer suppression automatically turns off and all trackpad input passes through normally."
                        )
                    }
                    .padding(6)
                }
            }
            .padding(24)
        }
        .onAppear {
            model.refreshPermissionsAndCapabilities()
            refreshTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { _ in
                Task { @MainActor in
                    if !model.permissions.allGranted {
                        model.refreshPermissionsOnly()
                    }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshPermissionsOnly()
        }
        .onDisappear {
            refreshTimer?.invalidate()
            refreshTimer = nil
        }
    }

    private func permissionCard(
        title: String,
        symbol: String,
        granted: Bool,
        explanation: String,
        primaryButtonTitle: String,
        primaryAction: @escaping () -> Void,
        settingsURLString: String
    ) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: symbol)
                        .font(.title2)
                        .foregroundStyle(granted ? .green : .orange)
                        .frame(width: 28)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.headline)
                        Text(granted ? "Granted" : "Not Granted")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(granted ? .green : .orange)
                    }

                    Spacer()

                    statusPill(granted: granted)
                }

                Text(explanation)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if !granted {
                    HStack(spacing: 10) {
                        Button(primaryButtonTitle, action: primaryAction)
                            .buttonStyle(.borderedProminent)

                        Button("Open System Settings") {
                            if let url = URL(string: settingsURLString) {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }
            }
            .padding(6)
        }
        .accessibilityElement(children: .contain)
    }

    private func statusPill(granted: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            Text(granted ? "Active" : "Action Needed")
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(granted ? .green : .orange)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(
            Capsule()
                .fill((granted ? Color.green : Color.orange).opacity(0.14))
        )
    }

    private func privacyBullet(icon: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 16)
                .padding(.top, 2)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
