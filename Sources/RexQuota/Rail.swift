import AppKit
import SwiftUI
import ImageIO
import UniformTypeIdentifiers
import QuotaCore

@MainActor
private enum OfficialAssets {
    // Original brand artwork, never recolored/template-rendered.
    static let antigravity = load("antigravity-logo")
    static let grok = load("grok-bot-icon")
    private static func load(_ name: String) -> NSImage? {
        let url = Bundle.main.url(forResource: name, withExtension: "png")
            ?? Bundle.module.url(forResource: name, withExtension: "png")
        guard let url, let image = NSImage(contentsOf: url) else { return nil }
        image.isTemplate = false
        return image
    }
}

func compactPeriod(_ provider: ProviderSnapshot) -> String {
    if provider.balance != nil { return "余额" }
    switch provider.primary?.windowMinutes {
    case 300: return "5h"
    case 10080: return "7d"
    default: return ""
    }
}

func railStatus(_ provider: ProviderSnapshot, now: Date) -> String {
    switch provider.freshness(at: now) {
    case "DEMO": return "演示数据"
    case "LIVE": return "已同步"
    case "SNAPSHOT": return "来源快照"
    case "STALE": return provider.refreshIssue == nil ? "数据已过期" : "上次有效值 · 刷新失败"
    case "RESET_PENDING": return "重置待确认"
    case "NEEDS_AUTH": return "待接入登录"
    case "BLOCKED_INPUT": return "缺少输入"
    case "BLOCKED_PERMISSION": return "接入待授权"
    case "UNSUPPORTED": return "接入待验证"
    case "ERROR": return "读取失败"
    default: return "尚未连接"
    }
}

struct AgentGlyph: View {
    let id: String
    let color: Color
    var body: some View {
        Group {
            switch id {
            case "claude":
                Canvas { context, size in
                    var path = Path()
                    for n in 0..<12 {
                        let angle = Double(n) * .pi / 6 - 0.12
                        let inner = 4.2
                        let outer = n % 3 == 0 ? 10.5 : 9.2
                        path.move(to: CGPoint(x: size.width / 2 + cos(angle) * inner, y: size.height / 2 + sin(angle) * inner))
                        path.addLine(to: CGPoint(x: size.width / 2 + cos(angle) * outer, y: size.height / 2 + sin(angle) * outer))
                    }
                    context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2.3, lineCap: .round))
                }
            case "codex":
                Image(systemName: "terminal").font(.system(size: 19, weight: .medium))
            case "agy":
                if let image = OfficialAssets.antigravity {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                } else { Color.clear.help("Antigravity 官方图标资源缺失") }
            case "grok":
                if let image = OfficialAssets.grok {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                } else { Color.clear.help("Grok Bot 官方图标资源缺失") }
            default:
                Canvas { context, _ in
                    var whale = Path()
                    whale.move(to: CGPoint(x: 2, y: 13))
                    whale.addCurve(to: CGPoint(x: 16, y: 9), control1: CGPoint(x: 3, y: 6), control2: CGPoint(x: 11, y: 5))
                    whale.addCurve(to: CGPoint(x: 21, y: 10), control1: CGPoint(x: 18, y: 11), control2: CGPoint(x: 20, y: 12))
                    whale.addLine(to: CGPoint(x: 20, y: 5))
                    whale.addCurve(to: CGPoint(x: 23, y: 15), control1: CGPoint(x: 24, y: 7), control2: CGPoint(x: 25, y: 11))
                    whale.addCurve(to: CGPoint(x: 2, y: 13), control1: CGPoint(x: 17, y: 20), control2: CGPoint(x: 5, y: 19))
                    context.fill(whale, with: .color(color))
                    context.fill(Path(ellipseIn: CGRect(x: 6, y: 11, width: 1.5, height: 1.5)), with: .color(.white.opacity(0.9)))
                }
            }
        }.frame(width: 24, height: 24).foregroundStyle(color).accessibilityHidden(true)
    }
}

