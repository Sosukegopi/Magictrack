import MagicTrackCore
import SwiftUI

struct OverviewView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top) {
                    SectionPageHeader(
                        title: "Trackpad Overview",
                        subtitle: "Live touch visualization and interactive zone boundaries. Drag divider handles to resize zones."
                    )
                    activationPill
                }

                statusBanners

                TrackpadMapView(model: model)

                geometrySummaryBar
            }
            .padding(24)
        }
    }

    @ViewBuilder
    private var statusBanners: some View {
        if !model.capabilities.multitouchSupported {
            StatusBanner(
                style: .warning,
                title: "Multitouch Trackpad Unavailable",
                message: "MagicTrack could not attach to a built-in or Magic Trackpad via MultitouchSupport. Connect a supported trackpad and relaunch if needed."
            )
        }

        if !model.permissions.allGranted {
            StatusBanner(
                style: .warning,
                title: "Permissions Needed",
                message: missingPermissionsMessage,
                actionTitle: "Open Permissions"
            ) {
                model.selectedSection = .permissions
            }
        }

        if !model.config.general.enabled {
            StatusBanner(
                style: .info,
                title: "MagicTrack is Paused",
                message: "All trackpad input passes through untouched while MagicTrack is disabled.",
                actionTitle: "Enable"
            ) {
                model.updateConfig { $0.general.enabled = true }
            }
        }

        if let warning = model.configRecoveryWarning {
            StatusBanner(
                style: .warning,
                title: "Recovered Default Configuration",
                message: warning,
                actionTitle: "Dismiss"
            ) {
                model.dismissRecoveryWarning()
            }
        }
    }

    private var missingPermissionsMessage: String {
        var missing: [String] = []
        if !model.permissions.accessibilityTrusted { missing.append("Accessibility") }
        if !model.permissions.postEventAccessGranted { missing.append("Post-Event Access") }
        return "Grant \(missing.joined(separator: " and ")) so window actions, media keys, and pointer suppression work."
    }

    private var activationPill: some View {
        let required = model.config.activation.modifiers.displayString
        let active = model.isModifierSatisfied
        return HStack(spacing: 6) {
            Circle()
                .fill(active ? Color.green : Color.secondary.opacity(0.5))
                .frame(width: 8, height: 8)
            Text(active ? "Modifier Held (\(required))" : "Hold \(required.isEmpty ? "Modifier" : required)")
                .font(.caption.weight(.medium))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            Capsule()
                .fill(active ? Color.green.opacity(0.14) : Color.primary.opacity(0.06))
        )
        .overlay(
            Capsule()
                .strokeBorder(active ? Color.green.opacity(0.4) : Color.primary.opacity(0.1), lineWidth: 1)
        )
        .accessibilityLabel(active ? "Activation modifier held" : "Hold \(required) to activate trackpad zones")
    }

    private var geometrySummaryBar: some View {
        let zones = model.config.zones
        return GroupBox {
            HStack(spacing: 16) {
                metric("Left Strip", value: percent(zones.leftEdgeWidth))
                Divider().frame(height: 24)
                metric("Right Strip", value: percent(zones.rightEdgeWidth))
                Divider().frame(height: 24)
                metric("Top Row", value: percent(zones.topRowHeight))
                Divider().frame(height: 24)
                metric("Bottom Corners", value: percent(zones.bottomCornerHeight))
                Divider().frame(height: 24)
                metric("Top Buttons", value: "\(zones.buttonCount)")
                Spacer()
                Button("Reset Layout") {
                    model.updateConfig { cfg in
                        let defaults = ZoneGeometryConfig()
                        cfg.zones.leftEdgeWidth = defaults.leftEdgeWidth
                        cfg.zones.rightEdgeWidth = defaults.rightEdgeWidth
                        cfg.zones.topRowHeight = defaults.topRowHeight
                        cfg.zones.bottomCornerHeight = defaults.bottomCornerHeight
                    }
                }
                .controlSize(.small)
                .accessibilityHint("Restores default edge widths and corner heights.")
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
        }
    }

    private func metric(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.callout.monospacedDigit().weight(.medium))
        }
    }

    private func percent(_ fraction: Double) -> String {
        "\(Int((fraction * 100).rounded()))%"
    }
}

// MARK: - Interactive Trackpad Map

/// Renders the normalized trackpad layout with y=1 at the visual TOP and y=0 at the visual BOTTOM,
/// live contact dots with pressure rings & finger IDs, and draggable zone divider handles.
struct TrackpadMapView: View {
    @ObservedObject var model: AppModel
    @State private var activeHandle: DragHandle?

    private enum DragHandle {
        case leftEdge
        case rightEdge
        case topRow
        case bottomCorner
    }

    private let maxCombinedSafe: Double = 0.78

