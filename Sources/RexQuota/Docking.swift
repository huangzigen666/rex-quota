import AppKit
import SwiftUI
import Combine
import QuotaCore

@MainActor
private func screenPoint(_ event: NSEvent) -> NSPoint {
    event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
}

@MainActor
final class PullButton: NSButton {
    var clicked: (() -> Void)?
    var pulled: ((NSEvent) -> Void)?
    private var start: NSPoint?
    private var dragging = false
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        target = self; action = #selector(activate)
    }
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        target = self; action = #selector(activate)
    }
    @objc private func activate() { clicked?() }
    override func mouseDown(with event: NSEvent) {
        start = screenPoint(event); dragging = false
        highlight(true)
    }
    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let point = screenPoint(event)
        if !dragging, hypot(point.x - start.x, point.y - start.y) > 5 {
            dragging = true; pulled?(event)
        }
        if dragging { PanelController.shared.dragToMouse(with: event) }
    }
    override func mouseUp(with event: NSEvent) {
        highlight(false); start = nil
        if dragging { PanelController.shared.endDrag() } else { clicked?() }
        dragging = false
    }
}

@MainActor
final class DesktopPanel: NSPanel {
    // A pull tab belongs on the physical edge, including when the Dock is on that side.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@MainActor
final class PanelController: NSObject, ObservableObject, NSWindowDelegate, NSPopoverDelegate {
    static let shared = PanelController()
    @Published private(set) var dock: RailDock = .floating
    @Published private(set) var collapsed = false
    private var window: DesktopPanel?
    private var settingsWindow: NSWindow?
    private var store: QuotaStore?
    var keyStore: QuotaStore? { store }
    private var screen: NSScreen?
    private var centerY: CGFloat = 0
    private var railSize = NSSize(width: 88, height: 528)
    private var expectedFrame: NSRect?
    private var moveTask: Task<Void, Never>?
    private var collapseTask: Task<Void, Never>?
    private var warningTask: Task<Void, Never>?
    private var subscription: AnyCancellable?
    private var warningLatch = QuotaWarningLatch()
    private var held = 0
    private var hovering = false
    private var hiddenByUser = false
    private var statusItem: NSStatusItem?
    private var dragOrigin: NSPoint?
    private var dragMouseOrigin: NSPoint?
    private let popover = NSPopover()

