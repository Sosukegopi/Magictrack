import AppKit
import MagicTrackCore
import SwiftUI

struct MainWindowView: View {
    @ObservedObject var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveredSection: SidebarSection?

    /// Subtle, harmonized main canvas that gently contrasts with the elevated sidebar card.
    private var mainCanvasBackground: Color {
        colorScheme == .dark
            ? Color(red: 0.118, green: 0.120, blue: 0.129)
            : Color(red: 0.968, green: 0.969, blue: 0.975)
    }

    /// Elevated floating sidebar card surface enclosing the window controls and sidebar toggle.
    private var sidebarSurfaceBackground: Color {
        colorScheme == .dark
            ? Color(red: 0.152, green: 0.155, blue: 0.165)
            : Color(red: 0.996, green: 0.996, blue: 0.998)
    }

    private var sidebarBorderColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.09)
            : Color.black.opacity(0.08)
    }

    private var selectedRowFill: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.14)
            : Color.black.opacity(0.095)
    }

    private var hoveredRowFill: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.06)
            : Color.black.opacity(0.045)
    }

    var body: some View {
        HStack(spacing: 0) {
            if model.isSidebarVisible {
                floatingSidebarCard
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }

            VStack(spacing: 0) {
                if !model.isSidebarVisible {
                    collapsedTopBar
                }
                detailView
                    .frame(maxWidth: 920, maxHeight: .infinity)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, model.isSidebarVisible ? (model.isFullScreen ? 12 : 10) : 0)
            }
            .overlay(alignment: .top) {
                if model.isSidebarVisible {
                    WindowTitleBarDragArea()
                        .frame(height: 24)
                }
            }
            .frame(minWidth: 620, maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(
            Button("") {
                withAnimation(.easeInOut(duration: 0.18)) {
                    model.isSidebarVisible.toggle()
                }
            }
            .keyboardShortcut("s", modifiers: [.command, .option])
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        )
        .background(mainCanvasBackground.ignoresSafeArea())
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 860, minHeight: 580)
    }

    /// Floating rounded sidebar panel covering the top-left window controls (traffic lights)
    /// and the sidebar toggle button at top-right, sized to fit all menu items cleanly.
    /// Automatically adapts in native Full Screen when traffic lights move into the menu bar.
    private var floatingSidebarCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.isFullScreen {
                // Full-screen mode: traffic lights live in the auto-hiding menu bar, so pair
                // the brand header directly with the sidebar toggle in a single crisp row.
                // Keep WindowTitleBarDragArea strictly beside (never behind) sidebarToggleButton.
                HStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "rectangle.and.hand.point.up.left.filled")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text("MagicTrack")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.primary)
                        Spacer(minLength: 4)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(WindowTitleBarDragArea())

                    sidebarToggleButton
                }
                .frame(height: 36)
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .padding(.bottom, 10)
            } else {
                // Windowed mode: unified 52pt titlebar places traffic lights cleanly at x=19, y=19
                // (center y=26 from window top), giving 11pt symmetric padding inside this (8, 8) card.
                // The interactive sidebar toggle button is hosted in AppKit's NSTitlebarAccessoryViewController
                // directly above this 28×28 slot so hover and clicks never get swallowed by NSTitlebarContainerView.
                HStack(spacing: 0) {
                    WindowTitleBarDragArea()
                        .frame(minWidth: 74, maxWidth: .infinity, maxHeight: .infinity)
                    Color.clear
                        .frame(width: 28, height: 28)
                }
                .padding(.horizontal, 10)
                .frame(height: 36)

                // Brand header below the traffic-light row, matching the reference sidebar hierarchy.
                HStack(spacing: 8) {
                    Image(systemName: "rectangle.and.hand.point.up.left.filled")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("MagicTrack")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.top, 2)
                .padding(.bottom, 12)
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(SidebarSection.allCases) { section in
                        sidebarRow(for: section)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }

            sidebarStatusFooter
        }
        .frame(width: 222)
        .frame(maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(sidebarSurfaceBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(sidebarBorderColor, lineWidth: 1)
        )
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.28 : 0.06),
            radius: 10,
            x: 0,
            y: 2
        )
        .padding(.leading, model.isFullScreen ? 12 : 8)
        .padding(.top, model.isFullScreen ? 12 : 8)
        .padding(.bottom, model.isFullScreen ? 12 : 8)
    }

    /// Shown at the top-left when the sidebar is collapsed (beside traffic lights in windowed mode,
    /// or cleanly left-aligned in native Full Screen).
    /// `WindowTitleBarDragArea` sits strictly beside `sidebarToggleButton` so clicks are never intercepted.
    private var collapsedTopBar: some View {
        HStack(spacing: 10) {
            if !model.isFullScreen {
                WindowTitleBarDragArea()
                    .frame(width: 78, height: 52)
                // Interactive button lives in AppKit's NSTitlebarAccessoryViewController above this slot.
                Color.clear
                    .frame(width: 28, height: 28)
            } else {
                sidebarToggleButton
            }
            HStack(spacing: 0) {
                Text("MagicTrack")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(WindowTitleBarDragArea())
        }
        .padding(.horizontal, 14)
        .frame(height: model.isFullScreen ? 44 : 52)
    }

    private var sidebarToggleButton: some View {
        NativeSidebarToggleButton(
            tooltip: model.isSidebarVisible ? "Hide Sidebar (⌥⌘S)" : "Show Sidebar (⌥⌘S)",
            accessibilityTitle: model.isSidebarVisible ? "Hide Sidebar" : "Show Sidebar",
            action: {
                withAnimation(.easeInOut(duration: 0.18)) {
                    model.isSidebarVisible.toggle()
                }
            }
        )
        .frame(width: 28, height: 28)
    }

    private func sidebarRow(for section: SidebarSection) -> some View {
        let isSelected = (section == model.selectedSection)
        let isHovered = (hoveredSection == section)

        return Button {
            model.selectedSection = section
        } label: {
            HStack(spacing: 10) {
                Image(systemName: section.symbolName)
                    .font(.system(size: 14, weight: isSelected ? .medium : .regular))
                    .frame(width: 20, alignment: .center)
                    .foregroundStyle(.primary)

                Text(section.title)
                    .font(.system(size: 13.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                Spacer(minLength: 4)
                badge(for: section)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Capsule(style: .continuous)
                    .fill(isSelected ? selectedRowFill : (isHovered ? hoveredRowFill : Color.clear))
            )
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                hoveredSection = section
            } else if hoveredSection == section {
                hoveredSection = nil
            }
        }
        .accessibilityLabel(section.title)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    @ViewBuilder
    private func badge(for section: SidebarSection) -> some View {
        switch section {
        case .permissions:
            if !model.permissions.allGranted {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .accessibilityLabel("Permissions attention needed")
            }
        case .diagnostics:
            if model.isRecordingFixtures {
                Circle()
                    .fill(.red)
                    .frame(width: 8, height: 8)
                    .accessibilityLabel("Recording touch fixtures")
            }
        case .general:
            if model.configRecoveryWarning != nil {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .accessibilityLabel("Configuration recovered")
            }
        default:
            EmptyView()
        }
    }

    private var sidebarStatusFooter: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            HStack(spacing: 8) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 1) {
                    Text(statusTitle)
                        .font(.caption.weight(.medium))
                    Text(statusSubtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
            .padding(.top, 2)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("MagicTrack status: \(statusTitle). \(statusSubtitle)")
    }

    private var statusColor: Color {
        if !model.config.general.enabled {
            return .secondary
        }
        if !model.capabilities.multitouchSupported {
            return .orange
        }
        return model.isModifierSatisfied ? .green : .accentColor
    }

    private var statusTitle: String {
        if !model.config.general.enabled {
            return "Paused"
        }
        if !model.capabilities.multitouchSupported {
            return "No Trackpad"
        }
        return model.isModifierSatisfied ? "Zones Active" : "Ready"
    }

    private var statusSubtitle: String {
        if !model.config.general.enabled {
            return "Disabled in Activation"
        }
        let mods = model.config.activation.modifiers.displayString
        return mods.isEmpty ? "No modifier set" : "Hold \(mods) to activate"
    }

    @ViewBuilder
    private var detailView: some View {
        switch model.selectedSection {
        case .overview:
            OverviewView(model: model)
        case .activation:
            ActivationView(model: model)
        case .sliders:
            SlidersView(model: model)
        case .buttons:
            ButtonsView(model: model)
        case .corners:
            CornersView(model: model)
        case .gestures:
            GesturesView(model: model)
        case .permissions:
            PermissionsView(model: model)
        case .general:
            GeneralView(model: model)
        case .diagnostics:
            DiagnosticsView(model: model)
        }
    }
}

// MARK: - Shared UI Helpers

/// macOS 13-safe `.onChange` wrapper that uses the macOS 14 signature when available to avoid deprecation warnings.
extension View {
    @ViewBuilder
    func onValueChange<Value: Equatable>(of value: Value, perform action: @escaping (Value) -> Void) -> some View {
        if #available(macOS 14.0, *) {
            self.onChange(of: value) { _, newValue in
                action(newValue)
            }
        } else {
            self.onChange(of: value, perform: action)
        }
    }
}

/// Transparent AppKit titlebar drag handle:
/// - In native Full Screen, dragging down (or double-clicking) exits Full Screen back to the original window size.
/// - In windowed mode, dragging moves (or un-tiles) the window via `performDrag(with:)`, and double-clicking zooms.
private struct WindowTitleBarDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> TitleBarDragNSView {
        TitleBarDragNSView()
    }

    func updateNSView(_ nsView: TitleBarDragNSView, context: Context) {}

    final class TitleBarDragNSView: NSView {
        private var dragStartLocation: NSPoint?
        private var triggeredFullScreenExit = false

        override var mouseDownCanMoveWindow: Bool { false }

        override func mouseDown(with event: NSEvent) {
            dragStartLocation = event.locationInWindow
            triggeredFullScreenExit = false

            if event.clickCount == 2, let window {
                if window.styleMask.contains(.fullScreen) {
                    window.toggleFullScreen(nil)
                } else {
                    window.performZoom(nil)
                }
            }
        }

        override func mouseDragged(with event: NSEvent) {
            guard let window else { return }

            if window.styleMask.contains(.fullScreen) {
                guard !triggeredFullScreenExit, let start = dragStartLocation else { return }
                let dx = event.locationInWindow.x - start.x
                let dy = event.locationInWindow.y - start.y
                if hypot(dx, dy) >= 8 {
                    triggeredFullScreenExit = true
                    window.toggleFullScreen(nil)
                }
            } else {
                window.performDrag(with: event)
            }
        }

        override func mouseUp(with event: NSEvent) {
            dragStartLocation = nil
            triggeredFullScreenExit = false
        }
    }
}

