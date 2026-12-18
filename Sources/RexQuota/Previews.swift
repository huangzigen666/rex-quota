import SwiftUI
import QuotaCore

// Synthetic marketing compositions for the public site. They use the real app
// components where possible, but replace behind-window glass with solid surfaces
// so ImageRenderer can record them. No real account data is used: every value
// comes from QuotaSnapshot.demo(at:).

private enum PreviewEdge { case left, right }

private struct PreviewWallpaper: View {
    let dark: Bool
    var body: some View {
        ZStack {
            LinearGradient(colors: dark
                ? [Color(red: 0.05, green: 0.07, blue: 0.11), Color(red: 0.10, green: 0.16, blue: 0.24), Color(red: 0.16, green: 0.12, blue: 0.19)]
                : [Color(red: 0.91, green: 0.94, blue: 0.98), Color(red: 0.86, green: 0.90, blue: 0.96), Color(red: 0.98, green: 0.93, blue: 0.89)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().fill(dark ? Color.blue.opacity(0.16) : Color.white.opacity(0.55))
                .frame(width: 280, height: 280).blur(radius: 90).offset(x: -150, y: -120)
            Circle().fill(dark ? Color.indigo.opacity(0.14) : Color(red: 0.95, green: 0.78, blue: 0.62).opacity(0.5))
                .frame(width: 260, height: 260).blur(radius: 90).offset(x: 190, y: 130)
        }
    }
}

private struct PreviewTab: View {
    let edge: PreviewEdge
    let dark: Bool
    private var fill: Color { dark ? Color.white.opacity(0.16) : Color.white.opacity(0.82) }
    private var stroke: Color { dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08) }
    private var glyph: Color { dark ? Color.white.opacity(0.85) : Color.black.opacity(0.55) }
    private var symbol: String { edge == .left ? "chevron.right" : "chevron.left" }
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        shape
            .fill(fill)
            .overlay(shape.stroke(stroke, lineWidth: 1))
            .overlay(Image(systemName: symbol).font(.system(size: 9, weight: .semibold)).foregroundStyle(glyph))
            .frame(width: 14, height: 44)
            .shadow(color: Color.black.opacity(0.20), radius: 6, y: 2)
    }
}

/// A mock desktop edge showing the collapsed pull tab(s) or the revealed rail.
struct PreviewDockShowcase: View {
    let dark: Bool
    let revealed: Bool
    let now: Date
    var body: some View {
        ZStack {
            PreviewWallpaper(dark: dark)
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(dark ? Color.black.opacity(0.20) : Color.white.opacity(0.28))
                .frame(width: 340, height: 160)
                .offset(x: -40, y: 46)
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(dark ? Color.white.opacity(0.04) : Color.white.opacity(0.35))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(dark ? Color.white.opacity(0.07) : Color.black.opacity(0.05), lineWidth: 1))
                .frame(width: 250, height: 120)
                .offset(x: 70, y: -54)
            HStack(spacing: 0) {
                PreviewTab(edge: .left, dark: dark)
                Spacer(minLength: 0)
                if revealed {
                    QuotaRail(snapshot: .demo(at: now), demo: true, dark: dark, now: now, previewSolid: true)
                        .scaleEffect(0.60, anchor: .trailing)
                        .frame(width: 53, height: 330, alignment: .trailing)
                        .shadow(color: Color.black.opacity(0.26), radius: 16, y: 8)
                } else {
                    PreviewTab(edge: .right, dark: dark)
                }
            }
            .frame(width: 520, height: 380)
        }
        .frame(width: 520, height: 380)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .stroke(Color.white.opacity(dark ? 0.10 : 0.6), lineWidth: 1))
    }
}

private struct PreviewMenuBarIcon: View {
    let id: String
    let color: Color
    var body: some View {
        Group {
            switch id {
            case "agy": Image(systemName: "triangle")
            case "grok": Image(systemName: "g.circle")
            case "options": Image(systemName: "ellipsis")
            default:
                AgentGlyph(id: id, color: color)
                    .scaleEffect(0.68)
                    .frame(width: 17, height: 17)
            }
        }
        .font(.system(size: 13, weight: .medium))
        .frame(width: 22, height: 16)
        .foregroundStyle(color)
    }
}

private struct PreviewMenuBarStrip: View {
    let dark: Bool
    let highlighted: String
    private func brandLabel(ink: Color) -> some View {
        HStack(spacing: 6) {
            Text("余量").font(.system(size: 11, weight: .semibold)).foregroundStyle(ink)
            Text("QUOTA").font(.system(size: 7, weight: .medium)).tracking(1.4).foregroundStyle(ink.opacity(0.55))
        }
    }
    var body: some View {
        let ink = dark ? Color.white.opacity(0.92) : Color.black.opacity(0.82)
        let ids = ["claude", "codex", "agy", "grok", "deepseek"]
        HStack(spacing: 0) {
            brandLabel(ink: ink)
            Spacer(minLength: 0)
            ForEach(ids, id: \.self) { id in
                PreviewMenuBarIcon(id: id, color: ink)
                    .padding(.horizontal, 3)
                    .padding(.vertical, 4)
                    .background(id == highlighted ? (dark ? Color.white.opacity(0.16) : Color.black.opacity(0.08)) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
            PreviewMenuBarIcon(id: "options", color: ink).padding(.horizontal, 4)
            Rectangle().fill(ink.opacity(0.25)).frame(width: 1, height: 10).padding(.horizontal, 8)
            Image(systemName: "wifi").font(.system(size: 11)).foregroundStyle(ink)
            Image(systemName: "battery.100").font(.system(size: 13)).foregroundStyle(ink).padding(.leading, 7)
            Text("14:47").font(.system(size: 10)).foregroundStyle(ink).padding(.leading, 7)
        }
        .fontWeight(.medium)
        .padding(.horizontal, 14)
        .frame(height: 30)
        .background(dark ? Color.black.opacity(0.55) : Color.white.opacity(0.70))
        .overlay(alignment: .bottom) { Rectangle().fill(ink.opacity(0.10)).frame(height: 1) }
    }
}

private struct PreviewArrow: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// A mock menu bar with the provider icon strip and the DeepSeek popover opened.
struct PreviewMenuBarShowcase: View {
    let dark: Bool
    let now: Date
    var body: some View {
        let snapshot = QuotaSnapshot.demo(at: now)
        let deepseek = snapshot.providers.first { $0.id == "deepseek" }!
        ZStack(alignment: .top) {
            PreviewWallpaper(dark: dark)
            VStack(spacing: 0) {
                PreviewMenuBarStrip(dark: dark, highlighted: "deepseek")
                Spacer(minLength: 0)
            }
            VStack(spacing: 0) {
                let cardFill = dark ? Color(red: 0.10, green: 0.115, blue: 0.145) : Color(red: 0.985, green: 0.982, blue: 0.972)
                let cardStroke = dark ? Color.white.opacity(0.10) : Color.black.opacity(0.06)
                PreviewArrow()
                    .fill(cardFill)
                    .overlay(PreviewArrow().stroke(cardStroke, lineWidth: 1))
                    .frame(width: 16, height: 8)
                    .offset(x: 13)
                RailDetails(provider: deepseek, now: now, palette: Palette(dark: dark), previewStatic: true)
                    .shadow(color: Color.black.opacity(0.28), radius: 18, y: 10)
            }
            .padding(.top, 30)
            .offset(x: 148)
        }
        .frame(width: 640, height: 560)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .stroke(Color.white.opacity(dark ? 0.10 : 0.6), lineWidth: 1))
    }
}
