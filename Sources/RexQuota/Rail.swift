import AppKit
import Combine
import SwiftUI
import ImageIO
import UniformTypeIdentifiers
import QuotaCore

@MainActor
enum OfficialAssets {
    // Original brand artwork, never recolored/template-rendered.
    static let antigravity = load("antigravity-logo")
    static let grok = load("grok-bot-icon")
    static let chatgpt = load("chatgpt-logo")
    static let chatgptTemplate = loadTemplate("chatgpt-template")
    static let gemini = load("gemini-logo")
    static let qwen = load("qwen-logo")
    static let kimiDark = load("kimi-logo")
    static let kimiLight = load("kimi-logo-light")
    static let zai = load("zai-logo")
    static let minimax = load("minimax-logo")
    static let mimo = load("mimo-logo")
    static let ollamaDark = load("ollama-logo-dark")
    static let ollamaLight = load("ollama-logo-light")
    static let wenyuanPoolDark = load("wenyuan-pool-logo")
    static let wenyuanPoolLight = load("wenyuan-pool-logo-light")
    private static func load(_ name: String) -> NSImage? {
        let url = Bundle.main.url(forResource: name, withExtension: "png")
            ?? Bundle.module.url(forResource: name, withExtension: "png")
        guard let url, let image = NSImage(contentsOf: url) else { return nil }
        image.isTemplate = false
        return image
    }
    private static func loadTemplate(_ name: String) -> NSImage? {
        let url = Bundle.main.url(forResource: name, withExtension: "png")
            ?? Bundle.module.url(forResource: name, withExtension: "png")
        guard let url, let image = NSImage(contentsOf: url) else { return nil }
        image.isTemplate = true
        return image
    }
}

func compactPeriod(_ provider: ProviderSnapshot, now: Date = Date()) -> String {
    if provider.balance != nil {
        if provider.meterKind == .budget, let pct = provider.headlineRemaining(at: now) {
            return "预算 \(Int(pct.rounded()))%"
        }
        return "余额"
    }
    if provider.meterKind == .budget { return "预算" }
    if provider.meterKind == .activity {
        if provider.breakerOpen == true { return "告警" }
        if (provider.requests24h ?? 0) > 0 { return "24h" }
        return provider.status == "LIVE" ? "API" : ""
    }
    if provider.id == "agy" {
        guard let headline = provider.agyDisplayHeadline(at: now) else { return "" }
        switch headline.windowMinutes {
        case 300: return "5h"
        case 10080: return "本周"
        default: return headline.label
        }
    }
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
    case "STALE": return provider.refreshIssue == nil ? "数据已过期" : "上次有效值 · 等待重试"
    case "RESET_PENDING": return "重置待确认"
    case "NEEDS_AUTH": return "需重新登录"
    case "BLOCKED_INPUT": return "缺少输入"
    case "BLOCKED_PERMISSION": return "接入待授权"
    case "UNSUPPORTED": return "接入待验证"
    case "ERROR": return "读取失败"
    default: return "尚未连接"
    }
}

/// Living Horology 0–9 + 42 + 100 precision easter eggs.
/// Triggers strictly on exact single digits (0–9), exact double digits (22–99), 42, and 100
/// so everyday readouts (e.g. 68%, 83%) remain 100% pure and quiet.
enum OpticalEasterEgg: Equatable {
    case eclipse
    case singularity
    case binary(value: Int)
    case triad(value: Int)
    case compass(value: Int)
    case quintet(value: Int)
    case hexa(value: Int)
    case prism(whisper: String)
    case aurum(value: Int)
    case crescendo(value: Int)
    case answer42(whisper: String)
    case fullTide

    var isPrism: Bool {
        if case .prism = self { return true }
        return false
    }

    var isHexa: Bool {
        if case .hexa = self { return true }
        return false
    }

    var isQuintet: Bool {
        if case .quintet = self { return true }
        return false
    }

    var isGoldNumeral: Bool {
        switch self {
        case .aurum: return true
        case .hexa(let v): return v == 66
        case .crescendo(let v): return v == 99
        default: return false
        }
    }

    var whisper: String {
        switch self {
        case .eclipse: return "0 · 日蚀时刻 · 等待额度重置"
        case .singularity: return "1 · 奇点微光 · 仅余星火"
        case .binary(let v): return "\(v) · 双星对位"
        case .triad(let v): return "\(v) · 三分刻痕"
        case .compass(let v): return "\(v) · 四向罗盘"
        case .quintet(let v): return "\(v) · 五瓣表圈"
        case .hexa(let v): return "\(v) · 六棱蜂巢"
        case .prism(let text): return text
        case .aurum(let v): return "\(v) · 鎏金时刻"
        case .crescendo(let v): return "\(v) · 临满张力"
        case .answer42(let text): return text
        case .fullTide: return "100 · 满潮时刻 · 额度已回满"
        }
    }

    static func detect(for provider: ProviderSnapshot, now: Date) -> OpticalEasterEgg? {
        guard provider.status == "LIVE" || provider.status == "SNAPSHOT" else { return nil }
        if let val = provider.headlineRemaining(at: now) {
            let rounded = Int(val.rounded())
            if let matched = matchNumber(rounded, suffix: "剩余 \(rounded)%") {
                return matched
            }
        }
        if let reqs = provider.requests24h, reqs > 0 {
            if let matched = matchNumber(reqs, suffix: "\(reqs) 次调用") {
                return matched
            }
        }
        return nil
    }

    private static func matchNumber(_ n: Int, suffix: String) -> OpticalEasterEgg? {
        switch n {
        case 0: return .eclipse
        case 1: return .singularity
        case 2, 22: return .binary(value: n)
        case 3, 33: return .triad(value: n)
        case 4, 44: return .compass(value: n)
        case 5, 55: return .quintet(value: n)
        case 6, 66: return .hexa(value: n)
        case 7, 77: return .prism(whisper: "七色棱镜 · \(suffix)")
        case 8, 88: return .aurum(value: n)
        case 9, 99: return .crescendo(value: n)
        case 42: return .answer42(whisper: "42 · 万物余量")
        case 100: return .fullTide
        default: return nil
        }
    }
}

/// Soft-cornered hexagonal crystal shape for the 6 / 66 inner dial easter egg.
struct RoundedHexagonShape: Shape {
    var cornerRadius: CGFloat = 3.2
    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        let vertices: [CGPoint] = (0..<6).map { i in
            let angle = CGFloat(i) * (.pi / 3) - (.pi / 2)
            return CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
        }
        var path = Path()
        for i in 0..<6 {
            let prev = vertices[(i + 5) % 6]
            let curr = vertices[i]
            let next = vertices[(i + 1) % 6]
            let v1 = CGPoint(x: prev.x - curr.x, y: prev.y - curr.y)
            let v2 = CGPoint(x: next.x - curr.x, y: next.y - curr.y)
            let len1 = max(1, hypot(v1.x, v1.y))
            let len2 = max(1, hypot(v2.x, v2.y))
            let cr = min(cornerRadius, len1 * 0.35, len2 * 0.35)
            let p1 = CGPoint(x: curr.x + v1.x / len1 * cr, y: curr.y + v1.y / len1 * cr)
            let p2 = CGPoint(x: curr.x + v2.x / len2 * cr, y: curr.y + v2.y / len2 * cr)
            if i == 0 { path.move(to: p1) } else { path.addLine(to: p1) }
            path.addQuadCurve(to: p2, control: curr)
        }
        path.closeSubpath()
        return path
    }
}

/// Four-point sapphire prism diamond used in the header when the Prism Shell activates.
struct PrismDiamondShape: Shape {
    func path(in rect: CGRect) -> Path {
        let cx = rect.midX
        let cy = rect.midY
        let r = min(rect.width, rect.height) / 2
        let k = r * 0.28
        var p = Path()
        p.move(to: CGPoint(x: cx, y: cy - r))
        p.addQuadCurve(to: CGPoint(x: cx + r, y: cy), control: CGPoint(x: cx + k, y: cy - k))
        p.addQuadCurve(to: CGPoint(x: cx, y: cy + r), control: CGPoint(x: cx + k, y: cy + k))
        p.addQuadCurve(to: CGPoint(x: cx - r, y: cy), control: CGPoint(x: cx - k, y: cy + k))
        p.addQuadCurve(to: CGPoint(x: cx, y: cy - r), control: CGPoint(x: cx - k, y: cy - k))
        p.closeSubpath()
        return p
    }
}

/// Luminous sapphire dispersion spectrum (7 hues looping seamlessly, clearly legible on macOS glass).
func prismSpectrumColors(dark: Bool) -> [Color] {
    if dark {
        return [
            Color(red: 0.98, green: 0.44, blue: 0.56),
            Color(red: 0.99, green: 0.68, blue: 0.36),
            Color(red: 0.96, green: 0.88, blue: 0.44),
            Color(red: 0.38, green: 0.89, blue: 0.70),
            Color(red: 0.34, green: 0.78, blue: 0.99),
            Color(red: 0.50, green: 0.58, blue: 0.99),
            Color(red: 0.78, green: 0.50, blue: 0.98),
            Color(red: 0.98, green: 0.44, blue: 0.56)
        ]
    }
    return [
        Color(red: 0.86, green: 0.28, blue: 0.40),
        Color(red: 0.90, green: 0.48, blue: 0.16),
        Color(red: 0.82, green: 0.66, blue: 0.14),
        Color(red: 0.16, green: 0.66, blue: 0.48),
        Color(red: 0.14, green: 0.54, blue: 0.84),
        Color(red: 0.30, green: 0.38, blue: 0.86),
        Color(red: 0.58, green: 0.30, blue: 0.84),
        Color(red: 0.86, green: 0.28, blue: 0.40)
    ]
}

func champagneGoldColors(dark: Bool) -> [Color] {
    if dark {
        return [Color(red: 1.00, green: 0.93, blue: 0.74), Color(red: 0.92, green: 0.75, blue: 0.42)]
    }
    return [Color(red: 0.72, green: 0.50, blue: 0.10), Color(red: 0.50, green: 0.32, blue: 0.05)]
}

struct AgentGlyph: View {
    let id: String
    let color: Color
    var dark: Bool = true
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
                if let image = OfficialAssets.chatgpt {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                } else { Color.clear.help("ChatGPT 官方图标资源缺失") }
            case "agy":
                if let image = OfficialAssets.antigravity {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                } else { Color.clear.help("Antigravity 官方图标资源缺失") }
            case "grok":
                if let image = OfficialAssets.grok {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                } else { Color.clear.help("Grok Bot 官方图标资源缺失") }
            case "deepseek":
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
            case "gemini":
                if let image = OfficialAssets.gemini {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFit().padding(1.2)
                } else { monogramGlyph("G") }
            case "qwen":
                if let image = OfficialAssets.qwen {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFit().padding(1.2)
                } else { monogramGlyph("Q") }
            case "kimi":
                if let image = dark ? OfficialAssets.kimiDark : OfficialAssets.kimiLight {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFit().padding(1.8)
                } else { monogramGlyph("K") }
            case "zai":
                if let image = OfficialAssets.zai {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFit().padding(1.2)
                } else { monogramGlyph("Z") }
            case "minimax":
                if let image = OfficialAssets.minimax {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFit().padding(0.8)
                } else { monogramGlyph("M") }
            case "mimo":
                if let image = OfficialAssets.mimo {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFit().padding(1.8)
                } else { monogramGlyph("m") }
            case "ollama":
                if let image = dark ? OfficialAssets.ollamaDark : OfficialAssets.ollamaLight {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFit().padding(0.8)
                } else { monogramGlyph("O") }
            case "wenqu_pool", "wenyuan_pool":
                if let image = dark ? OfficialAssets.wenyuanPoolDark : OfficialAssets.wenyuanPoolLight {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFit().padding(0.8)
                } else { monogramGlyph("W") }
            default:
                monogramGlyph(providerMonogram(id))
            }
        }.frame(width: 24, height: 24).foregroundStyle(color).accessibilityHidden(true)
    }
    private func monogramGlyph(_ text: String) -> some View {
        Text(text)
            .font(.system(size: text.count > 1 ? 11 : 13.5, weight: .bold, design: .rounded))
            .minimumScaleFactor(0.75)
            .lineLimit(1)
    }
}