    func show(store: QuotaStore) {
        hiddenByUser = false
        if window == nil {
            self.store = store
            // faber-allow: chrome-native Borderless non-activating floating desktop rail NSPanel requires NSHostingView
            let host = NSHostingView(rootView: LivePanel(store: store, desktop: true))
            railSize = host.fittingSize
            host.sizingOptions = []
            let panel = DesktopPanel(contentRect: NSRect(origin: .zero, size: railSize),
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.title = "余量"
            panel.contentView = host
            panel.backgroundColor = .clear; panel.isOpaque = false
            panel.hasShadow = true; panel.isMovableByWindowBackground = true
            panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false
            panel.level = .floating; panel.delegate = self
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            screen = NSScreen.main
            if let visible = screen?.visibleFrame {
                panel.setFrameOrigin(NSPoint(x: visible.maxX - railSize.width - 22, y: visible.midY - railSize.height / 2))
            } else { panel.center() }
            window = panel; expectedFrame = panel.frame
            popover.behavior = .transient; popover.delegate = self
            subscription = store.$snapshot.sink { [weak self] snapshot in
                Task { @MainActor in self?.checkWarnings(snapshot) }
            }
            warningTask = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(15)) } catch { return }
                    guard let self, let store = self.store else { return }
                    self.checkWarnings(store.snapshot)
                }
            }
            NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        }
        if dock == .top { return }
        if collapsed { reveal() }
        window?.orderFrontRegardless()
    }

    // The desktop rail is a bare NSHostingView, not a SwiftUI scene, so the
    // scene-level openWindow action cannot be relied on there. AppKit owns the
    // connection window so the DeepSeek key is always reachable from the rail.
    func showSettings(store: QuotaStore? = nil) {
        guard !ProcessInfo.processInfo.arguments.contains("--offline-agy") else { return }
        if let store { self.store = store }
        guard let store else { return }
        if let window = settingsWindow {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        let controller = NSHostingController(rootView: AppSettings(store: store))
        controller.sizingOptions = [.preferredContentSize]
        controller.view.layoutSubtreeIfNeeded()
        let fitted = controller.view.fittingSize
        let contentSize = NSSize(width: max(460, fitted.width), height: fitted.height >= 300 ? fitted.height : 760)
        // faber-allow: chrome-native Rail lives outside SwiftUI scenes, so settings window uses AppKit NSWindow
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: contentSize),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "余量 · 设置"
        window.contentViewController = controller
        window.setContentSize(contentSize)
        window.isReleasedWhenClosed = false
        window.center()
        settingsWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func hide() {
        hiddenByUser = true; collapseTask?.cancel()
        window?.orderOut(nil)
    }

    func holdOpen(_ open: Bool) {
        held = max(0, held + (open ? 1 : -1))
        if open { collapseTask?.cancel() } else { scheduleCollapse() }
    }

    func hover(_ inside: Bool) {
        hovering = inside
        if inside { collapseTask?.cancel() } else { scheduleCollapse() }
    }

    func reveal() {
        guard dock == .left || dock == .right else { return }
        collapsed = false; hiddenByUser = false
        positionSide(); window?.orderFrontRegardless()
        scheduleCollapse(after: 3)
    }

    func collapse() {
        guard dock == .left || dock == .right, !collapsed else { return }
        collapsed = true; positionSide()
    }

    private func scheduleCollapse(after delay: Double = 0.7) {
        collapseTask?.cancel()
        guard !collapsed, dock == .left || dock == .right else { return }
        collapseTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard let self, !self.hovering, self.held == 0, NSEvent.pressedMouseButtons == 0 else { return }
            self.collapse()
        }
    }

    private func setFrame(_ frame: NSRect) {
        expectedFrame = frame
        window?.setFrame(frame, display: true)
        window?.hasShadow = !collapsed
        window?.invalidateShadow()
    }

    func updateRailSize(_ proposed: CGSize) {
        guard !collapsed else { return }
        let width = max(88, ceil(proposed.width))
        let rawHeight = ceil(proposed.height)
        guard rawHeight >= 120 else { return }
        let activeScreen = screen ?? window?.screen ?? NSScreen.main
        let clampedHeight: CGFloat
        if let visible = activeScreen?.visibleFrame {
            clampedHeight = min(rawHeight, max(200, visible.height - 16))
        } else {
            clampedHeight = rawHeight
        }
        let next = NSSize(width: width, height: clampedHeight)
        guard abs(next.width - railSize.width) >= 1 || abs(next.height - railSize.height) >= 1 else { return }
        railSize = next
        guard dragOrigin == nil, window != nil, dock != .top else { return }
        Task { @MainActor [weak self] in
            guard let self, self.dragOrigin == nil, !self.collapsed, self.dock != .top, let window = self.window else { return }
            switch self.dock {
            case .left, .right:
                self.positionSide()
            case .floating:
                let currentScreen = self.screen ?? window.screen ?? NSScreen.main
                if let visible = currentScreen?.visibleFrame {
                    let x = min(max(window.frame.minX, visible.minX + 8), max(visible.minX + 8, visible.maxX - self.railSize.width - 8))
                    let y = min(max(window.frame.midY - self.railSize.height / 2, visible.minY + 8), max(visible.minY + 8, visible.maxY - self.railSize.height - 8))
                    self.setFrame(NSRect(x: x, y: y, width: self.railSize.width, height: self.railSize.height))
                } else {
                    let y = window.frame.midY - self.railSize.height / 2
                    self.setFrame(NSRect(x: window.frame.minX, y: y, width: self.railSize.width, height: self.railSize.height))
                }
            case .top:
                break
            }
        }
    }

    private func positionSide() {
        guard let screen else { return }
        setFrame(dock.panelFrame(size: railSize, screen: screen.frame, visible: screen.visibleFrame,
            centerY: centerY, collapsed: collapsed))
    }

    func windowDidMove(_ notification: Notification) {
        guard dragOrigin == nil, let window, window.frame != expectedFrame, window.isVisible else { return }
        moveTask?.cancel(); collapseTask?.cancel()
        moveTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            guard let self else { return }
            if NSEvent.pressedMouseButtons != 0 { self.windowDidMove(notification); return }
            self.settleDock()
        }
    }

    func settleDock() {
        guard let window else { return }
        screen = NSScreen.screens.first { $0.frame.contains(NSPoint(x: window.frame.midX, y: window.frame.midY)) }
            ?? window.screen ?? NSScreen.main
        guard let screen else { return }
        centerY = window.frame.midY
        let target = RailDock.target(frame: window.frame, screen: screen.frame, visible: screen.visibleFrame)
        dock = target; hoveredReset()
        switch target {
        case .top:
            collapsed = false; window.orderOut(nil); installMenuStrip()
        case .left, .right:
            removeMenuStrip(); collapsed = true; positionSide()
            // A newly docked widget with an existing fresh low quota should warn once.
            if let store { checkWarnings(store.snapshot) }
        case .floating:
            removeMenuStrip(); collapsed = false
            let visible = screen.visibleFrame
            setFrame(NSRect(x: min(max(window.frame.minX, visible.minX + 8), visible.maxX - railSize.width - 8),
                y: min(max(window.frame.maxY - railSize.height, visible.minY + 8), visible.maxY - railSize.height - 8),
                width: railSize.width, height: railSize.height))
        }
    }

    private func hoveredReset() { hovering = false; collapseTask?.cancel() }

    func pullToDesktop(with event: NSEvent) {
        popover.close(); dock = .floating; collapsed = false; hiddenByUser = false
        hoveredReset()
        let point = screenPoint(event)
        setFrame(NSRect(x: point.x - railSize.width / 2, y: point.y - railSize.height + 18,
            width: railSize.width, height: railSize.height))
        window?.orderFrontRegardless()
        beginDrag(with: event)
    }

    func beginDrag(with event: NSEvent) {
        guard let window else { return }
        collapseTask?.cancel(); moveTask?.cancel()
        dragOrigin = window.frame.origin; dragMouseOrigin = screenPoint(event)
    }

    func dragToMouse(with event: NSEvent) {
        guard let dragOrigin, let dragMouseOrigin else { return }
        let point = screenPoint(event)
        setFrame(NSRect(x: dragOrigin.x + point.x - dragMouseOrigin.x,
            y: dragOrigin.y + point.y - dragMouseOrigin.y, width: railSize.width, height: railSize.height))
    }

    func endDrag() {
        dragOrigin = nil; dragMouseOrigin = nil
        settleDock()
    }

    func checkWarnings(_ snapshot: QuotaSnapshot) {
        guard let store, !store.demo, !hiddenByUser, dock == .left || dock == .right,
              warningLatch.update(snapshot: snapshot, at: Date()) else { return }
        reveal()
        // Allow time to read an automatic warning before returning to the discreet pull tab.
        scheduleCollapse(after: 12)
    }

    func validateScreenState() {
        guard let window else { return }
        if !NSScreen.screens.contains(where: { $0 === screen }) { screen = NSScreen.main }
        switch dock {
        case .left, .right:
            positionSide()
        case .floating:
            if let visible = screen?.visibleFrame, !visible.intersects(window.frame) {
                setFrame(NSRect(x: visible.maxX - railSize.width - 22, y: visible.midY - railSize.height / 2, width: railSize.width, height: railSize.height))
            }
        case .top:
            if statusItem == nil || statusItem?.button == nil || statusItem?.button?.window == nil {
                removeMenuStrip()
                installMenuStrip()
            }
        }
    }

    @objc private func screensChanged() {
        validateScreenState()
    }

    private func installMenuStrip() {
        guard statusItem == nil, let store else { return }
        let height = NSStatusBar.system.thickness
        let item = NSStatusBar.system.statusItem(withLength: 6 * 28)
        guard let parent = item.button else { return }
        parent.setAccessibilityLabel("余量 · 横向菜单栏")
        let strip = NSView(frame: NSRect(x: 0, y: 0, width: 168, height: height))
        strip.autoresizingMask = [.width, .height]
        let ids = QuotaSnapshot.disconnected.providers.map(\.id) + ["options"]
        for (index, id) in ids.enumerated() {
            let button = PullButton(frame: NSRect(x: CGFloat(index) * 28, y: 0, width: 28, height: height))
            button.isBordered = false; button.imagePosition = .imageOnly
            button.image = menuGlyph(id)
            let name = store.displaySnapshot.providers.first { $0.id == id }?.name ?? "余量选项"
            button.setAccessibilityLabel(name)
            button.toolTip = name + " · 点击查看额度，向下拖动回桌面"
            button.clicked = { [weak self, weak button] in
                guard let self, let button else { return }
                self.openMenuDetail(id: id, button: button)
            }
            button.pulled = { [weak self] event in self?.pullToDesktop(with: event) }
            strip.addSubview(button)
        }
        parent.subviews.forEach { $0.removeFromSuperview() }
        parent.addSubview(strip); statusItem = item
    }

    private func removeMenuStrip() {
        if let statusItem {
            statusItem.button?.subviews.forEach { $0.removeFromSuperview() }
            NSStatusBar.system.removeStatusItem(statusItem)
        }
        statusItem = nil
    }

    private func menuGlyph(_ id: String) -> NSImage? {
        // The desktop retains original artwork. Menu-bar marks are intentionally monochrome
        // system-size symbols, matching the neighbouring macOS status items.
        if id == "codex", let template = OfficialAssets.chatgptTemplate {
            return template
        }
        if ["agy", "grok", "options"].contains(id) {
            let symbol = ["agy": "triangle", "grok": "g.circle", "options": "ellipsis"][id]!
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
            image?.isTemplate = true
            return image
        }
        let view = AgentGlyph(id: id, color: .black).scaleEffect(0.67).frame(width: 18, height: 18)
        let renderer = ImageRenderer(content: view); renderer.scale = 2
        let image = renderer.nsImage; image?.isTemplate = true
        return image
    }

    var offlineVerificationWindow: NSWindow? {
        guard ProcessInfo.processInfo.arguments.contains("--offline-agy") else { return nil }
        return window
    }
    func offlineVerificationMenu() -> NSButton? {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("--offline-agy"),
              arguments.contains("--verify-agy-ui") || arguments.contains("--verify-agy-ui-followup") else { return nil }
        installMenuStrip()
        let buttons = statusItem?.button?.subviews.flatMap(\.subviews).compactMap { $0 as? NSButton } ?? []
        guard let index = QuotaSnapshot.disconnected.providers.firstIndex(where: { $0.id == "agy" }), buttons.indices.contains(index) else {
            print("OFFLINE_MENU_DIAGNOSTIC item=\(statusItem != nil) parent=\(statusItem?.button != nil) descendants=\(buttons.count)")
            return nil
        }
        return buttons[index]
    }
    var offlineVerificationMenuWindow: NSWindow? {
        guard ProcessInfo.processInfo.arguments.contains("--offline-agy"), popover.isShown else { return nil }
        return popover.contentViewController?.view.window
    }
    func closeOfflineVerificationMenu() {
        guard ProcessInfo.processInfo.arguments.contains("--offline-agy") else { return }
        popover.close()
        removeMenuStrip()
    }
    private func openMenuDetail(id: String, button: NSButton) {
        guard let store else { return }
        if popover.isShown { popover.close(); return }
        let dark = store.theme == 0 ? button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua : store.theme == 2
        if let provider = store.displaySnapshot.providers.first(where: { $0.id == id }) {
            popover.contentViewController = NSHostingController(rootView: MenuProviderDetails(store: store, id: provider.id, dark: dark))
        } else {
            popover.contentViewController = NSHostingController(rootView: LivePanel(store: store))
        }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    // Run the actual AppKit controller with isolated synthetic data, never live provider reads.
    func verifyWidget() async throws {
        struct Failure: Error { let detail: String }
        func check(_ condition: Bool, _ detail: String) throws {
            if !condition { throw Failure(detail: detail) }
            print("PASS · " + detail)
        }
        func settle() async throws { try await Task.sleep(for: .milliseconds(450)) }
        guard let window, let store, let screen else { throw Failure(detail: "native panel missing") }
        func effects(_ view: NSView) -> [NSVisualEffectView] {
            (view as? NSVisualEffectView).map { [$0] } ?? view.subviews.flatMap(effects)
        }
        try await settle()
        try check(window.isVisible && !window.isOpaque && window.backgroundColor == .clear, "transparent native window")
        try check(effects(window.contentView!).contains { $0.blendingMode == .behindWindow && $0.state == .active }, "active behind-window frosted glass")
        let y = screen.visibleFrame.midY - railSize.height / 2
        window.setFrame(NSRect(x: screen.frame.minX, y: y, width: railSize.width, height: railSize.height), display: true)
        try await settle()
        try check(dock == .left && collapsed && window.frame.width == 14 && window.frame.height == 44, "left drag-end notification collapses to 14×44")
        let handles = effects(window.contentView!).flatMap(\.subviews).compactMap { $0 as? PullButton }
        try check(handles.count == 1, "collapsed rail exposes one native arrow button")
        handles[0].performClick(nil); try await settle()
        try check(!collapsed && window.frame.width == 88, "left arrow reveal restores vertical rail")
        collapse(); try await settle()
        store.demo = false
        let now = Date()
        let low = ProviderSnapshot(id: "codex", name: "ChatGPT", status: "LIVE", source: "synthetic-native-check", observedAt: now.timeIntervalSince1970,
            windows: [QuotaWindow(id: "5h", label: "5h", remainingPercent: 9)])
        checkWarnings(QuotaSnapshot(providers: [low])); try await settle()
        try check(!collapsed, "fresh low quota opens actual native panel")
        collapse(); checkWarnings(QuotaSnapshot(providers: [low])); try await settle()
        try check(collapsed, "same low quota remains acknowledged after manual collapse")
        reveal(); try await settle()
        window.setFrame(NSRect(x: screen.frame.maxX - 88, y: y, width: 88, height: railSize.height), display: true)
        try await settle()
        try check(dock == .right && collapsed && window.frame.maxX == screen.frame.maxX, "right edge pull tab meets physical screen edge")
        reveal(); try await settle()
        window.setFrame(NSRect(x: screen.visibleFrame.midX, y: screen.visibleFrame.maxY - railSize.height,
            width: 88, height: railSize.height), display: true)
        try await settle()
        let buttons = statusItem?.button?.subviews.flatMap(\.subviews).compactMap { $0 as? PullButton } ?? []
        try check(dock == .top && !window.isVisible && buttons.count == 6, "top dock replaces desktop panel with native horizontal status group")
        try check(buttons.allSatisfy { $0.frame.height == NSStatusBar.system.thickness && $0.image?.isTemplate == true }, "menu-bar height and monochrome template glyphs")
        dock = .floating; removeMenuStrip(); collapsed = false
        setFrame(NSRect(x: screen.visibleFrame.midX, y: y, width: 88, height: railSize.height))
        window.orderFrontRegardless(); try await settle()
        try check(window.isVisible && window.frame.width == 88 && statusItem == nil, "undocking restores native desktop rail")
        print("Native widget checks complete; synthetic fixtures only.")
    }
}

struct MenuProviderDetails: View {
    @ObservedObject var store: QuotaStore
    let id: String
    let dark: Bool
    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            if let provider = store.displaySnapshot.providers.first(where: { $0.id == id }) {
                RailDetails(provider: provider, keyStore: store, now: ProcessInfo.processInfo.arguments.contains("--offline-agy") ? store.offlineUIClock ?? context.date : context.date, palette: Palette(dark: dark))
            }
        }
    }
}