    var body: some View {
        let zones = model.config.zones
        let buttons = activeButtons

        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { proxy in
                let size = proxy.size
                let leftX = CGFloat(zones.leftEdgeWidth) * size.width
                let rightX = CGFloat(1.0 - zones.rightEdgeWidth) * size.width
                let topY = CGFloat(zones.topRowHeight) * size.height
                let bottomY = CGFloat(1.0 - zones.bottomCornerHeight) * size.height

                ZStack(alignment: .topLeading) {
                    // Trackpad surface frame
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor))
                        .shadow(color: .black.opacity(0.08), radius: 8, y: 2)

                    // Zone fills & labels (explicit full frame BEFORE clipShape so .offset() children are never cropped!)
                    zonesOverlay(
                        size: size,
                        leftX: leftX,
                        rightX: rightX,
                        topY: topY,
                        bottomY: bottomY,
                        buttons: buttons
                    )
                    .frame(width: size.width, height: size.height, alignment: .topLeading)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                    // Outer border
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(
                            model.isModifierSatisfied ? Color.accentColor.opacity(0.8) : Color.primary.opacity(0.18),
                            lineWidth: model.isModifierSatisfied ? 2 : 1.5
                        )

                    // Interactive resize handles
                    leftHandle(x: leftX, height: size.height, width: size.width)
                    rightHandle(x: rightX, height: size.height, width: size.width)
                    topHandle(y: topY, width: size.width, height: size.height)
                    bottomHandle(y: bottomY, width: size.width, height: size.height)

                    // Live multitouch dots rendered in an isolated single-Canvas leaf view (zero parent re-renders).
                    LiveTouchesCanvasView(liveTouchState: model.liveTouchState)
                        .frame(width: size.width, height: size.height)
                }
            }
            .aspectRatio(1.5, contentMode: .fit)
            .frame(maxWidth: 740, minHeight: 280, maxHeight: 380)
            .frame(maxWidth: .infinity, alignment: .center)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Interactive trackpad zone map")

            HStack {
                Text("Top of trackpad (nearest keyboard)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                LiveTouchCountLabel(liveTouchState: model.liveTouchState)
            }
        }
    }

    private var activeButtons: [TopButtonConfig] {
        (0..<model.config.zones.buttonCount).map { idx in
            model.config.topButton(at: idx) ?? TopButtonConfig(id: idx, label: "Btn \(idx + 1)", primaryAction: .none)
        }
    }

    private func zonesOverlay(
        size: CGSize,
        leftX: CGFloat,
        rightX: CGFloat,
        topY: CGFloat,
        bottomY: CGFloat,
        buttons: [TopButtonConfig]
    ) -> some View {
        let centerWidth = max(rightX - leftX, 1)
        let middleHeight = max(bottomY - topY, 1)
        let rightWidth = max(size.width - rightX, 1)
        let bottomHeight = max(size.height - bottomY, 1)

        return ZStack(alignment: .topLeading) {
            Color.clear
                .frame(width: size.width, height: size.height)

            // Center gesture pad (matches ZoneLayout.centerRect: extends all the way to bottom edge between BL and BR)
            zoneBox(
                title: "Center Gesture Pad",
                subtitle: model.config.gestures.enabled ? "1-finger draw" : "Disabled",
                tint: .purple,
                isActive: model.activeZone == .center
            )
            .frame(width: centerWidth, height: max(size.height - topY, 1))
            .offset(x: leftX, y: topY)

            // Left edge strip
            zoneBox(
                title: leftX >= 52 ? "Brightness" : "☀︎",
                subtitle: leftX >= 52 ? (model.capabilities.keyboardBacklightSupported ? "1F / 2F" : "1F Slide") : "",
                tint: .yellow,
                isActive: model.activeZone == .leftEdge,
                compact: true
            )
            .frame(width: max(leftX, 1), height: middleHeight)
            .offset(x: 0, y: topY)

            // Right edge strip
            zoneBox(
                title: rightWidth >= 52 ? "Volume" : "♪",
                subtitle: rightWidth >= 52 ? "1F / 2F" : "",
                tint: .blue,
                isActive: model.activeZone == .rightEdge,
                compact: true
            )
            .frame(width: rightWidth, height: middleHeight)
            .offset(x: rightX, y: topY)

            // Top buttons row
            let btnWidth = centerWidth / CGFloat(max(buttons.count, 1))
            ForEach(Array(buttons.enumerated()), id: \.element.id) { idx, btn in
                let displayLabel = btn.label.isEmpty ? "Button \(idx + 1)" : btn.label
                zoneBox(
                    title: displayLabel,
                    subtitle: btn.primaryAction == .none ? "None" : btn.primaryAction.displayName,
                    tint: .teal,
                    isActive: model.activeZone == .topButton(idx),
                    compact: true
                )
                .frame(width: btnWidth, height: max(topY, 1))
                .offset(x: leftX + CGFloat(idx) * btnWidth, y: 0)
            }

            // 4 Corners
            cornerBox(.topLeft, width: leftX, height: topY)
                .offset(x: 0, y: 0)
            cornerBox(.topRight, width: rightWidth, height: topY)
                .offset(x: rightX, y: 0)
            cornerBox(.bottomLeft, width: leftX, height: bottomHeight)
                .offset(x: 0, y: bottomY)
            cornerBox(.bottomRight, width: rightWidth, height: bottomHeight)
                .offset(x: rightX, y: bottomY)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    private func cornerBox(_ position: CornerPosition, width: CGFloat, height: CGFloat) -> some View {
        let action = model.config.corners[position]
        let showText = width >= 34 && height >= 26
        let showSubtitle = width >= 54 && height >= 40
        return zoneBox(
            title: showText ? shortCornerTitle(position) : "",
            subtitle: showSubtitle ? (action == .none ? "None" : action.displayName) : "",
            tint: .orange,
            isActive: model.activeZone == .corner(position),
            compact: true
        )
        .frame(width: max(width, 1), height: max(height, 1))
    }

    private func shortCornerTitle(_ position: CornerPosition) -> String {
        switch position {
        case .topLeft: return "TL"
        case .topRight: return "TR"
        case .bottomLeft: return "BL"
        case .bottomRight: return "BR"
        }
    }

    private func zoneBox(
        title: String,
        subtitle: String,
        tint: Color,
        isActive: Bool,
        compact: Bool = false
    ) -> some View {
        ZStack {
            Rectangle()
                .fill(tint.opacity(isActive ? 0.28 : 0.09))
            Rectangle()
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75)
            if !title.isEmpty || !subtitle.isEmpty {
                VStack(spacing: 2) {
                    if !title.isEmpty {
                        Text(title)
                            .font(compact ? .caption2.weight(.semibold) : .subheadline.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)
                    }
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)
                    }
                }
                .padding(3)
            }
        }
        .clipped()
    }

    // MARK: - Drag Handles

    private func leftHandle(x: CGFloat, height: CGFloat, width: CGFloat) -> some View {
        let isDragging = activeHandle == .leftEdge
        return verticalDividerHandle(isDragging: isDragging)
            .frame(width: 16, height: height)
            .position(x: x, y: height / 2)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        activeHandle = .leftEdge
                        let fraction = Double(value.location.x / max(width, 1))
                        let maxAllowed = min(ZoneGeometryConfig.edgeWidthRange.upperBound, maxCombinedSafe - model.config.zones.rightEdgeWidth)
                        let clamped = min(max(fraction, ZoneGeometryConfig.edgeWidthRange.lowerBound), maxAllowed)
                        model.updateConfig({ $0.zones.leftEdgeWidth = roundedFraction(clamped) }, debounceSave: true)
                    }
                    .onEnded { _ in activeHandle = nil }
            )
            .accessibilityLabel("Left edge strip width handle")
            .accessibilityValue("\(Int((model.config.zones.leftEdgeWidth * 100).rounded())) percent")
            .accessibilityHint("Drag horizontally to resize the left edge strip.")
    }

    private func rightHandle(x: CGFloat, height: CGFloat, width: CGFloat) -> some View {
        let isDragging = activeHandle == .rightEdge
        return verticalDividerHandle(isDragging: isDragging)
            .frame(width: 16, height: height)
            .position(x: x, y: height / 2)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        activeHandle = .rightEdge
                        let fraction = Double(1.0 - (value.location.x / max(width, 1)))
                        let maxAllowed = min(ZoneGeometryConfig.edgeWidthRange.upperBound, maxCombinedSafe - model.config.zones.leftEdgeWidth)
                        let clamped = min(max(fraction, ZoneGeometryConfig.edgeWidthRange.lowerBound), maxAllowed)
                        model.updateConfig({ $0.zones.rightEdgeWidth = roundedFraction(clamped) }, debounceSave: true)
                    }
                    .onEnded { _ in activeHandle = nil }
            )
            .accessibilityLabel("Right edge strip width handle")
            .accessibilityValue("\(Int((model.config.zones.rightEdgeWidth * 100).rounded())) percent")
            .accessibilityHint("Drag horizontally to resize the right edge strip.")
    }

    private func topHandle(y: CGFloat, width: CGFloat, height: CGFloat) -> some View {
        let isDragging = activeHandle == .topRow
        return horizontalDividerHandle(isDragging: isDragging)
            .frame(width: width, height: 16)
            .position(x: width / 2, y: y)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        activeHandle = .topRow
                        let fraction = Double(value.location.y / max(height, 1))
                        let maxAllowed = min(ZoneGeometryConfig.rowHeightRange.upperBound, maxCombinedSafe - model.config.zones.bottomCornerHeight)
                        let clamped = min(max(fraction, ZoneGeometryConfig.rowHeightRange.lowerBound), maxAllowed)
                        model.updateConfig({ $0.zones.topRowHeight = roundedFraction(clamped) }, debounceSave: true)
                    }
                    .onEnded { _ in activeHandle = nil }
            )
            .accessibilityLabel("Top button row height handle")
            .accessibilityValue("\(Int((model.config.zones.topRowHeight * 100).rounded())) percent")
            .accessibilityHint("Drag vertically to resize the top button row.")
    }

    private func bottomHandle(y: CGFloat, width: CGFloat, height: CGFloat) -> some View {
        let isDragging = activeHandle == .bottomCorner
        return horizontalDividerHandle(isDragging: isDragging)
            .frame(width: width, height: 16)
            .position(x: width / 2, y: y)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        activeHandle = .bottomCorner
                        let fraction = Double(1.0 - (value.location.y / max(height, 1)))
                        let maxAllowed = min(ZoneGeometryConfig.rowHeightRange.upperBound, maxCombinedSafe - model.config.zones.topRowHeight)
                        let clamped = min(max(fraction, ZoneGeometryConfig.rowHeightRange.lowerBound), maxAllowed)
                        model.updateConfig({ $0.zones.bottomCornerHeight = roundedFraction(clamped) }, debounceSave: true)
                    }
                    .onEnded { _ in activeHandle = nil }
            )
            .accessibilityLabel("Bottom corner height handle")
            .accessibilityValue("\(Int((model.config.zones.bottomCornerHeight * 100).rounded())) percent")
            .accessibilityHint("Drag vertically to resize the bottom corners.")
    }

    private func verticalDividerHandle(isDragging: Bool) -> some View {
        ZStack {
            Rectangle().fill(Color.clear)
            Capsule()
                .fill(isDragging ? Color.accentColor : Color.secondary.opacity(0.65))
                .frame(width: isDragging ? 5 : 4, height: 34)
        }
        .contentShape(Rectangle())
    }

    private func horizontalDividerHandle(isDragging: Bool) -> some View {
        ZStack {
            Rectangle().fill(Color.clear)
            Capsule()
                .fill(isDragging ? Color.accentColor : Color.secondary.opacity(0.65))
                .frame(width: 34, height: isDragging ? 5 : 4)
        }
        .contentShape(Rectangle())
    }

    private func roundedFraction(_ value: Double) -> Double {
        (value * 200).rounded() / 200.0
    }
}

