import AppKit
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
    if provider.balance != nil { return "余额" }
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// One number per provider: AGY shows its weekly pool, everything else its primary window.
    private var value: Double? { provider.headlineRemaining(at: now) }
    private var stale: Bool { provider.freshness(at: now) == "STALE" }
    private var identity: Color { providerColor(provider.id, dark: palette.dark) }
    private var low: Bool { provider.hasLowQuota(at: now) }
    private var tint: Color {
        if let value, value <= 15 { return palette.low }
        return identity
    }
    var body: some View {
        ZStack {
            Circle().fill(palette.dark ? identity.opacity(0.105) : Color.white.opacity(0.48)).padding(7)
            if let value {
                Circle().stroke(palette.track, lineWidth: 3.5)
                Circle().trim(from: 0, to: value / 100)
                    .stroke(AngularGradient(colors: [tint.opacity(palette.dark ? 0.68 : 0.88), tint, tint.opacity(0.92)], center: .center, startAngle: .degrees(0), endAngle: .degrees(360)),
                        style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                    .rotationEffect(.degrees(-90)).opacity(stale ? 0.45 : 1)
                    .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.88), value: value)
            } else if provider.balance != nil {
                // A balance has no denominator; this is an icon frame, never a fabricated progress arc.
                Circle().stroke(identity.opacity(palette.dark ? 0.38 : 0.28), style: StrokeStyle(lineWidth: 1.2))
            } else {
                Circle().stroke(palette.secondary.opacity(0.28), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [1, 4]))
            }
            AgentGlyph(id: provider.id, color: identity.opacity(stale ? 0.65 : 1))
            if provider.id == "agy", let active = provider.agyActiveAccount, active != "default" {
                Circle().fill(Color.orange).frame(width: 6, height: 6)
                    .overlay(Circle().stroke(palette.background, lineWidth: 1.5))
                    .offset(x: -diameter * 0.34, y: diameter * 0.34)
            }
            if stale || low || (value != nil && value! <= 15) {
                Circle().fill(palette.low).frame(width: 5, height: 5)
                    .overlay(Circle().stroke(palette.background, lineWidth: 2))
                    .offset(x: diameter * 0.34, y: diameter * 0.34)
            }
        }.padding(2).frame(width: diameter, height: diameter)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(provider.name)\(provider.id == "agy" ? (provider.agyActiveAccount.map { "（\($0)）" } ?? "") : "") \(value.map(QuotaFormatting.percent) ?? "未接入")\(provider.id == "agy" ? (provider.agyDisplayHeadline(at: now).map { "，\($0.label)额度剩余" } ?? "") : "")")
    }
}