/// Native AppKit `NSButton` wrapper used in Full Screen mode (when `NSTitlebarContainerView`
/// moves to the auto-hiding menu bar and the in-card header is directly interactive).
private struct NativeSidebarToggleButton: NSViewRepresentable {
    let tooltip: String
    let accessibilityTitle: String
    let action: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(action: action)
    }

    func makeNSView(context: Context) -> SidebarToggleNSButton {
        let button = SidebarToggleNSButton(frame: NSRect(x: 0, y: 0, width: 28, height: 28))
        button.target = context.coordinator
        button.action = #selector(Coordinator.handleClick)
        button.toolTip = tooltip
        button.setAccessibilityLabel(accessibilityTitle)
        return button
    }

    func updateNSView(_ nsView: SidebarToggleNSButton, context: Context) {
        context.coordinator.action = action
        nsView.toolTip = tooltip
        nsView.setAccessibilityLabel(accessibilityTitle)
    }

    final class Coordinator: NSObject {
        var action: () -> Void

        init(action: @escaping () -> Void) {
            self.action = action
        }

        @objc func handleClick() {
            action()
        }
    }
}

/// Shared native AppKit `NSButton` for the sidebar toggle (hosted in `NSTitlebarAccessoryViewController`
/// in windowed mode and directly inside `MainWindowView` in Full Screen).
final class SidebarToggleNSButton: NSButton {
    private var isHovered = false
    private var hoverTrackingArea: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        title = ""
        setButtonType(.momentaryChange)
        wantsLayer = true
        layer?.cornerRadius = 7
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    func resetHoverState() {
        if isHovered {
            isHovered = false
            needsDisplay = true
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            resetHoverState()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = hoverTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area

        if let window {
            let local = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            let inside = bounds.contains(local) && !isHiddenOrHasHiddenAncestor
            if inside != isHovered {
                isHovered = inside
                needsDisplay = true
            }
        }
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        isHovered = false
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        if isHighlighted {
            NSColor.labelColor.withAlphaComponent(0.12).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
        } else if isHovered {
            NSColor.labelColor.withAlphaComponent(0.06).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
        }

        // Crisp minimalist rounded-square sidebar icon with left vertical divider.
        let iconW: CGFloat = 15.5
        let iconH: CGFloat = 12.5
        let rect = NSRect(
            x: (bounds.width - iconW) * 0.5,
            y: (bounds.height - iconH) * 0.5,
            width: iconW,
            height: iconH
        )

        NSColor.labelColor.setStroke()
        let outline = NSBezierPath(roundedRect: rect, xRadius: 3.0, yRadius: 3.0)
        outline.lineWidth = 1.35
        outline.stroke()

        let dividerX = rect.minX + rect.width * 0.34
        let divider = NSBezierPath()
        divider.move(to: NSPoint(x: dividerX, y: rect.minY))
        divider.line(to: NSPoint(x: dividerX, y: rect.maxY))
        divider.lineWidth = 1.25
        divider.stroke()
    }
}

struct SectionPageHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.title2.weight(.semibold))
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct StatusBanner: View {
    enum Style {
        case warning
        case info
        case error

        var color: Color {
            switch self {
            case .warning: return .orange
            case .info: return .accentColor
            case .error: return .red
            }
        }

        var icon: String {
            switch self {
            case .warning: return "exclamationmark.triangle.fill"
            case .info: return "info.circle.fill"
            case .error: return "xmark.octagon.fill"
            }
        }
    }

    let style: Style
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: style.icon)
                .font(.title3)
                .foregroundStyle(style.color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .controlSize(.small)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(style.color.opacity(0.1))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(style.color.opacity(0.3), lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
    }
}