private func providerMonogram(_ id: String) -> String {
    let first = id.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1).uppercased()
    return first.isEmpty ? "?" : first
}

// Every independent bucket can be the binding constraint. The icon and the detail list
// must say which one is low instead of only looking at the primary 5h window.
func lowQuotaSummary(_ provider: ProviderSnapshot, now: Date) -> String? {
    let low = provider.lowWindows(at: now)
    guard !low.isEmpty else { return nil }
    let parts = low.map { "\($0.label) " + QuotaFormatting.percent($0.usableRemaining(at: now)) }
    // Prose list; keep the wording short enough for an 88 pt node tooltip.
    return "低额度：" + parts.joined(separator: "、")
}

struct QuotaRing: View {
    let provider: ProviderSnapshot
    let now: Date
    let palette: Palette
    var diameter: CGFloat = 48
    var opticalEasterEggs: Bool = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var fullTideGleamAngle: Double = 0
    @State private var showFullTideGleam = false
    /// One number per provider: AGY shows its weekly pool, everything else its primary window.
    private var value: Double? { provider.headlineRemaining(at: now) }
    private var stale: Bool { provider.freshness(at: now) == "STALE" }
    private var identity: Color { providerColor(provider.id, dark: palette.dark) }
    private var low: Bool { provider.hasLowQuota(at: now) }
    private var easterEgg: OpticalEasterEgg? { opticalEasterEggs ? OpticalEasterEgg.detect(for: provider, now: now) : nil }
    private var tint: Color {
        if let value, value <= 15 { return palette.low }
        return identity
    }
    private var ringGradient: AngularGradient {
        if easterEgg?.isPrism == true {
            return AngularGradient(
                colors: prismSpectrumColors(dark: palette.dark),
                center: .center,
                startAngle: .degrees(0),
                endAngle: .degrees(360)
            )
        }
        if case .aurum = easterEgg {
            let gold = champagneGoldColors(dark: palette.dark)
            return AngularGradient(
                colors: [gold[1], gold[0], tint, gold[0], gold[1]],
                center: .center,
                startAngle: .degrees(0),
                endAngle: .degrees(360)
            )
        }
        return AngularGradient(
            colors: [tint, tint],
            center: .center,
            startAngle: .degrees(0),
            endAngle: .degrees(360)
        )
    }
    private var activeGlowColor: Color {
        if easterEgg?.isPrism == true {
            return prismSpectrumColors(dark: palette.dark).first ?? tint
        }
        if case .aurum = easterEgg {
            return champagneGoldColors(dark: palette.dark).first ?? tint
        }
        return tint
    }
    var body: some View {
        ZStack {
            // Concave horological dial backdrop: morphs to a RoundedHexagon on 6 / 66.
            dialBackdrop

            if let value {
                // Thin quiet track vs bold glowing active arc for unmistakable filled-vs-empty separation.
                Circle().stroke(palette.track, lineWidth: 2.4)
                if value > 0 {
                    if easterEgg?.isQuintet == true {
                        // 5 / 55 Quintet: 5 precision horological bezel segments.
                        quintetRing(fraction: value / 100)
                            .shadow(color: activeGlowColor.opacity(palette.dark ? 0.48 : 0.18), radius: 2.8)
                            .opacity(stale ? 0.45 : 1)
                    } else {
                        Circle().trim(from: 0, to: value / 100)
                            .stroke(ringGradient, style: StrokeStyle(lineWidth: 4.2, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .shadow(color: activeGlowColor.opacity(palette.dark ? 0.48 : 0.18), radius: 2.8)
                            .opacity(stale ? 0.45 : 1)
                            .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.88), value: value)
                    }
                    if easterEgg == .fullTide {
                        // 100% Full Tide: razor-thin top sapphire glint without washing out the full ring.
                        Circle().trim(from: 0.0, to: 0.12)
                            .stroke(
                                LinearGradient(
                                    colors: [.clear, Color.white.opacity(palette.dark ? 0.55 : 0.78), .clear],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                ),
                                style: StrokeStyle(lineWidth: 1.2, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-112))
                    }
                }
                if showFullTideGleam && !reduceMotion {
                    Circle().trim(from: 0, to: 0.18)
                        .stroke(
                            LinearGradient(
                                colors: [Color.clear, Color.white.opacity(palette.dark ? 0.78 : 0.95), Color.clear],
                                startPoint: .leading,
                                endPoint: .trailing
                            ),
                            style: StrokeStyle(lineWidth: 3.6, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90 + fullTideGleamAngle))
                }
            } else if provider.balance != nil {
                // A balance has no denominator; this is an icon frame, never a fabricated progress arc.
                Circle().stroke(identity.opacity(palette.dark ? 0.65 : 0.45), style: StrokeStyle(lineWidth: 1.6))
                Circle().stroke(identity.opacity(palette.dark ? 0.22 : 0.15), style: StrokeStyle(lineWidth: 0.6)).padding(2.4)
            } else if provider.meterKind == .activity && provider.status == "LIVE" {
                if easterEgg?.isPrism == true {
                    Circle().stroke(
                        AngularGradient(colors: prismSpectrumColors(dark: palette.dark), center: .center),
                        style: StrokeStyle(lineWidth: 2.4)
                    )
                    Circle().stroke(
                        AngularGradient(colors: prismSpectrumColors(dark: palette.dark).map { $0.opacity(0.40) }, center: .center),
                        style: StrokeStyle(lineWidth: 0.8)
                    ).padding(2.8)
                } else {
                    let ringTint = provider.breakerOpen == true ? palette.low : identity
                    Circle().stroke(ringTint.opacity(palette.dark ? 0.70 : 0.48), style: StrokeStyle(lineWidth: 1.6))
                    Circle().stroke(ringTint.opacity(palette.dark ? 0.24 : 0.16), style: StrokeStyle(lineWidth: 0.6)).padding(2.5)
                }
            } else {
                Circle().stroke(palette.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [1, 4]))
            }

            AgentGlyph(id: provider.id, color: identity.opacity(stale ? 0.65 : 1), dark: palette.dark)

            // Subtle horological micro-markers for 1, 2/22, 3/33, 4/44, 9/99, 42.
            easterEggMicroAccents

            if provider.id == "agy", let active = provider.agyActiveAccount, active != "default" {
                Circle().fill(Color.orange).frame(width: 6, height: 6)
                    .overlay(Circle().stroke(palette.background, lineWidth: 1.5))
                    .offset(x: -diameter * 0.34, y: diameter * 0.34)
            }
            if stale || low || provider.breakerOpen == true || (value != nil && value! <= 15) {
                Circle().fill(palette.low).frame(width: 5, height: 5)
                    .overlay(Circle().stroke(palette.background, lineWidth: 2))
                    .offset(x: diameter * 0.34, y: diameter * 0.34)
            }
        }.padding(2).frame(width: diameter, height: diameter)
        .onChange(of: value) { oldValue, newValue in
            guard opticalEasterEggs, !reduceMotion,
                  let newValue, Int(newValue.rounded()) == 100,
                  oldValue.map({ Int($0.rounded()) }) != 100 else { return }
            triggerFullTideSweep()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(provider.name)\(provider.id == "agy" ? (provider.agyActiveAccount.map { "（\($0)）" } ?? "") : "") \(value.map(QuotaFormatting.percent) ?? "未接入")\(provider.id == "agy" ? (provider.agyDisplayHeadline(at: now).map { "，\($0.label)额度剩余" } ?? "") : "")")
    }

    @ViewBuilder
    private var dialBackdrop: some View {
        let baseWell = palette.dark ? Color.black.opacity(0.24) : Color.white.opacity(0.76)
        let fillGradient = RadialGradient(
            colors: palette.dark
                ? [identity.opacity(0.12), Color.clear]
                : [Color.white.opacity(0.86), identity.opacity(0.06)],
            center: .center,
            startRadius: 2,
            endRadius: diameter * 0.40
        )
        let rimColor: Color = {
            if case .aurum = easterEgg {
                return champagneGoldColors(dark: palette.dark)[0].opacity(palette.dark ? 0.58 : 0.48)
            }
            if easterEgg?.isHexa == true {
                return identity.opacity(palette.dark ? 0.54 : 0.38)
            }
            return palette.dark ? Color.clear : Color.black.opacity(0.05)
        }()
        if easterEgg?.isHexa == true {
            ZStack {
                RoundedHexagonShape(cornerRadius: 3.4).fill(baseWell)
                RoundedHexagonShape(cornerRadius: 3.4).fill(fillGradient)
            }
            .overlay(RoundedHexagonShape(cornerRadius: 3.4).stroke(rimColor, lineWidth: 1.0))
            .padding(6.2)
        } else {
            ZStack {
                Circle().fill(baseWell)
                Circle().fill(fillGradient)
            }
            .overlay(Circle().stroke(rimColor, lineWidth: (easterEgg?.isGoldNumeral == true) ? 0.9 : 0.5))
            .padding(7)
        }
    }

