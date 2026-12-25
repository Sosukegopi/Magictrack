import AppKit
import Combine
import MagicTrackCore
import MagicTrackPlatform
import os
import SwiftUI

@main
enum MagicTrackEntry {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private static let logger = Logger(subsystem: "io.magictrack.MagicTrack", category: "AppLifecycle")

    private var mainWindow: NSWindow?
    private var appModel: AppModel?
    private var titlebarToggleContainer: TitlebarSidebarToggleContainer?
    private var sidebarVisibilityCancellable: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        setupMainMenu()

        let (dependencies, hud) = AppDependenciesFactory.makeLiveDependencies()
        let model = AppModel(dependencies: dependencies, hud: hud)
        self.appModel = model
        model.start()

        showMainWindow()
        NSApp.activate(ignoringOtherApps: true)
        Self.logger.info("MagicTrack launched")
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep running in the background when the settings window is closed.
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            showMainWindow()
        } else {
            mainWindow?.makeKeyAndOrderFront(nil)
            appModel?.setMainWindowVisible(true)
        }
        NSApp.activate(ignoringOtherApps: true)
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        appModel?.refreshPermissionsOnly()
    }

    func applicationWillTerminate(_ notification: Notification) {
        appModel?.stop()
        Self.logger.info("MagicTrack terminating")
    }

    // MARK: - NSWindowDelegate (Pause UI telemetry while window is hidden/minimized)

    func windowWillClose(_ notification: Notification) {
        appModel?.setMainWindowVisible(false)
    }

    func windowDidMiniaturize(_ notification: Notification) {
        appModel?.setMainWindowVisible(false)
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        appModel?.setMainWindowVisible(true)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        appModel?.setMainWindowVisible(true)
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        appModel?.isFullScreen = true
        titlebarToggleContainer?.setFullScreen(true)
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        appModel?.isFullScreen = true
        titlebarToggleContainer?.setFullScreen(true)
    }

    func windowWillExitFullScreen(_ notification: Notification) {
        appModel?.isFullScreen = false
        titlebarToggleContainer?.setFullScreen(false)
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        appModel?.isFullScreen = false
        titlebarToggleContainer?.setFullScreen(false)
        titlebarToggleContainer?.layoutButton(animated: false)
    }

    // MARK: - Window Management

    @objc
    private func showMainWindow() {
        if let existing = mainWindow {
            existing.makeKeyAndOrderFront(nil)
            appModel?.setMainWindowVisible(true)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        guard let model = appModel else { return }

        let rootView = MainWindowView(model: model)
        let hostingController = NSHostingController(rootView: rootView)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1020, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "MagicTrack"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = false
        window.collectionBehavior.insert(.fullScreenPrimary)

        // Attach an empty unified NSToolbar so AppKit uses the native 52pt titlebar height,
        // giving the traffic-light window controls generous, symmetric native padding inside
        // the floating sidebar card without adding any system toolbar buttons.
        let emptyToolbar = NSToolbar(identifier: "io.magictrack.MagicTrack.EmptyToolbar")
        if #unavailable(macOS 15.0) {
            emptyToolbar.showsBaselineSeparator = false
        }
        window.toolbar = emptyToolbar
        window.toolbarStyle = .unified

        // Place the windowed-mode sidebar toggle inside AppKit's native titlebar accessory layer
        // (above NSToolbarView inside NSTitlebarContainerView) so hover tracking and clicks stay
        // 100% reliable in windowed mode and across Full Screen enter/exit transitions.
        let toggleContainer = TitlebarSidebarToggleContainer(
            initialSidebarVisible: model.isSidebarVisible,
            onToggle: { [weak model] in
                guard let model else { return }
                withAnimation(.easeInOut(duration: 0.18)) {
                    model.isSidebarVisible.toggle()
                }
            }
        )
        let titlebarAccessory = NSTitlebarAccessoryViewController()
        titlebarAccessory.view = toggleContainer
        titlebarAccessory.layoutAttribute = .leading
        window.addTitlebarAccessoryViewController(titlebarAccessory)
        self.titlebarToggleContainer = toggleContainer

        sidebarVisibilityCancellable = model.$isSidebarVisible
            .removeDuplicates()
            .sink { [weak toggleContainer] visible in
                toggleContainer?.setSidebarVisible(visible, animated: true)
            }

        window.minSize = NSSize(width: 860, height: 580)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentViewController = hostingController
        window.center()
        window.setFrameAutosaveName("MagicTrackMainWindow")
        window.makeKeyAndOrderFront(nil)
        model.setMainWindowVisible(true)
        let isFS = window.styleMask.contains(.fullScreen)
        model.isFullScreen = isFS
        toggleContainer.setFullScreen(isFS)
        toggleContainer.layoutButton(animated: false)

        self.mainWindow = window
    }

    // MARK: - Application Menu

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "MagicTrack")
        appMenu.addItem(
            withTitle: "About MagicTrack",
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(.separator())
        let hideItem = NSMenuItem(
            title: "Hide MagicTrack",
            action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h"
        )
        appMenu.addItem(hideItem)
        let hideOthersItem = NSMenuItem(
            title: "Hide Others",
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h"
        )
        hideOthersItem.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthersItem)
        appMenu.addItem(
            withTitle: "Show All",
            action: #selector(NSApplication.unhideAllApplications(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Quit MagicTrack",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // Edit menu (enables Cut/Copy/Paste/Select All in text fields)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // Window menu
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(
            withTitle: "Show MagicTrack",
            action: #selector(showMainWindow),
            keyEquivalent: "0"
        )
        windowMenu.addItem(.separator())
        windowMenu.addItem(
            withTitle: "Minimize",
            action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m"
        )
        windowMenu.addItem(
            withTitle: "Zoom",
            action: #selector(NSWindow.performZoom(_:)),
            keyEquivalent: ""
        )
        windowMenu.addItem(.separator())
        windowMenu.addItem(
            withTitle: "Close Window",
            action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w"
        )
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }
}