// MARK: - Isolated High-Frequency Live Touch Overlays

/// Draws all live multitouch contacts in a single lightweight `Canvas` without triggering
/// re-renders of `OverviewView`, `TrackpadMapView`, or `MainWindowView`.
private struct LiveTouchesCanvasView: View {
    @ObservedObject var liveTouchState: LiveTouchState

    var body: some View {
        Canvas { context, size in
            let accent = Color.accentColor
            for touch in liveTouchState.liveTouches {
                let clampedX = min(max(touch.position.x, 0), 1)
                let clampedY = min(max(touch.position.y, 0), 1)
                let cx = CGFloat(clampedX) * size.width
                // Flip y for screen rendering: MultitouchSupport y=1 is visual top.
                let cy = CGFloat(1.0 - clampedY) * size.height
                let clampedPressure = min(max(touch.pressure, 0), 1)
                let ringRadius = (24 + CGFloat(clampedPressure) * 24) * 0.5

                let ringRect = CGRect(
                    x: cx - ringRadius,
                    y: cy - ringRadius,
                    width: ringRadius * 2,
                    height: ringRadius * 2
                )
                context.stroke(
                    Path(ellipseIn: ringRect),
                    with: .color(accent.opacity(0.35 + clampedPressure * 0.55)),
                    lineWidth: 2.5
                )

                let dotRect = CGRect(x: cx - 11, y: cy - 11, width: 22, height: 22)
                context.fill(Path(ellipseIn: dotRect), with: .color(accent.opacity(0.85)))

                let label = Text("\(touch.id)")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                context.draw(label, at: CGPoint(x: cx, y: cy), anchor: .center)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct LiveTouchCountLabel: View {
    @ObservedObject var liveTouchState: LiveTouchState

    var body: some View {
        let count = liveTouchState.liveTouches.count
        Text(count == 0
             ? "Touch the trackpad to preview live contacts"
             : "\(count) active \(count == 1 ? "finger" : "fingers")")
            .font(.caption2)
            .foregroundStyle(.secondary)
    }
}
