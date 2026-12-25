import AppKit
import Foundation
import MagicTrackCore

/// Non-activating translucent floating HUD panel for slider feedback and gesture toasts.
///
/// Designed for zero focus theft (`NSPanel` with `.nonactivatingPanel`, `orderFrontRegardless`,
/// `ignoresMouseEvents = true`) and smooth high-frequency updates during slider drags.
@MainActor
public final class HUDPresenter: HUDPresenting {
    private let autoHideDelay: TimeInterval
    private var panel: NSPanel?
    private var hudView: HUDContentView?
    private var hideWorkItem: DispatchWorkItem?
    private var generation: UInt64 = 0
    private var isVisible: Bool = false
    private var lastPresentedSize: NSSize = .zero

    public init(autoHideDelay: TimeInterval = 1.2) {
        self.autoHideDelay = max(0.2, autoHideDelay)
    }

    public func showSlider(title: String, symbolName: String, value: Double) {
        let clamped = value.isFinite ? min(max(value, 0.0), 1.0) : 0.0
        guard let (panel, content) = ensurePanel() else { return }

        content.configureSlider(title: title, symbolName: symbolName, value: clamped)
        let size: NSSize
        if #available(macOS 26.0, *) {
            size = NSSize(width: 256, height: 70)
        } else {
            size = NSSize(width: 240, height: 76)
        }
        present(panel: panel, size: size)
    }

    public func showToast(title: String, subtitle: String?) {
        guard let (panel, content) = ensurePanel() else { return }

        let hasSubtitle = !(subtitle?.isEmpty ?? true)
        content.configureToast(title: title, subtitle: subtitle)
        let size: NSSize
        if #available(macOS 26.0, *) {
            size = NSSize(width: 256, height: hasSubtitle ? 64 : 48)
        } else {
            size = NSSize(width: 240, height: hasSubtitle ? 68 : 52)
        }
        present(panel: panel, size: size)
    }

    public func hide() {
        hideWorkItem?.cancel()
        hideWorkItem = nil
        generation &+= 1
        isVisible = false
        panel?.orderOut(nil)
    }

    private func present(panel: NSPanel, size: NSSize) {
        hideWorkItem?.cancel()
        generation &+= 1
        let currentGeneration = generation

        if !isVisible || lastPresentedSize != size {
            position(panel: panel, size: size)
            lastPresentedSize = size
        }
        if panel.alphaValue < 1.0 {
            panel.alphaValue = 1.0
        }
        if !isVisible {
            panel.orderFrontRegardless()
            isVisible = true
        }

        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.fadeOutIfCurrent(generation: currentGeneration)
            }
        }
        hideWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + autoHideDelay, execute: workItem)
    }

    private func fadeOutIfCurrent(generation expectedGeneration: UInt64) {
        guard generation == expectedGeneration, let panel else { return }
        NSAnimationContext.runAnimationGroup(
            { context in
                context.duration = 0.25
                panel.animator().alphaValue = 0.0
            },
            completionHandler: { [weak self] in
                Task { @MainActor in
                    guard let self, self.generation == expectedGeneration else { return }
                    self.isVisible = false
                    self.panel?.orderOut(nil)
                }
            }
        )
    }

    private func position(panel: NSPanel, size: NSSize) {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let originX = visibleFrame.midX - (size.width / 2.0)
        let originY = visibleFrame.minY + 110.0
        panel.setFrame(NSRect(x: originX, y: originY, width: size.width, height: size.height), display: true)
    }

    private func ensurePanel() -> (NSPanel, HUDContentView)? {
        // Avoid instantiating AppKit windows if running in a headless test harness without NSApp.
        guard NSApp != nil else { return nil }

        if let panel, let hudView {
            return (panel, hudView)
        }

        let rect = NSRect(x: 0, y: 0, width: 256, height: 70)
        let newPanel = NSPanel(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.isFloatingPanel = true
        newPanel.level = .statusBar
        newPanel.hidesOnDeactivate = false
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.ignoresMouseEvents = true
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]

        let content = HUDContentView(frame: rect)
        if #available(macOS 26.0, *) {
            // Native macOS 26 Liquid Glass: automatically controlled by System Settings
            // (Appearance -> Liquid Glass Clear/Tinted, Reduce Transparency, Increase Contrast).
            let glass = NSGlassEffectView(frame: rect)
            glass.style = .regular
            glass.tintColor = nil
            glass.cornerRadius = 22
            glass.contentView = content
            newPanel.hasShadow = false
            newPanel.contentView = glass
        } else {
            let effectView = NSVisualEffectView(frame: rect)
            effectView.material = .hudWindow
            effectView.blendingMode = .behindWindow
            effectView.state = .active
            effectView.wantsLayer = true
            effectView.layer?.cornerRadius = 14
            effectView.layer?.masksToBounds = true
            content.translatesAutoresizingMaskIntoConstraints = false
            effectView.addSubview(content)
            NSLayoutConstraint.activate([
                content.leadingAnchor.constraint(equalTo: effectView.leadingAnchor),
                content.trailingAnchor.constraint(equalTo: effectView.trailingAnchor),
                content.topAnchor.constraint(equalTo: effectView.topAnchor),
                content.bottomAnchor.constraint(equalTo: effectView.bottomAnchor),
            ])
            newPanel.hasShadow = true
            newPanel.contentView = effectView
        }

        self.panel = newPanel
        self.hudView = content
        return (newPanel, content)
    }
}