struct QuotaRing: View {
    let provider: ProviderSnapshot
    let now: Date
    let palette: Palette
    var diameter: CGFloat = 48
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var value: Double? { provider.primary?.usableRemaining(at: now) }
    private var stale: Bool { provider.freshness(at: now) == "STALE" }
    private var identity: Color { providerColor(provider.id) }
    private var tint: Color {
        if let value, value <= 15 { return Color(red: 0.83, green: 0.57, blue: 0.30) }
        return identity
    }
    var body: some View {
        ZStack {
            Circle().fill(identity.opacity(palette.dark ? 0.105 : 0.06)).padding(7)
            if let value {
                Circle().stroke(palette.track, lineWidth: 3)
                Circle().trim(from: 0, to: value / 100)
                    .stroke(AngularGradient(colors: [tint.opacity(0.68), tint, tint.opacity(0.92)], center: .center, startAngle: .degrees(0), endAngle: .degrees(360)),
                        style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90)).opacity(stale ? 0.45 : 1)
                    .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.88), value: value)
            } else if provider.balance != nil {
                // A balance has no denominator; this is an icon frame, never a fabricated progress arc.
                Circle().stroke(identity.opacity(palette.dark ? 0.38 : 0.28), style: StrokeStyle(lineWidth: 1.2))
            } else {
                Circle().stroke(palette.secondary.opacity(0.28), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [1, 4]))
            }
            AgentGlyph(id: provider.id, color: identity.opacity(stale ? 0.65 : 1))
            if stale || (value != nil && value! <= 15) {
                Circle().fill(Color(red: 0.88, green: 0.62, blue: 0.34)).frame(width: 5, height: 5)
                    .overlay(Circle().stroke(palette.background, lineWidth: 2))
                    .offset(x: diameter * 0.34, y: diameter * 0.34)
            }
        }.padding(2).frame(width: diameter, height: diameter)
    }
}

struct RailDetails: View {
    let provider: ProviderSnapshot
    let now: Date
    let palette: Palette
    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack(spacing: 12) {
                QuotaRing(provider: provider, now: now, palette: palette, diameter: 48)
                VStack(alignment: .leading, spacing: 4) {
                    Text(provider.name).font(.system(size: 16, weight: .semibold))
                    Text(railStatus(provider, now: now)).font(.system(size: 10)).foregroundStyle(palette.secondary)
                }
                Spacer(minLength: 0)
            }
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(remainingText(provider, now: now)).font(.system(size: 31, weight: .medium, design: .rounded)).monospacedDigit()
                Text(provider.balance != nil ? "可用余额" : "剩余额度").font(.system(size: 10)).foregroundStyle(palette.secondary)
            }
            if let window = provider.primary {
                HStack {
                    Text(window.label).font(.system(size: 11, weight: .medium))
                    Spacer()
                    Text(resetDescription(window.resetsAt, now: now)).font(.system(size: 10)).foregroundStyle(palette.secondary)
                }
            } else {
                Text(provider.balance != nil ? "API 余额按账户金额展示" : provider.note).font(.system(size: 11)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(provider.windows.filter { $0.id != provider.primary?.id }) { window in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(window.label).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 6)
                        Text(window.usableRemaining(at: now).map { String(format: "%.0f%%", $0) } ?? "—").monospacedDigit()
                    }.font(.system(size: 11))
                    Text(resetDescription(window.resetsAt, now: now)).font(.system(size: 9))
                }.foregroundStyle(palette.secondary)
            }
            if !provider.note.isEmpty, provider.primary != nil {
                Text(provider.note).font(.system(size: 10)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Rectangle().fill(palette.border).frame(height: 1)
            VStack(alignment: .leading, spacing: 5) {
                Text("来源 · " + (provider.source.isEmpty ? "尚未接入" : provider.source))
                if let observedAt = provider.observedAt {
                    Text("采集于 " + Date(timeIntervalSince1970: observedAt).formatted(date: .omitted, time: .standard))
                }
                if provider.status == "DEMO" { Text("设计演示，不代表实际账户额度").foregroundStyle(Color.orange) }
                if let issue = provider.refreshIssue { Text(issue).foregroundStyle(Color.orange) }
            }.font(.system(size: 9)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(20).frame(width: 266).foregroundStyle(palette.ink)
            .background(palette.background, in: RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).stroke(palette.border, lineWidth: 1))
            .preferredColorScheme(palette.dark ? .dark : .light)
    }
}

