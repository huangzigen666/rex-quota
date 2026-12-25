import AppKit
import SwiftUI
import QuotaCore

struct DesktopGlass: NSViewRepresentable {
    let dark: Bool
    var radius: CGFloat = 27
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    // faber-allow: chrome-native Behind-window HUD blur in transparent NSPanel requires NSVisualEffectView on macOS 14+
    func makeNSView(context: Context) -> NSVisualEffectView { NSVisualEffectView() }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = dark ? .hudWindow : .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        view.wantsLayer = true
        view.layer?.cornerRadius = radius
        view.layer?.masksToBounds = true
        // Respect the system accessibility setting while anchoring dark glass against bright wallpapers.
        view.layer?.backgroundColor = (reduceTransparency
            ? (dark ? NSColor.windowBackgroundColor : NSColor.controlBackgroundColor)
            : (dark ? NSColor.black.withAlphaComponent(0.28) : NSColor.white.withAlphaComponent(0.14))).cgColor
    }
}

struct RailDragSurface: NSViewRepresentable {
    final class Surface: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { PanelController.shared.beginDrag(with: event) }
        override func mouseDragged(with event: NSEvent) { PanelController.shared.dragToMouse(with: event) }
        override func mouseUp(with event: NSEvent) { PanelController.shared.endDrag() }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    }
    func makeNSView(context: Context) -> Surface {
        let view = Surface()
        view.toolTip = "拖动余量 · 左右贴边收起，顶部变为菜单栏"
        return view
    }
    func updateNSView(_ view: Surface, context: Context) {}
}

struct EdgeHandle: NSViewRepresentable {
    let dock: RailDock
    let dark: Bool
    var reveal: () -> Void
    func makeNSView(context: Context) -> NSVisualEffectView {
        // faber-allow: chrome-native Edge pull handle renders behind-window HUD blur via NSVisualEffectView on macOS 14+
        let glass = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 14, height: 44))
        glass.material = .hudWindow; glass.blendingMode = .behindWindow; glass.state = .active
        glass.wantsLayer = true; glass.layer?.cornerRadius = 7; glass.layer?.masksToBounds = true
        let button = PullButton(frame: glass.bounds)
        button.autoresizingMask = [.width, .height]
        button.isBordered = false; button.imagePosition = .imageOnly
        button.setAccessibilityLabel("展开余量")
        button.toolTip = "展开余量 · 拖离屏幕边缘回到桌面"
        glass.addSubview(button)
        return glass
    }
    func updateNSView(_ glass: NSVisualEffectView, context: Context) {
        glass.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        guard let button = glass.subviews.first as? PullButton else { return }
        button.image = NSImage(systemSymbolName: dock == .left ? "chevron.right" : "chevron.left", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold))
        button.clicked = reveal
        button.pulled = { event in PanelController.shared.pullToDesktop(with: event) }
    }
}