/// Transparent titlebar accessory container that hosts `SidebarToggleNSButton` directly inside
/// `NSTitlebarView` (above `NSToolbarView`) in windowed mode so WindowServer never swallows hover
/// or click events after exiting Full Screen. Passes through all clicks outside the 28×28 button.
@MainActor
private final class TitlebarSidebarToggleContainer: NSView {
    private let button = SidebarToggleNSButton(frame: NSRect(x: 104, y: 26, width: 28, height: 28))
    private let onToggle: () -> Void
    private var isSidebarVisible: Bool
    private var isFullScreen: Bool = false

    init(initialSidebarVisible: Bool, onToggle: @escaping () -> Void) {
        self.isSidebarVisible = initialSidebarVisible
        self.onToggle = onToggle
        super.init(frame: NSRect(x: 0, y: 0, width: 140, height: 52))
        button.target = self
        button.action = #selector(handleToggle)
        updateButtonAccessibility()
        addSubview(button)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    func setSidebarVisible(_ visible: Bool, animated: Bool) {
        isSidebarVisible = visible
        updateButtonAccessibility()
        layoutButton(animated: animated)
    }

    func setFullScreen(_ fullScreen: Bool) {
        isFullScreen = fullScreen
        button.isHidden = fullScreen
        if !fullScreen {
            button.resetHoverState()
            needsLayout = true
        }
    }

    override func layout() {
        super.layout()
        layoutButton(animated: false)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        layoutButton(animated: false)
    }

    func layoutButton(animated: Bool) {
        let targetFrame: NSRect
        if let window, let closeBtn = window.standardWindowButton(.closeButton) {
            let closeInWin = closeBtn.convert(closeBtn.bounds, to: nil)
            let myOriginInWin = convert(NSPoint.zero, to: nil)
            // Sidebar open: 8pt leading pad + 222pt card width - 10pt right pad - 28pt button = 192pt.
            // Sidebar collapsed: 14pt horizontal pad + 78pt traffic-light clearance + 10pt spacing = 102pt.
            let targetWinX: CGFloat = isSidebarVisible ? 192 : 102
            let localX = round(targetWinX - myOriginInWin.x)
            let localY = round(closeInWin.midY - myOriginInWin.y - 14)
            targetFrame = NSRect(x: localX, y: localY, width: 28, height: 28)
        } else {
            let fallbackX: CGFloat = isSidebarVisible ? 104 : 14
            targetFrame = NSRect(x: fallbackX, y: max(0, bounds.height - 40), width: 28, height: 28)
        }

        if animated, window != nil, !isFullScreen {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                button.animator().frame = targetFrame
            }
        } else {
            button.frame = targetFrame
        }
        button.updateTrackingAreas()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, !isFullScreen, !button.isHidden else { return nil }
        let local = convert(point, from: superview)
        if button.frame.contains(local) {
            return button
        }
        return nil
    }

    private func updateButtonAccessibility() {
        button.toolTip = isSidebarVisible ? "Hide Sidebar (⌥⌘S)" : "Show Sidebar (⌥⌘S)"
        button.setAccessibilityLabel(isSidebarVisible ? "Hide Sidebar" : "Show Sidebar")
    }

    @objc
    private func handleToggle() {
        onToggle()
    }
}