struct RailNode: View {
    let provider: ProviderSnapshot
    let now: Date
    let palette: Palette
    @State private var hovering = false
    @State private var showDetails = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Button { showDetails.toggle() } label: {
            VStack(spacing: 2) {
                QuotaRing(provider: provider, now: now, palette: palette)
                    .scaleEffect(hovering && !reduceMotion ? 1.035 : 1)
                Text(remainingText(provider, now: now)).font(.system(size: 12.5, weight: .medium, design: .rounded)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .contentTransition(.numericText())
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: remainingText(provider, now: now))
                HStack(spacing: 3) {
                    Text(provider.name).font(.system(size: 8.5, weight: .medium))
                    let period = compactPeriod(provider)
                    if !period.isEmpty { Text(period).font(.system(size: 6.5, weight: .medium)).opacity(0.65) }
                }.foregroundStyle(palette.secondary).lineLimit(1)
            }.padding(.vertical, 1).frame(width: 64).foregroundStyle(palette.ink)
                .background(palette.ink.opacity(hovering || showDetails ? 0.045 : 0), in: RoundedRectangle(cornerRadius: 18))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .onHover { hovering = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovering)
            .help("\(provider.name) · \(remainingText(provider, now: now)) · \(railStatus(provider, now: now))，点击查看详情")
            .accessibilityLabel("\(provider.name)，\(remainingText(provider, now: now))，\(compactPeriod(provider))，\(railStatus(provider, now: now))")
            .popover(isPresented: $showDetails, attachmentAnchor: .rect(.bounds), arrowEdge: .leading) {
                RailDetails(provider: provider, now: now, palette: palette)
            }
    }
}

struct QuotaRail: View {
    let snapshot: QuotaSnapshot
    let demo: Bool
    let dark: Bool
    let now: Date
    var busy = false
    var message: String? = nil
    var toggleMode: (() -> Void)?
    var toggleTheme: (() -> Void)?
    var refresh: (() -> Void)?
    var pin: (() -> Void)?
    var connections: (() -> Void)?
    @State private var showOptions = false
    private var palette: Palette { Palette(dark: dark) }
    var body: some View {
        VStack(spacing: 9) {
            HStack(spacing: 4) {
                Text("余量").font(.system(size: 11, weight: .medium)).tracking(1)
                if demo { Circle().fill(Color(red: 0.85, green: 0.60, blue: 0.34)).frame(width: 4, height: 4) }
            }.frame(height: 20).help(demo ? "设计预览 · 以下均为演示数据" : "真实账户采集结果")
            VStack(spacing: 3) {
                ForEach(snapshot.providers) { RailNode(provider: $0, now: now, palette: palette) }
            }
            Rectangle().fill(palette.border).frame(width: 30, height: 1)
            HStack(spacing: 12) {
                Button(action: { refresh?() }) {
                    if busy { ProgressView().controlSize(.mini).frame(width: 24, height: 24) }
                    else { Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .medium)).frame(width: 24, height: 24) }
                }.buttonStyle(.plain).disabled(busy).help(message ?? "刷新额度")
                Button { showOptions.toggle() } label: {
                    Image(systemName: "ellipsis").font(.system(size: 13, weight: .medium)).frame(width: 24, height: 24)
                }.buttonStyle(.plain).help("外观与显示")
                    .popover(isPresented: $showOptions, attachmentAnchor: .rect(.bounds), arrowEdge: .leading) {
                        RailOptions(palette: palette, demo: demo,
                            toggleMode: { showOptions = false; toggleMode?() },
                            toggleTheme: { showOptions = false; toggleTheme?() },
                            pin: { showOptions = false; pin?() },
                            connections: { showOptions = false; connections?() })
                    }
            }.foregroundStyle(palette.secondary).frame(height: 24)
            Text(demo ? "演示" : snapshot.providers.contains(where: { $0.freshness(at: now) == "STALE" || $0.freshness(at: now) == "RESET_PENDING" }) ? "自动 · 有旧值" : busy ? "同步中" : "自动")
                .font(.system(size: 7)).foregroundStyle(palette.secondary.opacity(0.7)).frame(height: 9)
                .help(demo ? "演示模式不读取账户" : "后台自动更新：额度约每 60 秒，余额约每 120 秒；错误时退避重试")
        }.padding(.horizontal, 12).padding(.vertical, 12).frame(width: 88).foregroundStyle(palette.ink)
            .background(LinearGradient(colors: [palette.background, palette.background.opacity(0.975)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 27))
            .overlay(RoundedRectangle(cornerRadius: 27).stroke(palette.border, lineWidth: 1))
            .preferredColorScheme(dark ? .dark : .light)
    }
}