@MainActor
private final class HUDContentView: NSView {
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let valueLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let progressTrack = NSView()
    private let progressFill = NSView()
    private var progressFillWidthConstraint: NSLayoutConstraint?
    private var lastSymbolName: String = ""
    private var currentProgress: Double = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        setupSubviews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    func configureSlider(title: String, symbolName: String, value: Double) {
        if lastSymbolName != symbolName {
            let config = NSImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
            iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: title)?
                .withSymbolConfiguration(config)
            lastSymbolName = symbolName
        }
        iconView.isHidden = iconView.image == nil

        if titleLabel.stringValue != title {
            titleLabel.stringValue = title
        }
        let clamped = min(max(value, 0.0), 1.0)
        let pctText = "\(Int((clamped * 100).rounded()))%"
        if valueLabel.stringValue != pctText {
            valueLabel.stringValue = pctText
        }
        valueLabel.isHidden = false
        subtitleLabel.isHidden = true
        progressTrack.isHidden = false

        currentProgress = clamped
        progressFill.isHidden = clamped <= 0.001
        updateProgressFillWidth()
    }

    override func layout() {
        super.layout()
        updateProgressFillWidth()
    }

    private func updateProgressFillWidth() {
        let trackWidth = progressTrack.bounds.width
        let targetWidth = max(0, trackWidth * CGFloat(currentProgress))
        if let constraint = progressFillWidthConstraint {
            if abs(constraint.constant - targetWidth) > 0.25 {
                constraint.constant = targetWidth
            }
        } else {
            let constraint = progressFill.widthAnchor.constraint(equalToConstant: targetWidth)
            constraint.isActive = true
            progressFillWidthConstraint = constraint
        }
    }

    func configureToast(title: String, subtitle: String?) {
        iconView.isHidden = true
        valueLabel.isHidden = true
        titleLabel.stringValue = title
        if let subtitle, !subtitle.isEmpty {
            subtitleLabel.stringValue = subtitle
            subtitleLabel.isHidden = false
        } else {
            subtitleLabel.stringValue = ""
            subtitleLabel.isHidden = true
        }
        progressTrack.isHidden = true
        needsLayout = true
    }

    private func setupSubviews() {
        iconView.contentTintColor = .labelColor
        iconView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        valueLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        valueLabel.textColor = .secondaryLabelColor
        valueLabel.alignment = .right
        valueLabel.translatesAutoresizingMaskIntoConstraints = false

        subtitleLabel.font = .systemFont(ofSize: 11, weight: .regular)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        progressTrack.wantsLayer = true
        progressTrack.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.16).cgColor
        progressTrack.layer?.cornerRadius = 3
        progressTrack.translatesAutoresizingMaskIntoConstraints = false

        progressFill.wantsLayer = true
        if #available(macOS 26.0, *) {
            progressFill.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.88).cgColor
        } else {
            progressFill.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        }
        progressFill.layer?.cornerRadius = 3
        progressFill.translatesAutoresizingMaskIntoConstraints = false
        progressTrack.addSubview(progressFill)

        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let headerStack = NSStackView(views: [iconView, titleLabel, spacer, valueLabel])
        headerStack.orientation = .horizontal
        headerStack.alignment = .centerY
        headerStack.spacing = 8
        headerStack.translatesAutoresizingMaskIntoConstraints = false

        let mainStack = NSStackView(views: [headerStack, subtitleLabel, progressTrack])
        mainStack.orientation = .vertical
        mainStack.alignment = .leading
        mainStack.spacing = 8
        mainStack.translatesAutoresizingMaskIntoConstraints = false

        addSubview(mainStack)

        NSLayoutConstraint.activate([
            mainStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            mainStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            mainStack.centerYAnchor.constraint(equalTo: centerYAnchor),

            headerStack.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 20),
            iconView.heightAnchor.constraint(equalToConstant: 20),

            progressTrack.heightAnchor.constraint(equalToConstant: 6),
            progressTrack.widthAnchor.constraint(equalTo: mainStack.widthAnchor),

            progressFill.leadingAnchor.constraint(equalTo: progressTrack.leadingAnchor),
            progressFill.topAnchor.constraint(equalTo: progressTrack.topAnchor),
            progressFill.bottomAnchor.constraint(equalTo: progressTrack.bottomAnchor),
        ])
    }
}