    private func quintetRing(fraction: Double) -> some View {
        let clamped = max(0.04, min(1.0, fraction))
        let count = 5
        let gap = 0.022
        let seg = max(0.008, (clamped - gap * Double(count - 1)) / Double(count))
        return ZStack {
            ForEach(0..<count, id: \.self) { idx in
                let start = Double(idx) * (seg + gap)
                let end = min(clamped, start + seg)
                if end > start {
                    Circle().trim(from: start, to: end)
                        .stroke(ringGradient, style: StrokeStyle(lineWidth: 4.2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
            }
        }
    }

    @ViewBuilder
    private var easterEggMicroAccents: some View {
        let jewel = palette.dark ? Color.white.opacity(0.88) : identity.opacity(0.90)
        let r = diameter * 0.45
        switch easterEgg {
        case .singularity:
            Circle().fill(jewel).frame(width: 2.8, height: 2.8)
                .shadow(color: jewel.opacity(0.75), radius: 2)
                .offset(y: -r)
        case .binary:
            Group {
                Circle().fill(jewel).frame(width: 2.4, height: 2.4).offset(y: -r)
                Circle().fill(jewel).frame(width: 2.4, height: 2.4).offset(y: r)
            }
        case .triad:
            ForEach(0..<3, id: \.self) { i in
                let a = Double(i) * (2 * .pi / 3) - (.pi / 2)
                Circle().fill(jewel).frame(width: 2.3, height: 2.3)
                    .offset(x: cos(a) * r, y: sin(a) * r)
            }
        case .compass:
            ForEach(0..<4, id: \.self) { i in
                let a = Double(i) * (.pi / 2) - (.pi / 2)
                Rectangle().fill(jewel).frame(width: 2.4, height: 2.4)
                    .rotationEffect(.degrees(45))
                    .offset(x: cos(a) * r, y: sin(a) * r)
            }
        case .crescendo:
            if let v = value, v > 0 {
                let tipAngle = (v / 100.0) * 2 * .pi - (.pi / 2)
                Circle().fill(Color.white.opacity(palette.dark ? 0.94 : 0.95))
                    .frame(width: 3.2, height: 3.2)
                    .shadow(color: tint.opacity(0.9), radius: 2.5)
                    .offset(x: cos(tipAngle) * r, y: sin(tipAngle) * r)
            }
        case .answer42:
            Group {
                PrismDiamondShape().fill(jewel).frame(width: 4.4, height: 4.4)
                    .offset(x: -diameter * 0.34, y: -diameter * 0.34)
                PrismDiamondShape().fill(jewel).frame(width: 4.4, height: 4.4)
                    .offset(x: diameter * 0.34, y: -diameter * 0.34)
            }
        default:
            EmptyView()
        }
    }

    private func triggerFullTideSweep() {
        fullTideGleamAngle = 0
        showFullTideGleam = true
        withAnimation(.easeInOut(duration: 0.9)) {
            fullTideGleamAngle = 360
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(950))
            showFullTideGleam = false
        }
    }
}

struct RailDetails: View {
    let provider: ProviderSnapshot
    var keyStore: QuotaStore? = nil
    let now: Date
    let palette: Palette
    var opticalEasterEggs: Bool = true
    var previewStatic: Bool = false
    var previewLocalUsage: CLIUsageDetail? = nil
    @State private var topUpIssue: String?
    @State private var selectedAgyAccountID: String?
    @State private var agySwitchMessage: String?
    @State private var budgetCurrencyCNY: Bool?
    @State private var budgetInput: String = ""
    @State private var budgetSaving: Bool = false
    @State private var budgetFeedback: String?
    @State private var liveProviderOverride: ProviderSnapshot?
    private static let budgetCNYRate: Double = 7.2
    private static let domesticCNYProviders: Set<String> = ["deepseek", "qwen", "kimi", "zai", "minimax", "mimo"]
    private static let nonBudgetProviders: Set<String> = ["agy", "ollama", "codex", "claude"]
    private var baseProvider: ProviderSnapshot { liveProviderOverride ?? provider }
    private var supportsBudgetControl: Bool {
        !Self.nonBudgetProviders.contains(baseProvider.id) && baseProvider.status != "DEMO"
    }
    private var isCNYMode: Bool {
        budgetCurrencyCNY ?? Self.domesticCNYProviders.contains(baseProvider.id)
    }
    private var effectiveProvider: ProviderSnapshot {
        let current = baseProvider
        guard current.id == "agy",
              let accounts = current.agyAccounts,
              !accounts.isEmpty else { return current }
        let targetID = selectedAgyAccountID ?? current.agyActiveAccount ?? accounts.first?.id
        guard let matched = accounts.first(where: { $0.id == targetID }) else { return current }
        var copy = ProviderSnapshot(
            id: current.id, name: current.name, status: matched.status,
            source: matched.source, observedAt: matched.observedAt, note: matched.note,
            windows: matched.windows
        )
        copy.agyObservation = current.agyObservation
        copy.agyModel = matched.agyModel ?? current.agyModel
        copy.agyIssues = matched.agyIssues
        copy.agyAccounts = accounts
        copy.agyActiveAccount = current.agyActiveAccount
        copy.agyFailoverNote = current.agyFailoverNote
        return copy
    }
    // Low independent buckets (for example an exhausted Gemini 4 Argon weekly quota)
    // are shown first and in amber instead of being buried below healthy rows.
    private var secondaryWindows: [QuotaWindow] {
        // AGY has no single primary window; the big number is a derived headline, so every
        // observed bucket stays listed rather than hiding one behind it.
        let active = effectiveProvider
        let rest = active.id == "agy" ? active.windows : active.windows.filter { $0.id != active.primary?.id }
        return rest.enumerated().sorted { left, right in
            let leftValue = left.element.usableRemaining(at: now)
            let rightValue = right.element.usableRemaining(at: now)
            let leftLow = leftValue.map { $0 < LowQuota.threshold } ?? false
            let rightLow = rightValue.map { $0 < LowQuota.threshold } ?? false
            if leftLow != rightLow { return leftLow }
            if leftLow, rightLow { return (leftValue ?? 100) < (rightValue ?? 100) }
            return left.offset < right.offset
        }.map(\.element)
    }
    private var lowSummary: String? { lowQuotaSummary(baseProvider, now: now) }
    /// Spend rate from recorded balances. Says "观察中" while there is no usable
    /// interval, so a single reading is never shown as a rate.
    private var deepSeekSpendLine: String {
        let current = baseProvider
        let symbol = current.currency == "USD" ? "$" : "¥"
        guard current.freshness(at: now) == "LIVE",
              let spend = keyStore?.deepSeekSpend(currency: current.currency, at: now) else {
            return "消耗速度：观察中，需要同一凭据和币种下的有效余额读数"
        }
        if spend.isFlat { return "消耗速度：近 \(Int(spend.observedDays.rounded())) 天余额未变动" }
        return "消耗速度：约 \(BalanceHistory.spendDescription(spend, symbol: symbol)) · 依据 \(spend.readingCount) 次余额读数"
    }
    // A popover cannot rely on whatever wallpaper is behind the glass. This keeps the
    // native frosted blur but pins the surface tone so grey text has a stable contrast.
    private var surface: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 22, style: .continuous).fill(palette.dark ? Material.thickMaterial : Material.regularMaterial)
            RoundedRectangle(cornerRadius: 22, style: .continuous).fill(palette.surface)
        }
    }
    var body: some View {
        Group {
            if previewStatic {
                detailContent
            } else {
                ScrollView { detailContent }.frame(width: 286, height: 540)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .background { surface }
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(palette.border, lineWidth: 1))
        .preferredColorScheme(palette.dark ? .dark : .light)
        .onReceive(
            keyStore.map {
                Publishers.Merge(
                    $0.$kernelState.map { _ in () },
                    $0.$snapshot.map { _ in () }
                ).eraseToAnyPublisher()
            } ?? Empty<Void, Never>().eraseToAnyPublisher()
        ) { _ in
            guard let store = keyStore else { return }
            if let latest = store.displaySnapshot.providers.first(where: { $0.id == provider.id }) {
                liveProviderOverride = latest
            }
        }
        .onChange(of: provider) { _, updated in
            liveProviderOverride = updated
        }
    }
    private var detailContent: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 12) {
                QuotaRing(provider: baseProvider, now: now, palette: palette, diameter: 48, opticalEasterEggs: opticalEasterEggs)
                VStack(alignment: .leading, spacing: 3) {
                    Text(baseProvider.name).font(.system(size: 17, weight: .semibold))
                    Text(railStatus(effectiveProvider, now: now)).font(.system(size: 11)).foregroundStyle(palette.secondary)
                }
                Spacer(minLength: 0)
            }
            if provider.id == "agy", let accounts = provider.agyAccounts, accounts.count > 1 {
                VStack(alignment: .leading, spacing: 7) {
                    if let note = provider.agyFailoverNote, !note.isEmpty {
                        Text(note)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(note.contains("冷却中") ? palette.low : palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    let currentID = selectedAgyAccountID ?? provider.agyActiveAccount ?? accounts.first?.id
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(accounts) { acct in
                                agyAccountChip(acct, currentID: currentID)
                            }
                        }
                    }
                    if let rot = provider.agyRotation {
                        if let target = rot.suggestedTarget, let reason = rot.suggestedReason {
                            HStack(spacing: 8) {
                                Text(reason)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(palette.low)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 4)
                                Button {
                                    selectedAgyAccountID = target
                                    do {
                                        if let keyStore { try keyStore.preferAgyAccount(target) }
                                        else { try AntigravityAccountControl.setPreferredAccount(target) }
                                        agySwitchMessage = "已按轮换建议切至 \(target)（clagy 与 agy-run auto 同步生效）"
                                    } catch {
                                        agySwitchMessage = "切换失败：\(error.localizedDescription)"
                                    }
                                } label: {
                                    Text("切到 \(target)")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(palette.ink)
                                        .padding(.horizontal, 8).padding(.vertical, 4)
                                        .background(palette.accent.opacity(0.16), in: Capsule())
                                        .overlay(Capsule().stroke(palette.accent.opacity(0.45), lineWidth: 1))
                                }.buttonStyle(.plain)
                            }
                            .padding(.horizontal, 9).padding(.vertical, 7)
                            .background(palette.inset, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        let modeLabel = rot.mode == "auto" ? "全自动" : "提醒确认"
                        let footer = "轮换规则：≤ \(rot.thresholdPct)% \(modeLabel)" + (rot.lastSwapText.map { " · " + $0 } ?? "")
                        Text(footer)
                            .font(.system(size: 9.5))
                            .foregroundStyle(palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let msg = agySwitchMessage {
                        Text(msg)
                            .font(.system(size: 10))
                            .foregroundStyle(palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            let shownProvider = effectiveProvider
            let agyHeadline = shownProvider.id == "agy" ? shownProvider.agyDisplayHeadline(at: now) : nil
            let headlineSubtitle: String = {
                if shownProvider.balance != nil {
                    if shownProvider.meterKind == .budget, let pct = shownProvider.headlineRemaining(at: now) {
                        return "可用余额 · 预算剩 \(Int(pct.rounded()))%"
                    }
                    return "可用余额"
                }
                if shownProvider.meterKind == .budget { return "24h 预算剩余" }
                if shownProvider.meterKind == .activity {
                    if shownProvider.breakerOpen == true { return "熔断器开启" }
                    if (shownProvider.requests24h ?? 0) > 0 { return "近 24h 调用" }
                    return shownProvider.status == "LIVE" ? "已连接 · 无配额上限" : "尚未连接"
                }
                if shownProvider.id == "agy" { return agyHeadline.map { "\($0.label)额度剩余" } ?? "额度概览" }
                return "剩余额度"
            }()
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(remainingText(shownProvider, now: now)).font(.system(size: 32, weight: .medium, design: .rounded)).monospacedDigit()
                Text(headlineSubtitle)
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(palette.secondary)
            }
            if shownProvider.budgetLimitUSD != nil || (shownProvider.requests24h ?? 0) > 0 || shownProvider.breakerOpen == true {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("clhub 路由状态")
                            .font(.system(size: 9, weight: .semibold)).tracking(1.0)
                            .foregroundStyle(palette.secondary)
                        Spacer(minLength: 4)
                        if shownProvider.breakerOpen == true {
                            Text("熔断中")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(palette.low)
                        } else if let reqs = shownProvider.requests24h, reqs > 0 {
                            Text("近 24h \(reqs) 次")
                                .font(.system(size: 9.5, weight: .medium)).monospacedDigit()
                                .foregroundStyle(palette.secondary)
                        }
                    }
                    if let limit = shownProvider.budgetLimitUSD, limit > 0 {
                        let spent = shownProvider.budgetSpent24hUSD ?? 0
                        Text(String(format: "24h 预算 $%.2f / $%.2f", spent, limit))
                            .font(.system(size: 11, weight: .medium)).monospacedDigit()
                            .foregroundStyle(palette.ink)
                    }
                    if shownProvider.breakerOpen == true,
                       let store = keyStore,
                       store.kernelState.canMutate {
                        Button {
                            store.resetKernelBreaker()
                        } label: {
                            Text("复位熔断器")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(palette.ink)
                                .padding(.horizontal, 9).padding(.vertical, 4)
                                .background(palette.low.opacity(0.18), in: Capsule())
                                .overlay(Capsule().stroke(palette.low.opacity(0.45), lineWidth: 0.75))
                        }
                        .buttonStyle(.plain)
                        .help("通过 POST /v1/control/breaker/reset 复位熔断器")
                    }
                }
                .padding(.horizontal, 11).padding(.vertical, 9)
                .background(palette.inset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            if supportsBudgetControl {
                providerBudgetControlCard(shownProvider)
            }
            if provider.refreshIssue != nil {
                Button { PanelController.shared.showSettings() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: provider.id == "deepseek" ? "key" : "gearshape")
                            .font(.system(size: 10, weight: .semibold))
                        Text(provider.id == "deepseek" ? "保存 DeepSeek 密钥" : "打开设置")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(palette.ink)
                    .padding(.horizontal, 11).padding(.vertical, 6)
                    .background(palette.accent.opacity(0.10), in: Capsule())
                    .overlay(Capsule().stroke(palette.accent.opacity(0.32), lineWidth: 1))
                }.buttonStyle(.plain)
                    .help("打开设置；DeepSeek 余额读取需要本机保存的官方 API 密钥")
            }
            if let window = baseProvider.primary, baseProvider.meterKind != .budget {
                VStack(alignment: .leading, spacing: 3) {
                    Text(window.label).font(.system(size: 12, weight: .medium))
                    Text(QuotaFormatting.resetDescription(window.resetsAt, now: now))
                        .font(.system(size: 11)).foregroundStyle(palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if baseProvider.meterKind != .budget {
                Text(baseProvider.balance != nil ? "API 余额按账户金额展示" : baseProvider.id == "agy" ? baseProvider.agySummary : baseProvider.note)
                    .font(.system(size: 11)).foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if provider.id == "deepseek" {
                // A rate from recorded balances, never a token estimate: the official
                // endpoint reports money only, so any token figure would be fabricated.
                Text(deepSeekSpendLine)
                    .font(.system(size: 11)).foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if provider.id == "agy", let third = shownProvider.agyThirdPartyWeekly {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Claude/GPT 本周剩余").font(.system(size: 12, weight: .medium))
                        Spacer(minLength: 6)
                        Text(QuotaFormatting.percent(third.usableRemaining(at: now)))
                            .font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit()
                    }
                    Text(third.resetsAt == nil ? "本周尚未使用，额度未开始计时" : QuotaFormatting.resetDescription(third.resetsAt, now: now))
                        .font(.system(size: 10)).foregroundStyle(palette.secondary)
                    if let accounts = provider.agyAccounts, accounts.count > 1 {
                        // Each account has its own pool; an unused one is easy to waste.
                        Text(accounts.map { acct in
                            "\(acct.id) " + (ProviderSnapshot.agyThirdPartyWeekly(in: acct.windows).map { QuotaFormatting.percent($0.usableRemaining(at: now)) } ?? "—")
                        }.joined(separator: " · "))
                            .font(.system(size: 10)).foregroundStyle(palette.secondary)
                    }
                }
                .padding(.horizontal, 11).padding(.vertical, 9)
                .background(palette.inset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            if let headline = agyHeadline {
                VStack(alignment: .leading, spacing: 3) {
                    Text("取数规则").font(.system(size: 12, weight: .medium))
                    Text(headline.agyExplanation(configuredModel: effectiveProvider.agyModel) + "；分组与周期不换算")
                        .font(.system(size: 10)).foregroundStyle(palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 11).padding(.vertical, 9)
                .background(palette.inset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            if AppDistribution.supportsExternalBilling, ProviderLinks.topUpURL(for: provider.id) != nil {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Button(action: openTopUp) {
                            HStack(spacing: 6) {
                                Image(systemName: "creditcard").font(.system(size: 10))
                                Text(ProviderLinks.isWenQuPool(provider.id) ? "充值余额" : "去开放平台充值").font(.system(size: 11))
                                Image(systemName: "arrow.up.right").font(.system(size: 8))
                            }
                            .fontWeight(.semibold)
                            .foregroundStyle(palette.ink)
                            .padding(.horizontal, 11).padding(.vertical, 6)
                            .background(palette.accent.opacity(0.10), in: Capsule())
                            .overlay(Capsule().stroke(palette.accent.opacity(0.32), lineWidth: 1))
                        }.buttonStyle(.plain)
                            .help(ProviderLinks.isWenQuPool(provider.id) ? "在浏览器打开问渠算力池充值，完成后切回自动刷新余额" : "在浏览器打开 DeepSeek 开放平台「充值」页；登录后可用支付宝/微信扫码支付")
                        if let redeemURL = ProviderLinks.redeemURL(for: provider.id) {
                            Button {
                                AppDelegate.store?.recordExternalBillingLaunch()
                                if NSWorkspace.shared.open(redeemURL) {
                                    topUpIssue = nil
                                } else {
                                    topUpIssue = "未能打开浏览器，可手动访问 " + redeemURL.absoluteString
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "ticket").font(.system(size: 9.5))
                                    Text("兑换码").font(.system(size: 11, weight: .medium))
                                }
                                .foregroundStyle(palette.secondary)
                                .padding(.horizontal, 9).padding(.vertical, 6)
                                .background(palette.inset, in: Capsule())
                                .overlay(Capsule().stroke(palette.border, lineWidth: 1))
                            }.buttonStyle(.plain)
                                .help("在浏览器打开问渠算力池兑换码核销页，完成后切回自动刷新余额")
                        }
                    }
                    if let topUpIssue {
                        Text(topUpIssue).font(.system(size: 10)).foregroundStyle(palette.low)
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                }
            }
            if let lowSummary {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 9, weight: .semibold))
                    Text(lowSummary).font(.system(size: 11, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }.foregroundStyle(palette.low)
            }
            if AppDistribution.supportsExternalBilling,
               ["claude", "codex", "agy"].contains(provider.id),
               (lowSummary != nil || (effectiveProvider.headlineRemaining(at: now) ?? 100) <= 15) {
                let poolState = WenQuFailoverState.evaluate(providers: AppDelegate.store?.snapshot.providers ?? [])
                switch poolState {
                case .unconfigured:
                    Button {
                        let url = ProviderLinks.wenquPoolDocs(from: provider.id)
                        _ = NSWorkspace.shared.open(url)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "bolt.shield").font(.system(size: 9.5))
                            Text("配置国产备用通道").font(.system(size: 10.5, weight: .medium))
                            Image(systemName: "arrow.up.right").font(.system(size: 8))
                        }
                        .foregroundStyle(palette.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("查看问渠算力池接入说明（支持 DeepSeek / GLM / Kimi 按量计费）")
                case .healthy(let balanceText):
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark.shield").font(.system(size: 9.5))
                        Text("问渠备用余额 \(balanceText)").font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(palette.secondary)
                    .help("当前已配置问渠算力池且余额充足，可随时切至备用通道")
                case .lowBalance:
                    Button {
                        AppDelegate.store?.recordExternalBillingLaunch()
                        let url = ProviderLinks.wenquPoolFailover(from: provider.id)
                        _ = NSWorkspace.shared.open(url)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "creditcard").font(.system(size: 9.5))
                            Text("问渠余额不足，去充值").font(.system(size: 10.5, weight: .medium))
                            Image(systemName: "arrow.up.right").font(.system(size: 8))
                        }
                        .foregroundStyle(palette.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("打开问渠算力池充值，完成后切回自动刷新余额")
                }
            }
            if provider.id == "agy", provider.agyObservation == true, provider.windows.isEmpty, provider.agyIssues?.isEmpty != false {
                Text("本次没有额度明细")
                    .font(.system(size: 11)).foregroundStyle(palette.secondary)
            }
            if !secondaryWindows.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text(provider.id == "agy" ? "本次额度明细（不代表模型权限）" : "其他额度池").font(.system(size: 9, weight: .semibold)).tracking(1.2)
                        .foregroundStyle(palette.secondary)
                    ForEach(secondaryWindows) { window in
                        let remaining = window.usableRemaining(at: now)
                        let low = remaining.map { $0 < LowQuota.threshold } ?? false
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(window.label)
                                    .font(.system(size: 12, weight: low ? .semibold : .regular))
                                    .foregroundStyle(low ? palette.low : palette.ink.opacity(0.88))
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 6)
                                Text(window.disabled == true ? "停用" : QuotaFormatting.percent(remaining))
                                    .font(.system(size: 12, weight: .medium)).monospacedDigit()
                                    .foregroundStyle(low ? palette.low : palette.ink)
                            }
                            Text(window.disabled == true ? "窗口停用，含义未确认 · 原始数值 " + QuotaFormatting.percent(window.remainingPercent) : QuotaFormatting.resetDescription(window.resetsAt, now: now))
                                .font(.system(size: 10)).foregroundStyle(palette.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.horizontal, 11).padding(.vertical, 10)
                .background(palette.inset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            if !provider.note.isEmpty, provider.primary != nil {
                Text(provider.note).font(.system(size: 11)).foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if provider.id == "agy", let issues = provider.agyIssues, !issues.isEmpty {
                Text("部分记录无效：" + issues.joined(separator: "；"))
                    .font(.system(size: 10)).foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let detail = previewLocalUsage ?? keyStore?.burnRateReport?.detail(forProviderID: provider.id) {
                providerLocalUsageCard(detail)
            }
            if opticalEasterEggs, let egg = OpticalEasterEgg.detect(for: effectiveProvider, now: now) {
                HStack(spacing: 6) {
                    if egg.isPrism {
                        Circle()
                            .fill(AngularGradient(colors: prismSpectrumColors(dark: palette.dark), center: .center))
                            .frame(width: 6, height: 6)
                    } else {
                        Image(systemName: "sparkle")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(palette.accent)
                    }
                    Text(egg.whisper)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(palette.secondary)
                }
            }
            Rectangle().fill(palette.border).frame(height: 1)
            VStack(alignment: .leading, spacing: 6) {
                Text("来源 · " + (provider.source.isEmpty ? "尚未接入" : provider.source))
                if let observedAt = provider.observedAt {
                    Text("采集于 " + Date(timeIntervalSince1970: observedAt).formatted(date: .omitted, time: .standard))
                }
                if provider.status == "DEMO" { Text("设计演示，不代表实际账户额度").foregroundStyle(palette.low) }
                if let issue = provider.refreshIssue { Text(issue).foregroundStyle(palette.low) }
            }.font(.system(size: 10)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(20).frame(width: 286).foregroundStyle(palette.ink)
    }
    @ViewBuilder
    private func agyAccountChip(_ acct: AgyAccountSnapshot, currentID: String?) -> some View {
        let isSelected = acct.id == currentID
        let isDisabled = acct.disabled == true
        let needsAuth = acct.status == "NEEDS_AUTH"
        let cooling = (acct.coolingModels ?? [:]).filter { $0.value > now.timeIntervalSince1970 }
        let isCooling = (acct.cooldownUntil ?? 0) > now.timeIntervalSince1970
        let dotColor: Color = isDisabled ? palette.secondary.opacity(0.25) : (needsAuth ? palette.low : (acct.isActive ? .green : (isCooling ? palette.low : palette.secondary.opacity(0.45))))
        let chipTitle: String = {
            if isDisabled {
                if let lbl = acct.labelNote, !lbl.isEmpty { return "\(acct.id) · \(lbl)" }
                return "\(acct.id) (停用)"
            }
            if needsAuth { return "\(acct.id) · 需重登" }
            if let lbl = acct.labelNote, !lbl.isEmpty { return "\(acct.id) · \(lbl)" }
            return acct.id
        }()
        let helpText: String = {
            if needsAuth { return "\(chipTitle)：登录已过期，需重新登录" }
            if cooling.isEmpty { return "\(chipTitle)：没有模型在冷却" }
            return "\(chipTitle) 冷却中的模型：" + cooling.keys.sorted().joined(separator: "、")
        }()
        Button {
            selectedAgyAccountID = acct.id
            do {
                if let keyStore { try keyStore.preferAgyAccount(acct.id) }
                else { try AntigravityAccountControl.setPreferredAccount(acct.id) }
                agySwitchMessage = "已切换优先账号为 \(acct.id)（clagy 与 agy-run auto 同步生效）"
            } catch {
                agySwitchMessage = "切换失败：\(error.localizedDescription)"
            }
        } label: {
            HStack(spacing: 4) {
                Circle().fill(dotColor).frame(width: 5, height: 5)
                Text(chipTitle).font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1)
            }
            .padding(.horizontal, 9).padding(.vertical, 4)
            .foregroundStyle(isDisabled ? palette.secondary.opacity(0.6) : (isSelected ? palette.ink : palette.secondary))
            .background(isSelected ? palette.accent.opacity(0.14) : palette.inset, in: Capsule())
            .overlay(Capsule().stroke(isSelected ? palette.accent.opacity(0.42) : palette.border, lineWidth: 1))
        }.buttonStyle(.plain)
            .help(helpText)
    }

    private func openTopUp() {
        guard let url = ProviderLinks.topUpURL(for: provider.id) else { return }
        if ProviderLinks.isWenQuPool(provider.id) {
            AppDelegate.store?.recordExternalBillingLaunch()
        }
        if NSWorkspace.shared.open(url) {
            topUpIssue = nil
        } else {
            topUpIssue = "未能打开浏览器，可手动访问 " + url.absoluteString
        }
    }

    @ViewBuilder
    private func providerBudgetControlCard(_ shownProvider: ProviderSnapshot) -> some View {
        let canMutate = keyStore?.kernelState.canMutate == true
        let cny = isCNYMode
        let symbol = cny ? "¥" : "$"
        let presets: [Double] = cny ? [10, 30, 50] : [1, 5, 10]
        let currentLimitUSD = shownProvider.budgetLimitUSD
        let currentSpentUSD = shownProvider.budgetSpent24hUSD ?? 0
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                Text("每日预算上限（24h）")
                    .font(.system(size: 9.5, weight: .semibold)).tracking(0.8)
                    .foregroundStyle(palette.secondary)
                Spacer(minLength: 4)
                if canMutate {
                    HStack(spacing: 2) {
                        currencyPill(title: "$", active: !cny) {
                            budgetCurrencyCNY = false
                            syncBudgetInputField(limitUSD: currentLimitUSD, cny: false)
                        }
                        currencyPill(title: "¥", active: cny) {
                            budgetCurrencyCNY = true
                            syncBudgetInputField(limitUSD: currentLimitUSD, cny: true)
                        }
                    }
                    .padding(2)
                    .background(palette.background.opacity(palette.dark ? 0.45 : 0.65), in: Capsule())
                }
            }
            if let limit = currentLimitUSD, limit > 0 {
                let ratio = min(1.0, max(0.0, currentSpentUSD / limit))
                VStack(alignment: .leading, spacing: 4) {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(palette.track)
                            Capsule()
                                .fill(ratio >= 0.8 ? palette.low : providerColor(provider.id, dark: palette.dark))
                                .frame(width: proxy.size.width * ratio)
                        }
                    }
                    .frame(height: 4)
                    if cny {
                        Text(String(format: "已用约 ¥%.1f / 上限 ¥%.1f（$%.2f）", currentSpentUSD * Self.budgetCNYRate, limit * Self.budgetCNYRate, limit))
                            .font(.system(size: 10.5, weight: .medium)).monospacedDigit()
                            .foregroundStyle(palette.ink)
                    } else {
                        Text(String(format: "已用 $%.2f / 上限 $%.2f", currentSpentUSD, limit))
                            .font(.system(size: 10.5, weight: .medium)).monospacedDigit()
                            .foregroundStyle(palette.ink)
                    }
                }
            } else {
                Text("未设置上限 · 设置后表盘自动显示剩余 %")
                    .font(.system(size: 10))
                    .foregroundStyle(palette.secondary)
            }
            if canMutate {
                HStack(spacing: 5) {
                    ForEach(presets, id: \.self) { amount in
                        Button {
                            budgetInput = String(format: "%.0f", amount)
                            submitBudget(rawDisplayAmount: amount, cny: cny)
                        } label: {
                            Text("\(symbol)\(Int(amount))")
                                .font(.system(size: 10, weight: .medium)).monospacedDigit()
                                .foregroundStyle(palette.ink)
                                .padding(.horizontal, 8).padding(.vertical, 3.5)
                                .background(palette.background.opacity(palette.dark ? 0.50 : 0.72), in: Capsule())
                                .overlay(Capsule().stroke(palette.border, lineWidth: 0.75))
                        }
                        .buttonStyle(.plain)
                        .disabled(budgetSaving)
                    }
                    Spacer(minLength: 0)
                    if currentLimitUSD != nil {
                        Button {
                            clearBudget()
                        } label: {
                            Text("清除")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(palette.secondary)
                                .padding(.horizontal, 7).padding(.vertical, 3.5)
                                .background(palette.background.opacity(palette.dark ? 0.35 : 0.55), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(budgetSaving)
                        .help("移除该服务的 24h 预算上限，恢复为活跃度展示")
                    }
                }
                HStack(spacing: 6) {
                    HStack(spacing: 3) {
                        Text(symbol)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.secondary)
                        TextField(cny ? "如 30" : "如 5", text: $budgetInput)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11, weight: .medium)).monospacedDigit()
                            .onSubmit { submitBudgetFromTextField(cny: cny) }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(palette.background.opacity(palette.dark ? 0.55 : 0.85), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(palette.border, lineWidth: 0.75))
                    Button {
                        submitBudgetFromTextField(cny: cny)
                    } label: {
                        Text(budgetSaving ? "保存中" : "保存")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(palette.ink)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(palette.accent.opacity(0.18), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(palette.accent.opacity(0.45), lineWidth: 0.75))
                    }
                    .buttonStyle(.plain)
                    .disabled(budgetSaving)
                }
                if cny {
                    Text("按参考汇率 1 USD ≈ 7.2 CNY 折算写入 clhub")
                        .font(.system(size: 9))
                        .foregroundStyle(palette.secondary)
                }
                if let feedback = budgetFeedback {
                    Text(feedback)
                        .font(.system(size: 9.5))
                        .foregroundStyle(feedback.contains("失败") || feedback.contains("请输入") ? palette.low : palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if !previewStatic {
                Text("启动 clhub 内核后可直接在此设置 24h 预算上限")
                    .font(.system(size: 9.5))
                    .foregroundStyle(palette.secondary)
            }
        }
        .padding(.horizontal, 11).padding(.vertical, 10)
        .background(palette.inset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onAppear {
            if budgetInput.isEmpty, let limit = currentLimitUSD, limit > 0 {
                syncBudgetInputField(limitUSD: limit, cny: cny)
            }
        }
    }

    private func currencyPill(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 9.5, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? palette.ink : palette.secondary)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(active ? palette.accent.opacity(0.22) : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func syncBudgetInputField(limitUSD: Double?, cny: Bool) {
        guard let limitUSD, limitUSD > 0 else { return }
        let shown = cny ? (limitUSD * Self.budgetCNYRate) : limitUSD
        budgetInput = shown == floor(shown) ? String(format: "%.0f", shown) : String(format: "%.2f", shown)
    }

    private func submitBudgetFromTextField(cny: Bool) {
        let trimmed = budgetInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let val = Double(trimmed), val.isFinite, val > 0 else {
            budgetFeedback = "请输入大于 0 的数字"
            return
        }
        submitBudget(rawDisplayAmount: val, cny: cny)
    }

    private func submitBudget(rawDisplayAmount: Double, cny: Bool) {
        guard let store = keyStore else { return }
        let usd = cny ? ((rawDisplayAmount / Self.budgetCNYRate) * 10000).rounded() / 10000 : rawDisplayAmount
        budgetSaving = true
        budgetFeedback = nil
        store.setProviderBudget(providerID: provider.id, limitUSD: usd) { result in
            budgetSaving = false
            switch result {
            case .success(let res):
                if let latest = store.displaySnapshot.providers.first(where: { $0.id == provider.id }) {
                    liveProviderOverride = latest
                }
                if let lim = res.limitUSD {
                    budgetFeedback = cny
                        ? String(format: "已保存 ¥%.1f（≈ $%.2f / 24h）", rawDisplayAmount, lim)
                        : String(format: "已保存 $%.2f / 24h", lim)
                } else {
                    budgetFeedback = "已更新预算上限"
                }
            case .failure(let err):
                budgetFeedback = "保存失败：\(err.localizedDescription)"
            }
        }
    }

    private func clearBudget() {
        guard let store = keyStore else { return }
        budgetSaving = true
        budgetFeedback = nil
        store.setProviderBudget(providerID: provider.id, limitUSD: nil) { result in
            budgetSaving = false
            switch result {
            case .success:
                if let latest = store.displaySnapshot.providers.first(where: { $0.id == provider.id }) {
                    liveProviderOverride = latest
                }
                budgetInput = ""
                budgetFeedback = "已清除 24h 预算上限"
            case .failure(let err):
                budgetFeedback = "清除失败：\(err.localizedDescription)"
            }
        }
    }

    @ViewBuilder
    private func providerLocalUsageCard(_ detail: CLIUsageDetail) -> some View {
        let badge = burnStatusBadge(detail.status)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("本机 CLI 用量 · 近 24h")
                    .font(.system(size: 9, weight: .semibold)).tracking(1.0)
                    .foregroundStyle(palette.secondary)
                Spacer(minLength: 4)
                Text("\(detail.requestCount) 次 · \(badge.label)")
                    .font(.system(size: 9.5, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(badge.isWarn ? palette.low : palette.secondary)
            }
            let cachePart = detail.cacheHitPercent.map { " · 缓存命中 \(Int($0.rounded()))%" } ?? ""
            Text("净输入 \(compactTokenCount(detail.freshInput)) · 输出 \(compactTokenCount(detail.billableOutput))\(cachePart)")
                .font(.system(size: 11, weight: .medium)).monospacedDigit()
                .foregroundStyle(palette.ink.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
            if let project = detail.topProject {
                Text("主力项目 · \(project)")
                    .font(.system(size: 10))
                    .foregroundStyle(palette.secondary)
                    .lineLimit(1)
            }
            if let spike = detail.spike {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 8.5, weight: .semibold))
                        Text("近 5m 激增 \(String(format: "%.1f", spike.multiplier))× · \(spike.topProject)")
                            .font(.system(size: 10.5, weight: .semibold))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(palette.low)
                    Text(spike.summary)
                        .font(.system(size: 10))
                        .foregroundStyle(palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 11).padding(.vertical, 10)
        .background(palette.inset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private func cliDisplayName(_ cli: String) -> String {
    switch cli {
    case "claude": return "Claude"
    case "codex": return "Codex"
    case "gemini": return "Gemini"
    case "opencode": return "OpenCode"
    case "grok_cli": return "Grok CLI"
    case "dsh": return "DeepSeek"
    default: return cli
    }
}

private func cliColor(_ cli: String, dark: Bool) -> Color {
    switch cli {
    case "claude": return providerColor("claude", dark: dark)
    case "codex": return providerColor("codex", dark: dark)
    case "gemini": return providerColor("agy", dark: dark)
    case "grok_cli": return providerColor("grok", dark: dark)
    case "dsh": return providerColor("deepseek", dark: dark)
    default: return Palette(dark: dark).accent
    }
}

private func burnStatusBadge(_ status: BurnRateStatus) -> (label: String, isWarn: Bool) {
    switch status {
    case .burn: return ("消耗偏高", true)
    case .watch: return ("偏快", true)
    case .safe: return ("平稳", false)
    case .idle: return ("静默", false)
    }
}

private func compactTokenCount(_ count: Int) -> String {
    if count >= 1_000_000 { return String(format: "%.1fM", Double(count) / 1_000_000.0) }
    if count >= 1_000 { return String(format: "%.1fK", Double(count) / 1_000.0) }
    return "\(count)"
}

struct RailNode: View {
    let provider: ProviderSnapshot
    let now: Date
    let palette: Palette
    var opticalEasterEggs: Bool = true
    var visibilityMode: ProviderVisibilityMode = .auto
    var onSetVisibility: ((ProviderVisibilityMode) -> Void)? = nil
    @State private var hovering = false
    @State private var showDetails = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var easterEgg: OpticalEasterEgg? { opticalEasterEggs ? OpticalEasterEgg.detect(for: provider, now: now) : nil }
    private var helpSuffix: String {
        (thirdPartyText.map { " · " + $0 } ?? "")
            + (lowQuotaSummary(provider, now: now).map { " · " + $0 } ?? "")
            + (easterEgg.map { " · " + $0.whisper } ?? "")
    }
    private var accessibilitySuffix: String { (thirdPartyText.map { "，" + $0 } ?? "") + (lowQuotaSummary(provider, now: now).map { "，" + $0 } ?? "") }
    private var thirdPartyText: String? {
        provider.agyThirdPartyWeekly.map { "Claude/GPT 本周剩余 " + QuotaFormatting.percent($0.usableRemaining(at: now)) }
    }
    var body: some View {
        Button { showDetails.toggle() } label: {
            VStack(spacing: 2) {
                QuotaRing(provider: provider, now: now, palette: palette, opticalEasterEggs: opticalEasterEggs)
                    .scaleEffect(hovering && !reduceMotion ? 1.035 : 1)
                Group {
                    if easterEgg?.isGoldNumeral == true && provider.freshness(at: now) != "STALE" {
                        Text(remainingText(provider, now: now))
                            .foregroundStyle(
                                LinearGradient(
                                    colors: champagneGoldColors(dark: palette.dark),
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    } else {
                        Text(remainingText(provider, now: now))
                            .foregroundStyle(provider.freshness(at: now) == "STALE" ? palette.secondary : palette.ink)
                    }
                }
                    .font(.system(size: 12.5, weight: .medium, design: .rounded)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .contentTransition(.numericText())
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: remainingText(provider, now: now))
                // Name only: the period tag moved to a second line, where "Antigravity" and
                // "本周" both fit without truncating the provider name.
                Text(provider.id == "agy" && provider.freshness(at: now) == "RESET_PENDING" ? "重置待确认" : provider.name)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(palette.ink.opacity(0.84))
                    .lineLimit(1).minimumScaleFactor(0.75)
                let period = compactPeriod(provider, now: now)
                if !period.isEmpty {
                    Text(period).font(.system(size: 7, weight: .medium))
                        .foregroundStyle(palette.secondary).lineLimit(1)
                }
            }.padding(.vertical, 1).frame(width: 64).foregroundStyle(palette.ink)
                .background(palette.ink.opacity(hovering || showDetails ? 0.045 : 0), in: RoundedRectangle(cornerRadius: 18))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .onHover { hovering = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovering)
            .help("\(provider.name) · \(remainingText(provider, now: now)) · \(railStatus(provider, now: now))\(helpSuffix)，点击查看详情")
            .accessibilityLabel("\(provider.name)，\(remainingText(provider, now: now))，\(compactPeriod(provider, now: now))，\(railStatus(provider, now: now))\(accessibilitySuffix)")
            .contextMenu {
                if let onSetVisibility {
                    Section {
                        Button {
                            onSetVisibility(.pinned)
                        } label: {
                            Label(visibilityMode == .pinned ? "已置顶" : "置顶此服务", systemImage: visibilityMode == .pinned ? "checkmark" : "pin")
                        }
                        Button {
                            onSetVisibility(.auto)
                        } label: {
                            Label(visibilityMode == .auto ? "当前：自动显隐" : "自动显隐", systemImage: visibilityMode == .auto ? "checkmark" : "sparkles")
                        }
                    }
                    Section {
                        Button {
                            onSetVisibility(.hidden)
                        } label: {
                            Label("隐藏此服务", systemImage: "eye.slash")
                        }
                    }
                }
            }
            .popover(isPresented: $showDetails, attachmentAnchor: .rect(.bounds), arrowEdge: .leading) {
                RailDetails(provider: provider, keyStore: PanelController.shared.keyStore, now: now, palette: palette, opticalEasterEggs: opticalEasterEggs)
                    .frame(width: 286, height: 540)
            }
            .onChange(of: showDetails) { _, open in PanelController.shared.holdOpen(open) }
    }
}

struct QuotaRail: View {
    let snapshot: QuotaSnapshot
    let demo: Bool
    var easterEggShowcase = false
    let dark: Bool
    let now: Date
    var busy = false
    var message: String? = nil
    var hideDisconnected = false
    var opticalEasterEggs = true
    var providerVisibility: [String: ProviderVisibilityMode] = [:]
    var setProviderVisibility: ((String, ProviderVisibilityMode) -> Void)? = nil
    var kernelSnapshot: KernelHUDSnapshot? = nil
    var kernelCanMutate = false
    var resetKernelBreaker: (() -> Void)? = nil
    var toggleMode: (() -> Void)?
    var toggleEasterEggShowcase: (() -> Void)? = nil
    var toggleTheme: (() -> Void)?
    var refresh: (() -> Void)?
    var pin: (() -> Void)?
    var connections: (() -> Void)?
    // Marketing/support renders use a solid paper surface because ImageRenderer cannot
    // record the behind-window glass; the live app still uses DesktopGlass.
    var previewSolid = false
    @State private var showOptions = false
    @State private var showGlobalUsage = false
    @State private var prismSweepAngle: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var updates = UpdateController.shared
    @ObservedObject private var dockController = PanelController.shared
    private var palette: Palette { Palette(dark: dark) }
    private var popoverEdge: Edge { dockController.dock == .left ? .trailing : .leading }
    private var hasPendingUpdate: Bool { !demo && !previewSolid && updates.pending != nil }
    private var burnReport: BurnRateReport? { (demo || previewSolid) ? nil : dockController.keyStore?.burnRateReport }
    private var effectiveKernelSnapshot: KernelHUDSnapshot? {
        if let kernelSnapshot { return (demo && !previewSolid) ? nil : kernelSnapshot }
        return (demo || previewSolid) ? nil : dockController.keyStore?.kernelState.lastSnapshot
    }
    private var kernelBadges: KernelRailBadges? { effectiveKernelSnapshot?.railBadges() }
    private var hasSpike: Bool { burnReport?.spike != nil }
    private var hasHeaderAlert: Bool { hasSpike || (kernelBadges?.hasAlert == true) }
    private var visibleProviders: [ProviderSnapshot] {
        guard !demo && !previewSolid else { return snapshot.providers }
        var recentActive = Set<String>()
        var alertIDs = Set(effectiveKernelSnapshot?.breakers.openProviders ?? [])
        for provider in snapshot.providers {
            if (provider.requests24h ?? 0) > 0 {
                recentActive.insert(provider.id)
            }
            if provider.breakerOpen == true {
                alertIDs.insert(provider.id)
            }
            if let report = burnReport,
               let detail = report.detail(forProviderID: provider.id),
               detail.requestCount > 0 {
                recentActive.insert(provider.id)
            }
        }
        return ProviderVisibilityPolicy.resolveVisibleProviders(
            snapshot.providers,
            modes: providerVisibility,
            autoHideDisconnected: hideDisconnected,
            recentActiveProviderIDs: recentActive,
            alertProviderIDs: alertIDs
        )
    }
    private var railPrismActive: Bool {
        guard opticalEasterEggs else { return false }
        if easterEggShowcase { return true }
        if visibleProviders.count >= 7 { return true }
        let totalReqs = visibleProviders.reduce(0) { $0 + ($1.requests24h ?? 0) }
        if totalReqs == 7 || totalReqs == 77 { return true }
        return visibleProviders.contains { OpticalEasterEgg.detect(for: $0, now: now)?.isPrism == true }
    }
    // Only a failed read raises the aggregate state; a bucket that is merely due for its next read keeps its value.
    private var hasRefreshIssue: Bool { snapshot.providers.contains { $0.refreshIssue != nil } }
    private var headerOverviewHelp: String {
        if let kb = kernelBadges {
            let spikePrefix = hasSpike ? "检测到近 5m 消耗激增 · " : ""
            return "本机 CLI 与内核总览 · \(spikePrefix)\(kb.tooltipSummary)"
        }
        return hasSpike ? "本机 CLI 总览 · 检测到近 5m 消耗激增" : "本机 CLI 总览（近 24h 跨 CLI 占比与活跃项目）"
    }
    var body: some View {
        VStack(spacing: 9) {
            HStack(spacing: 2) {
                HStack(spacing: 3) {
                    Text("余量").font(.system(size: 11, weight: .medium)).tracking(1).lineLimit(1)
                    if railPrismActive {
                        PrismDiamondShape()
                            .fill(LinearGradient(colors: prismSpectrumColors(dark: dark), startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 7, height: 7)
                            .help("七色棱镜表壳已激活")
                    } else if demo {
                        Circle().fill(Color(red: 0.85, green: 0.60, blue: 0.34)).frame(width: 4, height: 4)
                    }
                }
                .frame(maxWidth: .infinity)
                .overlay { if !previewSolid { RailDragSurface() } }
                if !demo || previewSolid {
                    Button { showGlobalUsage.toggle() } label: {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: "chart.bar.fill")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(hasHeaderAlert ? palette.low : palette.secondary)
                                .frame(width: 28, height: 28)
                            if hasHeaderAlert {
                                Circle().fill(palette.low).frame(width: 4.5, height: 4.5)
                                    .overlay(Circle().stroke(palette.background, lineWidth: 1))
                                    .offset(x: -4, y: 4)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(headerOverviewHelp)
                    .accessibilityLabel(headerOverviewHelp)
                }
            }.frame(height: 28).help(easterEggShowcase ? "数字光学彩蛋预览 · 可随时在底部菜单退出" : demo ? "设计预览 · 以下均为演示数据" : "拖拽移动竖条；点击右侧图标查看本机 CLI 与内核总览")
            VStack(spacing: 3) {
                ForEach(visibleProviders) { provider in
                    RailNode(
                        provider: provider,
                        now: now,
                        palette: palette,
                        opticalEasterEggs: opticalEasterEggs,
                        visibilityMode: providerVisibility[provider.id] ?? .auto,
                        onSetVisibility: (demo || previewSolid) ? nil : setProviderVisibility.map { handler in
                            { mode in handler(provider.id, mode) }
                        }
                    )
                }
            }
            if let kb = kernelBadges, let pill = kb.primaryPill {
                Button { showGlobalUsage.toggle() } label: {
                    HStack(spacing: 3) {
                        Image(systemName: pill.icon)
                            .font(.system(size: 7.5, weight: .semibold))
                        Text(pill.label)
                            .font(.system(size: 8, weight: pill.isAlert ? .semibold : .medium))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .foregroundStyle(pill.isAlert ? palette.low : palette.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .frame(maxWidth: 64)
                    .background(
                        pill.isAlert ? palette.low.opacity(palette.dark ? 0.16 : 0.12) : palette.inset,
                        in: Capsule()
                    )
                    .overlay(
                        Capsule().stroke(
                            pill.isAlert ? palette.low.opacity(0.42) : palette.border,
                            lineWidth: 0.75
                        )
                    )
                }
                .buttonStyle(.plain)
                .help("\(kb.tooltipSummary)（点击查看内核与 CLI 详情）")
                .accessibilityLabel("内核状态：\(pill.label)，\(kb.tooltipSummary)")
            }
            Rectangle().fill(palette.border).frame(width: 30, height: 1)
            HStack(spacing: 6) {
                Button(action: { refresh?() }) {
                    Group {
                        if busy { ProgressView().controlSize(.mini).frame(width: 28, height: 28) }
                        else { Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .medium)).frame(width: 28, height: 28) }
                    }
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(busy).help(message ?? "刷新额度")
                    .accessibilityLabel(busy ? "正在刷新额度" : (message ?? "刷新额度"))
                Button { showOptions.toggle() } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "ellipsis").font(.system(size: 13, weight: .medium)).frame(width: 28, height: 28)
                        if hasPendingUpdate {
                            Circle().fill(palette.accent).frame(width: 5.5, height: 5.5)
                                .overlay(Circle().stroke(palette.background, lineWidth: 1.5))
                                .offset(x: -3, y: 4)
                        }
                    }
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).help(updates.pending.map { "外观与显示 · 发现新版本 v\($0.manifest.version) 可升级" } ?? "外观与显示")
                    .accessibilityLabel(updates.pending.map { "外观与显示，发现新版本 v\($0.manifest.version) 可升级" } ?? "外观与显示")
            }.foregroundStyle(palette.secondary).frame(height: 28)
            Text(easterEggShowcase ? "彩蛋" : demo ? "演示" : busy ? "同步中" : "自动")
                .font(.system(size: 7.5, weight: .medium))
                .foregroundStyle(palette.secondary)
                .frame(height: 9)
                .help(easterEggShowcase ? "数字光学彩蛋试镜模式" : demo ? "演示模式不读取账户" : hasRefreshIssue ? "后台自动更新：额度约每 60 秒，余额约每 120 秒；某来源读取失败时保留上次有效值，并会在一个同步周期内自动重试" : "后台自动更新：额度约每 60 秒，余额约每 120 秒")
        }.padding(.horizontal, 12).padding(.vertical, 12).frame(width: 88).foregroundStyle(palette.ink)
            .background {
                ZStack(alignment: .top) {
                    if previewSolid {
                        RoundedRectangle(cornerRadius: 27, style: .continuous)
                            .fill(LinearGradient(colors: [palette.background, palette.background.opacity(0.975)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    } else {
                        DesktopGlass(dark: dark)
                    }
                    if railPrismActive {
                        // Internal sapphire-glass top refraction aurora (clearly visible on macOS frosted glass).
                        LinearGradient(
                            colors: prismSpectrumColors(dark: dark),
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(height: 58)
                        .mask(
                            LinearGradient(
                                colors: [Color.white, Color.white.opacity(0.38), Color.clear],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .blur(radius: 10)
                        .opacity(dark ? 0.34 : 0.26)
                        .allowsHitTesting(false)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 27, style: .continuous))
            }
            .overlay {
                ZStack {
                    RoundedRectangle(cornerRadius: 27, style: .continuous)
                        .stroke(palette.border, lineWidth: 1)
                    // Sapphire beveled specular rim.
                    RoundedRectangle(cornerRadius: 27, style: .continuous)
                        .stroke(
                            LinearGradient(
                                colors: dark
                                    ? [Color.white.opacity(0.22), Color.white.opacity(0.05), Color.clear, Color.white.opacity(0.08)]
                                    : [Color.white.opacity(0.82), Color.white.opacity(0.18), Color.clear, Color.black.opacity(0.04)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.9
                        )
                    if railPrismActive {
                        // Soft inner prism dispersion halo.
                        RoundedRectangle(cornerRadius: 27, style: .continuous)
                            .stroke(
                                AngularGradient(
                                    colors: prismSpectrumColors(dark: dark),
                                    center: .center,
                                    angle: .degrees(prismSweepAngle)
                                ),
                                lineWidth: 4.2
                            )
                            .blur(radius: 3.0)
                            .opacity(dark ? 0.42 : 0.30)
                            .clipShape(RoundedRectangle(cornerRadius: 27, style: .continuous))
                        // Crisp luminous 2.2pt sapphire prism bezel.
                        RoundedRectangle(cornerRadius: 27, style: .continuous)
                            .stroke(
                                AngularGradient(
                                    colors: prismSpectrumColors(dark: dark),
                                    center: .center,
                                    angle: .degrees(prismSweepAngle)
                                ),
                                lineWidth: 2.2
                            )
                            .opacity(dark ? 0.94 : 0.86)
                    }
                }
                .allowsHitTesting(false)
            }
            .onHover { entering in
                guard entering, railPrismActive, !reduceMotion, !previewSolid else { return }
                withAnimation(.easeInOut(duration: 1.6)) {
                    prismSweepAngle += 360
                }
            }
            // faber-allow: unsized-popover Popover wraps dynamic conditional sections (kernel card, shares, trend, spike); fixed height would clip or pad empty states
            .popover(isPresented: $showGlobalUsage, attachmentAnchor: .rect(.bounds), arrowEdge: popoverEdge) {
                GlobalUsagePopover(
                    report: burnReport,
                    kernelSnapshot: effectiveKernelSnapshot,
                    kernelCanMutate: kernelCanMutate || (dockController.keyStore?.kernelState.canMutate ?? false),
                    resetKernelBreaker: resetKernelBreaker ?? { dockController.keyStore?.resetKernelBreaker() },
                    palette: palette
                )
                .frame(width: 264)
            }
            // faber-allow: unsized-popover Options popover height varies with pending update banner, error details, and optional preview toggle
            .popover(isPresented: $showOptions, attachmentAnchor: .rect(.bounds), arrowEdge: popoverEdge) {
                RailOptions(palette: palette, demo: demo, easterEggShowcase: easterEggShowcase,
                    toggleMode: { showOptions = false; toggleMode?() },
                    toggleEasterEggShowcase: toggleEasterEggShowcase.map { fn in { showOptions = false; fn() } },
                    toggleTheme: { showOptions = false; toggleTheme?() },
                    pin: { showOptions = false; pin?() },
                    connections: { showOptions = false; connections?() })
                .frame(width: 216)
            }
            .onChange(of: showGlobalUsage) { _, open in PanelController.shared.holdOpen(open || showOptions) }
            .onChange(of: showOptions) { _, open in PanelController.shared.holdOpen(open || showGlobalUsage) }
            .preferredColorScheme(dark ? .dark : .light)
    }
}

struct GlobalUsagePopover: View {
    let report: BurnRateReport?
    var kernelSnapshot: KernelHUDSnapshot? = nil
    var kernelCanMutate = false
    var resetKernelBreaker: (() -> Void)? = nil
    let palette: Palette
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("本机 CLI 总览")
                    .font(.system(size: 15, weight: .semibold))
                Text("近 24h")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(palette.secondary)
                Spacer(minLength: 4)
                if let report {
                    let badge = burnStatusBadge(report.status)
                    Text(badge.label)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(badge.isWarn ? palette.low : palette.secondary)
                } else if let kb = kernelSnapshot?.railBadges() {
                    Text(kb.burnStatusLabel)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(kb.isBurnElevated ? palette.low : palette.secondary)
                }
            }
            if let kSnap = kernelSnapshot {
                kernelStatusCard(kSnap)
            }
            if let report, (!report.cliShares.isEmpty || report.spike != nil) {
                VStack(alignment: .leading, spacing: 4) {
                    let hitPart = report.overallCacheHitPercent.map { " · 缓存命中 \(Int($0.rounded()))%" } ?? ""
                    Text("净输入 \(compactTokenCount(report.totalFreshInput24h)) · 输出 \(compactTokenCount(report.totalOutput24h))\(hitPart)")
                        .font(.system(size: 11, weight: .medium)).monospacedDigit()
                        .foregroundStyle(palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("共 \(report.totalRequests24h) 次有效调用 · 纯本地只读统计")
                        .font(.system(size: 10)).monospacedDigit()
                        .foregroundStyle(palette.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(palette.inset, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                if !report.cliShares.isEmpty {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("跨 CLI 占比")
                            .font(.system(size: 9, weight: .semibold)).tracking(0.8)
                            .foregroundStyle(palette.secondary)
                        GeometryReader { proxy in
                            let totalGap = CGFloat(max(0, report.cliShares.count - 1)) * 1.5
                            let usableWidth = max(1, proxy.size.width - totalGap)
                            HStack(spacing: 1.5) {
                                ForEach(report.cliShares, id: \.cli) { item in
                                    let fraction = max(0.03, item.sharePercent / 100.0)
                                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                        .fill(cliColor(item.cli, dark: palette.dark))
                                        .frame(width: max(4, usableWidth * fraction))
                                }
                            }
                        }
                        .frame(height: 6)
                        .clipShape(Capsule())

                        ForEach(report.cliShares.prefix(5), id: \.cli) { item in
                            HStack(spacing: 6) {
                                Circle().fill(cliColor(item.cli, dark: palette.dark)).frame(width: 6, height: 6)
                                Text(cliDisplayName(item.cli)).font(.system(size: 11))
                                Spacer()
                                Text("\(Int(item.sharePercent.rounded()))%")
                                    .font(.system(size: 11, weight: .medium)).monospacedDigit()
                                    .foregroundStyle(palette.secondary)
                            }
                        }
                    }
                }

                if report.dailyTrend7d.contains(where: { $0.weightedUnits > 0 }) {
                    let maxUnits = max(1.0, report.dailyTrend7d.map(\.weightedUnits).max() ?? 1.0)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("近 7 天趋势")
                                .font(.system(size: 9, weight: .semibold)).tracking(0.8)
                                .foregroundStyle(palette.secondary)
                            Spacer()
                            let weekCalls = report.dailyTrend7d.reduce(0) { $0 + $1.requestCount }
                            Text("7d 共 \(weekCalls) 次")
                                .font(.system(size: 9.5)).monospacedDigit()
                                .foregroundStyle(palette.secondary)
                        }
                        HStack(alignment: .bottom, spacing: 5) {
                            ForEach(Array(report.dailyTrend7d.enumerated()), id: \.offset) { _, day in
                                let ratio = day.weightedUnits > 0 ? max(0.12, day.weightedUnits / maxUnits) : 0.05
                                VStack(spacing: 3) {
                                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                        .fill(day.isToday
                                              ? (report.spike != nil ? palette.low : palette.accent)
                                              : (day.weightedUnits > 0 ? palette.secondary.opacity(0.45) : palette.track))
                                        .frame(height: max(2, 28 * ratio))
                                    Text(day.dayLabel)
                                        .font(.system(size: 8, weight: day.isToday ? .semibold : .regular))
                                        .foregroundStyle(day.isToday ? palette.ink : palette.secondary)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                                .help("\(day.dayLabel)：\(day.requestCount) 次调用")
                            }
                        }
                        .frame(height: 42, alignment: .bottom)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(palette.inset, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                if !report.topProjects24h.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("活跃项目 Top \(report.topProjects24h.count)")
                            .font(.system(size: 9, weight: .semibold)).tracking(0.8)
                            .foregroundStyle(palette.secondary)
                        ForEach(report.topProjects24h, id: \.project) { proj in
                            HStack(spacing: 6) {
                                Text(proj.project)
                                    .font(.system(size: 11, weight: .medium))
                                    .lineLimit(1)
                                Text(cliDisplayName(proj.cli))
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(palette.secondary)
                                Spacer(minLength: 4)
                                Text("\(proj.requestCount) 次")
                                    .font(.system(size: 10)).monospacedDigit()
                                    .foregroundStyle(palette.secondary)
                            }
                        }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(palette.inset, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                if let spike = report.spike {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 8.5, weight: .semibold))
                            Text("近 5m 激增 \(String(format: "%.1f", spike.multiplier))× · \(cliDisplayName(spike.topCLI)) @ \(spike.topProject)")
                                .font(.system(size: 10.5, weight: .semibold))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .foregroundStyle(palette.low)
                        Text(spike.summary)
                            .font(.system(size: 10))
                            .foregroundStyle(palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(palette.inset, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            } else {
                Text("近 24h 暂无本机 CLI 会话日志记录。运行 Claude Code、Codex、Gemini CLI、OpenCode、Grok CLI 或 DeepSeek Harness 后会自动汇总。")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(width: 264)
        .foregroundStyle(palette.ink)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous).fill(palette.dark ? Material.thickMaterial : Material.regularMaterial)
                RoundedRectangle(cornerRadius: 18, style: .continuous).fill(palette.surface)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(palette.border, lineWidth: 1))
        .preferredColorScheme(palette.dark ? .dark : .light)
    }

    @ViewBuilder
    private func kernelStatusCard(_ snap: KernelHUDSnapshot) -> some View {
        let kb = snap.railBadges()
        let modeTitle = snap.kernel.mode == .fullBridge ? "clhub 完整内核" : "只读 Sidecar"
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(modeTitle) v\(snap.kernel.version)")
                    .font(.system(size: 9.5, weight: .semibold)).tracking(0.6)
                    .foregroundStyle(palette.secondary)
                Spacer(minLength: 4)
                Text(kb.hasAlert ? "需关注" : "正常")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(kb.hasAlert ? palette.low : palette.accent)
            }

            HStack(spacing: 6) {
                Image(systemName: "flame")
                    .font(.system(size: 9.5))
                    .foregroundStyle(kb.isBurnElevated ? palette.low : palette.secondary)
                    .frame(width: 12)
                Text("速率 · \(kb.burnStatusLabel)")
                    .font(.system(size: 10.5, weight: kb.isBurnElevated ? .semibold : .medium))
                    .foregroundStyle(kb.isBurnElevated ? palette.low : palette.ink)
                Spacer(minLength: 4)
                let hitPart = snap.burnRate.overallCacheHitPercent.map { " · 缓存 \(Int($0.rounded()))%" } ?? ""
                Text("24h \(snap.burnRate.totalRequests24h) 次\(hitPart)")
                    .font(.system(size: 10)).monospacedDigit()
                    .foregroundStyle(palette.secondary)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    let budgetWarn = snap.budget.dailyExceeded || snap.budget.dailyWarning
                    Image(systemName: "dollarsign.circle")
                        .font(.system(size: 9.5))
                        .foregroundStyle(budgetWarn ? palette.low : palette.secondary)
                        .frame(width: 12)
                    Text(kb.budgetSummary)
                        .font(.system(size: 10.5, weight: budgetWarn ? .semibold : .medium)).monospacedDigit()
                        .foregroundStyle(budgetWarn ? palette.low : palette.ink)
                    Spacer(minLength: 4)
                    if snap.budget.active {
                        Text(snap.budget.action)
                            .font(.system(size: 9))
                            .foregroundStyle(palette.secondary)
                    }
                }
                if let pct = kb.budgetPercent {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(palette.track)
                            Capsule()
                                .fill((snap.budget.dailyExceeded || snap.budget.dailyWarning) ? palette.low : palette.accent)
                                .frame(width: proxy.size.width * min(1.0, Double(pct) / 100.0))
                        }
                    }
                    .frame(height: 3.5)
                }
            }

            HStack(spacing: 6) {
                let hasOpen = kb.openBreakerCount > 0
                Image(systemName: hasOpen ? "bolt.slash.fill" : "checkmark.shield")
                    .font(.system(size: 9.5))
                    .foregroundStyle(hasOpen ? palette.low : palette.secondary)
                    .frame(width: 12)
                if hasOpen {
                    let names = kb.openBreakerProviders.isEmpty
                        ? "\(kb.openBreakerCount) 个 provider"
                        : kb.openBreakerProviders.joined(separator: ", ")
                    Text("熔断开启 · \(names)")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.low)
                        .lineLimit(1)
                } else {
                    Text("熔断器 · 全部正常")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(palette.ink)
                }
                Spacer(minLength: 4)
                if hasOpen, kernelCanMutate, let resetKernelBreaker {
                    Button {
                        resetKernelBreaker()
                    } label: {
                        Text("复位")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(palette.ink)
                            .padding(.horizontal, 7).padding(.vertical, 2.5)
                            .background(palette.low.opacity(0.18), in: Capsule())
                            .overlay(Capsule().stroke(palette.low.opacity(0.45), lineWidth: 0.75))
                    }
                    .buttonStyle(.plain)
                    .help("通过 POST /v1/control/breaker/reset 复位全部熔断器")
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(palette.inset, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct RailOptions: View {
    let palette: Palette
    let demo: Bool
    var easterEggShowcase: Bool = false
    var toggleMode: () -> Void
    var toggleEasterEggShowcase: (() -> Void)? = nil
    var toggleTheme: () -> Void
    var pin: () -> Void
    var connections: () -> Void
    @ObservedObject private var updates = UpdateController.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let pending = updates.pending {
                Button(action: { updates.requestInstallNow() }) {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.down.circle.fill").font(.system(size: 13)).foregroundStyle(palette.accent)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("升级到 v\(pending.manifest.version)").font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.ink)
                            Text("点击立即重启安装").font(.system(size: 9.5)).foregroundStyle(palette.secondary)
                        }
                        Spacer()
                    }.padding(.vertical, 8).padding(.horizontal, 8)
                        .background(palette.accent.opacity(palette.dark ? 0.16 : 0.10), in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                Rectangle().fill(palette.border).frame(height: 1).padding(.vertical, 4)
            }
            option(demo && !easterEggShowcase ? "查看真实数据" : "设计预览", icon: "circle.lefthalf.filled", action: toggleMode)
            if let toggleEasterEggShowcase {
                option(easterEggShowcase ? "退出彩蛋预览" : "预览数字彩蛋", icon: "sparkles", action: toggleEasterEggShowcase)
            }
            option("外观 · 系统／浅色／深色", icon: "moon", action: toggleTheme)
            option("固定到桌面", icon: "pin", action: pin)
            option("设置", icon: "gearshape", action: connections)
            if updates.pending == nil {
                let busy = updates.phase == .checking || updates.phase == .downloading
                Button(action: { Task { await updates.check(manual: true) } }) {
                    HStack(spacing: 10) {
                        Image(systemName: busy ? "arrow.triangle.2.circlepath" : "arrow.down.circle")
                            .frame(width: 16).foregroundStyle(palette.secondary)
                        Text(updates.phase == .downloading ? "正在下载新版本…" : busy ? "正在检查更新…" : "检查更新").font(.system(size: 12, weight: .medium))
                        Spacer()
                    }.padding(.vertical, 8).padding(.horizontal, 6).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(busy)
                if !updates.detail.isEmpty && updates.phase != .idle && !busy {
                    HStack(spacing: 6) {
                        Text(updates.detail)
                            .font(.system(size: 9.5))
                            .foregroundStyle(updates.phase == .failed ? palette.low : palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if updates.phase == .failed {
                            Spacer(minLength: 4)
                            Button("下载页") { updates.openDownloadPage() }
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(palette.accent)
                                .buttonStyle(.plain)
                        }
                    }.padding(.horizontal, 6).padding(.bottom, 2)
                }
            }
            Rectangle().fill(palette.border).frame(height: 1).padding(.vertical, 5)
            option("隐藏竖条", icon: "eye.slash", action: { PanelController.shared.hide() })
            option("退出余量", icon: "power", action: { AppDelegate.requestUserTermination() })
        }.padding(13).frame(width: 216).foregroundStyle(palette.ink)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(palette.dark ? Material.thickMaterial : Material.regularMaterial)
                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(palette.surface)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(palette.border, lineWidth: 1))
            .preferredColorScheme(palette.dark ? .dark : .light)
    }
    private func option(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 16).foregroundStyle(palette.secondary)
                Text(title).font(.system(size: 12, weight: .medium))
                Spacer()
            }.padding(.vertical, 8).padding(.horizontal, 6).contentShape(Rectangle())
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

struct V3VisualShowcaseBoard: View {
    let now: Date
    private var allTwelve: [ProviderSnapshot] {
        let ts = now.timeIntervalSince1970
        let specs: [(String, String, Double)] = [
            ("claude", "Claude", 68),
            ("codex", "Codex", 84),
            ("agy", "Antigravity", 72),
            ("grok", "Grok", 91),
            ("deepseek", "DeepSeek", 64),
            ("gemini", "Gemini", 79),
            ("qwen", "Qwen", 82),
            ("kimi", "Kimi", 74),
            ("zai", "Z.AI", 86),
            ("minimax", "MiniMax", 78),
            ("mimo", "MiMo", 88),
            ("ollama", "Ollama", 94)
        ]
        return specs.map { id, name, pct in
            ProviderSnapshot(
                id: id, name: name, status: "LIVE", source: "showcase",
                observedAt: ts, note: "",
                windows: [QuotaWindow(id: "p", label: "5h 额度", remainingPercent: pct, windowMinutes: 300, resetsAt: ts + 7200)],
                meterKind: .quota
            )
        }
    }
    var body: some View {
        let showcase = QuotaStore.easterEggShowcaseSnapshot(at: now)
        VStack(alignment: .leading, spacing: 24) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("余量 v3 · 官方品牌图标矩阵与 0–9 机械表光学彩蛋")
                        .font(.system(size: 20, weight: .semibold))
                    Text("12 家 Morandi-Jewel 色系和谐校验 + 7 色棱镜表壳（蓝宝石顶部折射极光 + 2.2pt 光晕边框）")
                        .font(.system(size: 11)).foregroundStyle(Color.gray)
                }
                Spacer()
                Text("V3 AUDIT").font(.system(size: 10, weight: .semibold)).tracking(1.6).foregroundStyle(Color.gray)
            }
            HStack(alignment: .top, spacing: 20) {
                iconMatrixCard(title: "石墨 / DARK · 12 家官方图标", dark: true)
                iconMatrixCard(title: "暖白 / LIGHT · 12 家官方图标", dark: false)
            }
            HStack(alignment: .top, spacing: 28) {
                VStack(spacing: 10) {
                    Text("DARK · 7 色棱镜表壳 + 彩蛋").font(.system(size: 9, weight: .semibold)).tracking(1.2).foregroundStyle(Color.gray)
                    QuotaRail(snapshot: showcase, demo: true, easterEggShowcase: true, dark: true, now: now, previewSolid: true)
                        .shadow(color: .black.opacity(0.24), radius: 18, y: 10)
                }
                VStack(spacing: 10) {
                    Text("LIGHT · 7 色棱镜表壳 + 彩蛋").font(.system(size: 9, weight: .semibold)).tracking(1.2).foregroundStyle(Color.gray)
                    QuotaRail(snapshot: showcase, demo: true, easterEggShowcase: true, dark: false, now: now, previewSolid: true)
                        .shadow(color: .black.opacity(0.10), radius: 18, y: 10)
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("0–9 + 42 + 100 精密触发规则").font(.system(size: 13, weight: .semibold))
                    Text("仅在精确个位数 (0–9)、精确双连号 (22–99)、42 与 100 时显现，日常 68% / 83% 保持 100% 纯净。")
                        .font(.system(size: 10.5)).foregroundStyle(Color.gray).fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 6) {
                        legendRow("0%", "归零空环 · 仅保留右下角低额度提示点")
                        legendRow("1 / 22 / 33 / 44", "奇点 / 双星 / 三分刻痕 / 四向罗盘")
                        legendRow("5 / 55%", "五瓣表圈 · 5 段精密分段外环")
                        legendRow("6 / 66%", "六棱蜂巢 · 内表盘变为圆角六边形（66 鎏金）")
                        legendRow("7 / 77 / ≥7家", "七色棱镜 · 顶部蓝宝石折射极光 + 2.2pt 七色表壳")
                        legendRow("8 / 88%", "鎏金时刻 · 流动香槟金数字 + 暖金内圈")
                        legendRow("9 / 99%", "临满张力 · 弧端星芒珠点（99 鎏金）")
                        legendRow("42 / 100%", "42 双星菱芒 · 100% 满潮高光 + 单次扫光")
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.72), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
        .padding(32)
        .frame(width: 960)
        .foregroundStyle(Color(red: 0.14, green: 0.17, blue: 0.22))
        .background(Color(red: 0.925, green: 0.935, blue: 0.948))
    }
    private func iconMatrixCard(title: String, dark: Bool) -> some View {
        let palette = Palette(dark: dark)
        let columns = Array(repeating: GridItem(.fixed(64), spacing: 8), count: 6)
        return VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 9.5, weight: .semibold)).tracking(1.1).foregroundStyle(palette.secondary)
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(allTwelve) { p in
                    VStack(spacing: 4) {
                        QuotaRing(provider: p, now: now, palette: palette, diameter: 48, opticalEasterEggs: false)
                        Text(p.name).font(.system(size: 9, weight: .medium)).foregroundStyle(palette.ink.opacity(0.88)).lineLimit(1)
                    }
                }
            }
        }
        .padding(18)
        .background(palette.background, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(palette.border, lineWidth: 1))
    }
    private func legendRow(_ code: String, _ desc: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(code).font(.system(size: 10, weight: .semibold, design: .rounded)).monospacedDigit().frame(width: 82, alignment: .leading)
            Text(desc).font(.system(size: 10)).foregroundStyle(Color(red: 0.26, green: 0.30, blue: 0.36))
        }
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