struct RailOptions: View {
    let palette: Palette
    let demo: Bool
    var toggleMode: () -> Void
    var toggleTheme: () -> Void
    var pin: () -> Void
    var connections: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            option(demo ? "查看真实数据" : "设计预览", icon: "circle.lefthalf.filled", action: toggleMode)
            option("切换浅色／深色", icon: "moon", action: toggleTheme)
            option("固定到桌面", icon: "pin", action: pin)
            option("连接设置", icon: "link", action: connections)
            Rectangle().fill(palette.border).frame(height: 1).padding(.vertical, 4)
            option("隐藏竖条", icon: "eye.slash", action: { PanelController.shared.hide() })
            option("退出余量", icon: "power", action: { NSApp.terminate(nil) })
        }.padding(12).frame(width: 190).foregroundStyle(palette.ink)
            .background(palette.background).preferredColorScheme(palette.dark ? .dark : .light)
    }
    private func option(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 15).foregroundStyle(palette.secondary)
                Text(title)
                Spacer()
            }.font(.system(size: 11)).padding(.vertical, 7).padding(.horizontal, 5).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct RailDesignBoard: View {
    let snapshot: QuotaSnapshot
    let demo: Bool
    let now: Date
    var body: some View {
        VStack(alignment: .leading, spacing: 27) {
            HStack {
                VStack(alignment: .leading, spacing: 8) {
                    Text("余量 / COMPACT RAIL").font(.system(size: 23, weight: .medium)).tracking(-0.5)
                    Text(demo ? "88 pt 窄竖条 · 图标外环 · 以下均为演示数据" : "窄竖条 · 真实采集快照 · 不是实时同步验收")
                        .font(.system(size: 11)).foregroundStyle(Color.gray)
                }
                Spacer()
                Text("02").font(.system(size: 26, weight: .ultraLight)).foregroundStyle(Color.gray.opacity(0.6))
            }
            HStack(alignment: .top, spacing: 46) {
                VStack(spacing: 15) {
                    Text("暖白 / LIGHT").font(.system(size: 8, weight: .medium)).tracking(1.5).foregroundStyle(Color.gray)
                    QuotaRail(snapshot: snapshot, demo: demo, dark: false, now: now)
                        .shadow(color: .black.opacity(0.08), radius: 18, y: 10)
                }.frame(width: 112)
                VStack(spacing: 15) {
                    Text("石墨 / DARK").font(.system(size: 8, weight: .medium)).tracking(1.5).foregroundStyle(Color.gray)
                    QuotaRail(snapshot: snapshot, demo: demo, dark: true, now: now)
                        .shadow(color: .black.opacity(0.15), radius: 18, y: 10)
                }.frame(width: 112)
                VStack(alignment: .leading, spacing: 15) {
                    Text("点击图标，才展开详情").font(.system(size: 9)).foregroundStyle(Color.gray)
                    if let provider = snapshot.providers.first {
                        RailDetails(provider: provider, now: now, palette: Palette(dark: true))
                            .shadow(color: .black.opacity(0.1), radius: 18, y: 10)
                    }
                    VStack(alignment: .leading, spacing: 9) {
                        Text("每个图标，都是一枚余量表。")
                            .font(.system(size: 15, weight: .medium)).foregroundStyle(Color(red: 0.24, green: 0.28, blue: 0.35))
                        Text("平时只占一条窄边。\n颜色辨认服务，圆环读取剩余。\n数值变化才动，静止时保持安静。")
                            .font(.system(size: 11)).lineSpacing(5).foregroundStyle(Color.gray)
                    }.padding(.top, 20)
                }.frame(width: 266, alignment: .leading)
            }
            Text("圆环从 12 点钟方向顺时针表示剩余 · 5h / 7d 保留真实周期 · API 余额采用无比例边框")
                .font(.system(size: 9)).foregroundStyle(Color.gray)
        }.padding(36).frame(width: 654).foregroundStyle(Color(red: 0.16, green: 0.19, blue: 0.25))
            .background(Color(red: 0.925, green: 0.935, blue: 0.945))
    }
}