struct RailDetails: View {
    let provider: ProviderSnapshot
    var keyStore: QuotaStore? = nil
    let now: Date
    let palette: Palette
    var previewStatic: Bool = false
    var previewLocalUsage: CLIUsageDetail? = nil
    @State private var topUpIssue: String?
    @State private var selectedAgyAccountID: String?
    @State private var agySwitchMessage: String?
    private var effectiveProvider: ProviderSnapshot {
        guard provider.id == "agy",
              let accounts = provider.agyAccounts,
              !accounts.isEmpty else { return provider }
        let targetID = selectedAgyAccountID ?? provider.agyActiveAccount ?? accounts.first?.id
        guard let matched = accounts.first(where: { $0.id == targetID }) else { return provider }
        var copy = ProviderSnapshot(
            id: provider.id, name: provider.name, status: matched.status,
            source: matched.source, observedAt: matched.observedAt, note: matched.note,
            windows: matched.windows
        )
        copy.agyObservation = provider.agyObservation
        copy.agyModel = matched.agyModel ?? provider.agyModel
        copy.agyIssues = matched.agyIssues
        copy.agyAccounts = accounts
        copy.agyActiveAccount = provider.agyActiveAccount
        copy.agyFailoverNote = provider.agyFailoverNote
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
    private var lowSummary: String? { lowQuotaSummary(provider, now: now) }
    /// Spend rate from recorded balances. Says "观察中" while there is no usable
    /// interval, so a single reading is never shown as a rate.
    private var deepSeekSpendLine: String {
        let symbol = provider.currency == "USD" ? "$" : "¥"
        guard provider.freshness(at: now) == "LIVE",
              let spend = keyStore?.deepSeekSpend(currency: provider.currency, at: now) else {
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
    }
    private var detailContent: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 12) {
                QuotaRing(provider: provider, now: now, palette: palette, diameter: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text(provider.name).font(.system(size: 17, weight: .semibold))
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
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(remainingText(shownProvider, now: now)).font(.system(size: 32, weight: .medium, design: .rounded)).monospacedDigit()
                Text(shownProvider.balance != nil ? "可用余额" : shownProvider.id == "agy" ? (agyHeadline.map { "\($0.label)额度剩余" } ?? "额度概览") : "剩余额度")
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(palette.secondary)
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
            if let window = provider.primary {
                VStack(alignment: .leading, spacing: 3) {
                    Text(window.label).font(.system(size: 12, weight: .medium))
                    Text(QuotaFormatting.resetDescription(window.resetsAt, now: now))
                        .font(.system(size: 11)).foregroundStyle(palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text(provider.balance != nil ? "API 余额按账户金额展示" : provider.id == "agy" ? provider.agySummary : provider.note)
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
            if ProviderLinks.topUpURL(for: provider.id) != nil {
                VStack(alignment: .leading, spacing: 5) {
                    Button(action: openTopUp) {
                        HStack(spacing: 6) {
                            Image(systemName: "creditcard").font(.system(size: 10, weight: .semibold))
                            Text("去开放平台充值").font(.system(size: 11, weight: .semibold))
                            Image(systemName: "arrow.up.right").font(.system(size: 8, weight: .bold))
                        }
                        .foregroundStyle(palette.ink)
                        .padding(.horizontal, 11).padding(.vertical, 6)
                        .background(palette.accent.opacity(0.10), in: Capsule())
                        .overlay(Capsule().stroke(palette.accent.opacity(0.32), lineWidth: 1))
                    }.buttonStyle(.plain)
                        .help("在浏览器打开 DeepSeek 开放平台「充值」页；登录后可用支付宝/微信扫码支付")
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
        let cooling = (acct.coolingModels ?? [:]).filter { $0.value > now.timeIntervalSince1970 }
        let isCooling = (acct.cooldownUntil ?? 0) > now.timeIntervalSince1970
        let dotColor: Color = isDisabled ? palette.secondary.opacity(0.25) : (acct.isActive ? .green : (isCooling ? palette.low : palette.secondary.opacity(0.45)))
        let chipTitle: String = {
            if let lbl = acct.labelNote, !lbl.isEmpty { return "\(acct.id) · \(lbl)" }
            return isDisabled ? "\(acct.id) (停用)" : acct.id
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
            .help(cooling.isEmpty ? "\(chipTitle)：没有模型在冷却" : "\(chipTitle) 冷却中的模型：" + cooling.keys.sorted().joined(separator: "、"))
    }

    private func openTopUp() {
        guard let url = ProviderLinks.topUpURL(for: provider.id) else { return }
        if NSWorkspace.shared.open(url) {
            topUpIssue = nil
        } else {
            topUpIssue = "未能打开浏览器，可手动访问 " + url.absoluteString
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
    var visibilityMode: ProviderVisibilityMode = .auto
    var onSetVisibility: ((ProviderVisibilityMode) -> Void)? = nil
    @State private var hovering = false
    @State private var showDetails = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var helpSuffix: String { (thirdPartyText.map { " · " + $0 } ?? "") + (lowQuotaSummary(provider, now: now).map { " · " + $0 } ?? "") }
    private var accessibilitySuffix: String { (thirdPartyText.map { "，" + $0 } ?? "") + (lowQuotaSummary(provider, now: now).map { "，" + $0 } ?? "") }
    private var thirdPartyText: String? {
        provider.agyThirdPartyWeekly.map { "Claude/GPT 本周剩余 " + QuotaFormatting.percent($0.usableRemaining(at: now)) }
    }
    var body: some View {
        Button { showDetails.toggle() } label: {
            VStack(spacing: 2) {
                QuotaRing(provider: provider, now: now, palette: palette)
                    .scaleEffect(hovering && !reduceMotion ? 1.035 : 1)
                Text(remainingText(provider, now: now)).font(.system(size: 12.5, weight: .medium, design: .rounded)).monospacedDigit()
                    .foregroundStyle(provider.freshness(at: now) == "STALE" ? palette.secondary : palette.ink)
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
                    Divider()
                    Button {
                        onSetVisibility(.hidden)
                    } label: {
                        Label("隐藏此服务", systemImage: "eye.slash")
                    }
                }
            }
            .popover(isPresented: $showDetails, attachmentAnchor: .rect(.bounds), arrowEdge: .leading) {
                RailDetails(provider: provider, keyStore: PanelController.shared.keyStore, now: now, palette: palette)
            }
            .onChange(of: showDetails) { _, open in PanelController.shared.holdOpen(open) }
    }
}

struct QuotaRail: View {
    let snapshot: QuotaSnapshot
    let demo: Bool
    let dark: Bool
    let now: Date
    var busy = false
    var message: String? = nil
    var hideDisconnected = false
    var providerVisibility: [String: ProviderVisibilityMode] = [:]
    var setProviderVisibility: ((String, ProviderVisibilityMode) -> Void)? = nil
    var kernelSnapshot: KernelHUDSnapshot? = nil
    var kernelCanMutate = false
    var resetKernelBreaker: (() -> Void)? = nil
    var toggleMode: (() -> Void)?
    var toggleTheme: (() -> Void)?
    var refresh: (() -> Void)?
    var pin: (() -> Void)?
    var connections: (() -> Void)?
    // Marketing/support renders use a solid paper surface because ImageRenderer cannot
    // record the behind-window glass; the live app still uses DesktopGlass.
    var previewSolid = false
    @State private var showOptions = false
    @State private var showGlobalUsage = false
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
        if let report = burnReport {
            for provider in snapshot.providers {
                if let detail = report.detail(forProviderID: provider.id), detail.requestCount > 0 {
                    recentActive.insert(provider.id)
                }
            }
        }
        let alertIDs = Set(effectiveKernelSnapshot?.breakers.openProviders ?? [])
        return ProviderVisibilityPolicy.resolveVisibleProviders(
            snapshot.providers,
            modes: providerVisibility,
            autoHideDisconnected: hideDisconnected,
            recentActiveProviderIDs: recentActive,
            alertProviderIDs: alertIDs
        )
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
            HStack(spacing: 4) {
                HStack(spacing: 4) {
                    Text("余量").font(.system(size: 11, weight: .medium)).tracking(1)
                    if demo { Circle().fill(Color(red: 0.85, green: 0.60, blue: 0.34)).frame(width: 4, height: 4) }
                }
                .frame(maxWidth: .infinity)
                .overlay { if !previewSolid { RailDragSurface() } }
                if !demo || previewSolid {
                    Button { showGlobalUsage.toggle() } label: {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: "chart.bar.fill")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(hasHeaderAlert ? palette.low : palette.secondary)
                                .frame(width: 18, height: 18)
                            if hasHeaderAlert {
                                Circle().fill(palette.low).frame(width: 4.5, height: 4.5)
                                    .overlay(Circle().stroke(palette.background, lineWidth: 1))
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .help(headerOverviewHelp)
                }
            }.frame(height: 20).help(demo ? "设计预览 · 以下均为演示数据" : "拖拽移动竖条；点击右侧图标查看本机 CLI 与内核总览")
            VStack(spacing: 3) {
                ForEach(visibleProviders) { provider in
                    RailNode(
                        provider: provider,
                        now: now,
                        palette: palette,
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
            HStack(spacing: 12) {
                Button(action: { refresh?() }) {
                    if busy { ProgressView().controlSize(.mini).frame(width: 24, height: 24) }
                    else { Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .medium)).frame(width: 24, height: 24) }
                }.buttonStyle(.plain).disabled(busy).help(message ?? "刷新额度")
                Button { showOptions.toggle() } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "ellipsis").font(.system(size: 13, weight: .medium)).frame(width: 24, height: 24)
                        if hasPendingUpdate {
                            Circle().fill(palette.accent).frame(width: 5.5, height: 5.5)
                                .overlay(Circle().stroke(palette.background, lineWidth: 1.5))
                                .offset(x: -1, y: 2)
                        }
                    }
                }.buttonStyle(.plain).help(updates.pending.map { "外观与显示 · 发现新版本 v\($0.manifest.version) 可升级" } ?? "外观与显示")
            }.foregroundStyle(palette.secondary).frame(height: 24)
            Text(demo ? "演示" : busy ? "同步中" : "自动")
                .font(.system(size: 7.5, weight: .medium))
                .foregroundStyle(palette.secondary.opacity(0.85))
                .frame(height: 9)
                .help(demo ? "演示模式不读取账户" : hasRefreshIssue ? "后台自动更新：额度约每 60 秒，余额约每 120 秒；某来源读取失败时保留上次有效值，并会在一个同步周期内自动重试" : "后台自动更新：额度约每 60 秒，余额约每 120 秒")
        }.padding(.horizontal, 12).padding(.vertical, 12).frame(width: 88).foregroundStyle(palette.ink)
            .background {
                if previewSolid {
                    RoundedRectangle(cornerRadius: 27, style: .continuous)
                        .fill(LinearGradient(colors: [palette.background, palette.background.opacity(0.975)], startPoint: .topLeading, endPoint: .bottomTrailing))
                } else {
                    DesktopGlass(dark: dark)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 27).stroke(palette.border, lineWidth: 1))
            .popover(isPresented: $showGlobalUsage, attachmentAnchor: .rect(.bounds), arrowEdge: popoverEdge) {
                GlobalUsagePopover(
                    report: burnReport,
                    kernelSnapshot: effectiveKernelSnapshot,
                    kernelCanMutate: kernelCanMutate || (dockController.keyStore?.kernelState.canMutate ?? false),
                    resetKernelBreaker: resetKernelBreaker ?? { dockController.keyStore?.resetKernelBreaker() },
                    palette: palette
                )
            }
            .popover(isPresented: $showOptions, attachmentAnchor: .rect(.bounds), arrowEdge: popoverEdge) {
                RailOptions(palette: palette, demo: demo,
                    toggleMode: { showOptions = false; toggleMode?() },
                    toggleTheme: { showOptions = false; toggleTheme?() },
                    pin: { showOptions = false; pin?() },
                    connections: { showOptions = false; connections?() })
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
    var toggleMode: () -> Void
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
            option(demo ? "查看真实数据" : "设计预览", icon: "circle.lefthalf.filled", action: toggleMode)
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