@MainActor
func exportRingMotion(to destination: URL, now: Date) throws {
    let frames = 60
    guard let output = CGImageDestinationCreateWithURL(destination as CFURL, UTType.gif.identifier as CFString, frames, nil) else {
        throw NSError(domain: "MotionExport", code: 1)
    }
    CGImageDestinationSetProperties(output, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
    for index in 0..<frames {
        let phase: Double
        if index < 8 { phase = 0 }
        else if index <= 20 { phase = Double(index - 8) / 12 }
        else if index < 36 { phase = 1 }
        else if index < 48 { phase = 1 - Double(index - 36) / 12 }
        else { phase = 0 }
        let eased = phase * phase * (3 - 2 * phase)
        var snapshot = QuotaSnapshot.demo(at: now)
        snapshot.providers[0].windows[0].remainingPercent = 68 - 26 * eased
        let renderer = ImageRenderer(content: QuotaRail(snapshot: snapshot, demo: true, dark: true, now: now))
        renderer.scale = 2
        guard let cg = renderer.cgImage else { throw NSError(domain: "MotionExport", code: 2) }
        let delay = index == frames - 1 || index == 35 ? 0.7 : 0.035
        CGImageDestinationAddImage(output, cg, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary)
    }
    guard CGImageDestinationFinalize(output) else { throw NSError(domain: "MotionExport", code: 3) }
    guard let source = CGImageSourceCreateWithURL(destination as CFURL, nil),
          CGImageSourceGetCount(source) == frames,
          let first = CGImageSourceCreateImageAtIndex(source, 0, nil),
          let changed = CGImageSourceCreateImageAtIndex(source, 28, nil),
          let last = CGImageSourceCreateImageAtIndex(source, frames - 1, nil),
          first.width == last.width, first.height == last.height,
          let firstBytes = first.dataProvider?.data, let changedBytes = changed.dataProvider?.data,
          (firstBytes as Data) != (changedBytes as Data) else { throw NSError(domain: "MotionExport", code: 4) }
    let bitmap = NSBitmapImageRep(cgImage: changed)
    if let png = bitmap.representation(using: .png, properties: [:]) {
        try png.write(to: destination.deletingLastPathComponent().appendingPathComponent("motion-changed.png"), options: .atomic)
    }
    let receipt: [String: Any] = ["frames": frames, "pixelWidth": first.width, "pixelHeight": first.height,
        "firstAndChangedDiffer": true, "seamlessRoundTrip": "68 to 42 to 68",
        "kind": "native-rendered interpolation illustration; not a screen recording"]
    try JSONSerialization.data(withJSONObject: receipt, options: .prettyPrinted)
        .write(to: destination.deletingLastPathComponent().appendingPathComponent("motion-receipt.json"), options: .atomic)
}
