import AppKit
import SwiftUI
import QuotaCore
import CryptoKit

@MainActor
func verifyOfflineAgyUI(store: QuotaStore) async throws {
    guard ProcessInfo.processInfo.arguments.contains("--offline-agy"),
          let rail = PanelController.shared.offlineVerificationWindow else { throw QuotaFailure.invalidResponse }
    let folder = store.stateDirectory.appendingPathComponent("agy-ui", isDirectory: true)
    // Refuse any pre-existing output, including dangling links and links to directories.
    guard (try? FileManager.default.attributesOfItem(atPath: folder.path)) == nil,
          (try? FileManager.default.destinationOfSymbolicLink(atPath: folder.path)) == nil else { throw QuotaFailure.invalidResponse }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let t0 = Date(timeIntervalSince1970: 1893456000)
    let followup = ProcessInfo.processInfo.arguments.contains("--verify-agy-ui-followup")
    var observations: [[String: Any]] = []
    var events: [[String: Any]] = []
    var railDetailOpen = false
    let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
    func settle() async { try? await Task.sleep(for: .milliseconds(220)) }
    func bucket(_ id: String, _ value: Any? = nil, period: String = "weekly", disabled: Bool? = nil, reset: Double? = nil) -> [String: Any] {
        var row: [String: Any] = ["id": id, "window": period, "reset_time": reset ?? t0.timeIntervalSince1970 + 3600]
        if let value { row["remaining_fraction"] = value }
        if let disabled { row["disabled"] = disabled }
        return row
    }
    func group(_ name: String, _ rows: [[String: Any]]) -> [String: Any] { ["name": name, "buckets": rows] }
    func snapshot(_ id: String, _ groups: [[String: Any]], model: String?, offset: Double = 0) throws -> (ProviderSnapshot, Data) {
        let input: [String: Any] = ["status": "SUCCESS", "num_turns": 0, "command": ["name": "usage", "data": ["groups": groups]]]
        let data = try JSONSerialization.data(withJSONObject: input, options: [.sortedKeys])
        var provider = try QuotaParsing.agyCommand(data, at: t0.addingTimeInterval(offset - 5), currentModel: model)
        provider.source = "合成 UI 验收 / " + id
        return (provider, data)
    }
    func ax(_ object: Any, depth: Int = 0) -> [[String: Any]] {
        guard depth < 32 else { return [] }
        var values: [[String: Any]] = []
        let view = object as? NSView
        let element = object as? NSAccessibilityElement
        let label = view?.accessibilityLabel() ?? element?.accessibilityLabel() ?? ""
        let value = (view?.accessibilityValue() ?? element?.accessibilityValue()).map { String(describing: $0) } ?? ""
        let frame = view?.accessibilityFrame() ?? element?.accessibilityFrame() ?? .zero
        if !label.isEmpty || !value.isEmpty { values.append(["label": label, "value": value, "frame": NSStringFromRect(frame)]) }
        for child in view?.accessibilityChildren() ?? element?.accessibilityChildren() ?? [] { values += ax(child, depth: depth + 1) }
        return values
    }
    func capture(_ window: NSWindow, _ name: String, scenario: String, phase: String, theme: String, provider: ProviderSnapshot, clock: Date, offset: Double = 0) throws {
        guard window.isVisible, let view = window.contentView, view.bounds.width > 0, view.bounds.height > 0,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw QuotaFailure.invalidResponse }
        view.layoutSubtreeIfNeeded(); view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw QuotaFailure.invalidResponse }
        try data.write(to: folder.appendingPathComponent(name + ".png"), options: .atomic)
        let encoded = try encoder.encode(provider)
        observations.append(["scenario": scenario, "phase": phase, "theme": theme, "clock": clock.timeIntervalSince1970,
            "file": name + ".png", "windowID": window.windowNumber, "visible": window.isVisible,
            "frame": NSStringFromRect(window.frame), "viewBounds": NSStringFromRect(view.bounds), "scale": window.backingScaleFactor,
            "captureKind": "visible-native-window-content-bitmap", "scrollOffset": offset,
            "snapshotSHA256": SHA256.hash(data: encoded).map { String(format: "%02x", $0) }.joined(),
            "pngSHA256": SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(), "accessibility": ax(view)])
        try JSONSerialization.data(withJSONObject: observations, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appendingPathComponent("observations.json"), options: .atomic)
        let eventData = try events.map { try JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) + Data([10]) }.reduce(Data(), +)
        try eventData.write(to: folder.appendingPathComponent("events.jsonl"), options: .atomic)
    }
    func detailWindows() -> [NSWindow] {
        NSApp.windows.filter { $0.isVisible && $0 !== rail && $0.contentView.map { $0.bounds.width >= 280 && $0.bounds.width < 330 && $0.bounds.height >= 530 } == true }
    }
    func openByClick() async throws -> NSWindow {
        guard let view = rail.contentView, let index = store.displaySnapshot.providers.firstIndex(where: { $0.id == "agy" }) else { throw QuotaFailure.invalidResponse }
        let fromTop = CGFloat(12 + 20 + 9) + CGFloat(index) * 83 + 36
        let local = NSPoint(x: view.bounds.midX, y: view.isFlipped ? fromTop : view.bounds.height - fromTop)
        let point = view.convert(local, to: nil)
        events.append(["action": "native-mouse-down-up", "windowID": rail.windowNumber, "point": NSStringFromPoint(point),
            "target": "AGY node in actual provider order", "hitView": view.hitTest(local).map { String(describing: type(of: $0)) } ?? "nil", "accessibilityUnavailable": ax(view).isEmpty])
        for type: NSEvent.EventType in [.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: rail.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { throw QuotaFailure.invalidResponse }
            NSApp.sendEvent(event)
        }
        await settle()
        guard let detail = detailWindows().first else { throw QuotaFailure.invalidResponse }
        railDetailOpen = true
        return detail
    }
    func closeDetail() async {
        if railDetailOpen, let view = rail.contentView, let index = store.displaySnapshot.providers.firstIndex(where: { $0.id == "agy" }) {
            let top = CGFloat(12 + 20 + 9) + CGFloat(index) * 83 + 36
            let point = view.convert(NSPoint(x: view.bounds.midX, y: view.isFlipped ? top : view.bounds.height - top), to: nil)
            for type: NSEvent.EventType in [.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: rail.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.sendEvent(event) }
            }
        }
        railDetailOpen = false
        PanelController.shared.closeOfflineVerificationMenu()
        await settle()
    }
    func scrolls(_ view: NSView) -> [NSScrollView] { ([view as? NSScrollView].compactMap { $0 }) + view.subviews.flatMap(scrolls) }
    let long = String(repeating: "长名称额度分组", count: 12)
    let cases: [(String, String, [[String: Any]], String?, Double)] = [
        ("S01", "model", [group("Gemini Models", [bucket("a", 0.42)]), group("Claude GPT", [bucket("b", 0.76)])], "新模型（合成）", 0),
        ("S01", "nil", [group("Gemini Models", [bucket("a", 0.42)]), group("Claude GPT", [bucket("b", 0.76)])], nil, 0),
        ("S02", "disabled", [group("混合状态", [bucket("disabled", 0.83, disabled: true), bucket("enabled", 0.61)])], nil, 0),
        ("S03", "zero", [group("零值对照", [bucket("zero", 0.0), bucket("normal", 0.61)])], nil, 0),
        ("S04", "missing", [group("缺值对照", [bucket("missing"), bucket("null", NSNull()), bucket("zero", 0.0)])], nil, 0),
        ("S05", "period", [group("周期对照", [bucket("unknown", 0.37, period: "cycle-X/未定义周期")])], nil, 0),
        ("S06", "partial", [group("部分有效", [bucket("a", 0.27), bucket("b", 0.64), bucket("bad", "bad")])], nil, 0),
        ("S06", "invalid", [group("全部无效", [bucket("bad", "bad")])], nil, 0),
        ("S07", "before", [group("旧行", [bucket("old", 0.61)])], nil, 0),
        ("S07", "empty", [], nil, 0),
        ("S08", "long", [group(long, (0..<12).map { bucket("same", Double(20 + $0) / 100) }), group(long, (0..<12).map { bucket("same", Double(32 + $0) / 100) })], nil, 0),
        ("S09", "before", [group("重置对照", [bucket("expires", 0.73, reset: t0.timeIntervalSince1970 + 10), bucket("normal", 0.61)])], nil, 0),
        ("S09", "after", [group("重置对照", [bucket("expires", 0.73, reset: t0.timeIntervalSince1970 + 10), bucket("normal", 0.61)])], nil, 11),
        ("S10", "mixed", [group("入口一致", [bucket("disabled", 0.83, disabled: true), bucket("enabled", 0.61)])], nil, 0),
        ("S10", "empty", [], nil, 0),
        ("S11", "weekly", [group("Gemini Models", [bucket("5h", 0.64, period: "5h"), bucket("week", 0.33)]),
                            group("Gemini 4 Argon", [bucket("argon", 0.48)])], nil, 0),
        ("S11", "configured", [group("Gemini Models", [bucket("week", 0.33)]),
                                group("Gemini 4 Argon", [bucket("argon", 0.48)])], "Gemini 4 Argon (High)", 0),
        ("S12", "before", [group("Claude and GPT models", [bucket("3p", 0.0)]),
                            group("Gemini Models", [bucket("gemini", 0.64)])], "Claude Sonnet", 0),
        ("S12", "observed", [group("Claude and GPT models", [bucket("3p", 0.0)]),
                              group("Gemini Models", [bucket("gemini", 0.61)])], "Claude Sonnet", 30),
        ("S12", "expired", [], "Claude Sonnet", 150)
    ]
    for dark in (followup ? [true] : [false, true]) {
        store.theme = dark ? 2 : 1
        let theme = dark ? "dark" : "light"
        var ledger = RefreshLedger()
        for (id, phase, groups, model, delta) in cases {
            if followup && !["S08", "S11", "S12"].contains(id) { continue }
            await closeDetail()
            let (parsed, input) = try snapshot(id, groups, model: model, offset: delta)
            let clock = t0.addingTimeInterval(delta)
            var provider = parsed
            if id == "S12" {
                ledger.updateAntigravityModel(model)
                // The final phase advances only the clock; it is not an empty refresh.
                if phase != "expired", !ledger.accept(parsed, at: clock) { throw QuotaFailure.invalidResponse }
                guard let latest = ledger.providers.first(where: { $0.id == "agy" }) else { throw QuotaFailure.invalidResponse }
                provider = latest
            }
            let headline = provider.agyDisplayHeadline(at: clock)
            if id == "S11" || id == "S12" {
                let expectedValue: Double = id == "S11" ? (phase == "weekly" ? 33 : 48) : (phase == "observed" ? 61 : 0)
                let expectedBasis: ProviderSnapshot.Headline.Basis = phase == "weekly" ? .overview : phase == "observed" ? .observedChange : .configured
                guard let headline, headline.windowMinutes == 10080, headline.basis == expectedBasis,
                      abs(headline.value - expectedValue) < 0.001,
                      remainingText(provider, now: clock) == QuotaFormatting.percent(expectedValue) else {
                    print("Unexpected headline for \(id)-\(phase): \(String(describing: headline))")
                    throw QuotaFailure.invalidResponse
                }
                events.append(["action": "assert-headline", "scenario": id, "phase": phase, "value": headline.value,
                               "basis": String(describing: headline.basis), "explanation": headline.agyExplanation(configuredModel: model)])
            }
            store.offlineUIClock = clock
            store.snapshot = QuotaSnapshot(generatedAt: clock.timeIntervalSince1970, providers: QuotaSnapshot.disconnected.providers.map { $0.id == "agy" ? provider : $0 })
            let prefix = "\(id)-\(phase)-\(theme)"
            try input.write(to: folder.appendingPathComponent(prefix + "-input.json"))
            try encoder.encode(store.snapshot).write(to: folder.appendingPathComponent(prefix + "-snapshot.json"))
            events.append(["action": "publish-snapshot", "scenario": id, "phase": phase, "theme": theme, "clock": clock.timeIntervalSince1970])
            await settle()
            try capture(rail, prefix + "-rail", scenario: id, phase: phase, theme: theme, provider: provider, clock: clock)
            let detail = try await openByClick()
            try capture(detail, prefix + "-detail-top", scenario: id, phase: phase, theme: theme, provider: provider, clock: clock)
            if let view = detail.contentView, let scroll = scrolls(view).first, let document = scroll.documentView {
                let maxY = max(0, document.bounds.height - scroll.contentView.bounds.height)
                let step = max(100, scroll.contentView.bounds.height * 0.65)
                var y: CGFloat = step
                while y < maxY + step, maxY > 0 {
                    let target = min(y, maxY)
                    scroll.contentView.scroll(to: NSPoint(x: 0, y: target)); scroll.reflectScrolledClipView(scroll.contentView)
                    events.append(["action": "native-scroll", "scenario": id, "phase": phase, "offset": target, "maximum": maxY])
                    await settle()
                    try capture(detail, prefix + "-detail-scroll-\(Int(target))", scenario: id, phase: phase, theme: theme, provider: provider, clock: clock, offset: target)
                    if followup && id == "S08" { break }
                    if target == maxY { break }; y += step
                }
            }
            if id == "S10" || id == "S12" {
                await closeDetail()
                print("OFFLINE_MENU_START \(prefix)")
                guard let menu = PanelController.shared.offlineVerificationMenu() else { throw QuotaFailure.invalidResponse }
                await settle()
                guard let menuWindow = menu.window else { throw QuotaFailure.invalidResponse }
                let point = menu.convert(NSPoint(x: menu.bounds.midX, y: menu.bounds.midY), to: nil)
                for type: NSEvent.EventType in [.leftMouseDown, .leftMouseUp] {
                    guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: menuWindow.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { throw QuotaFailure.invalidResponse }
                    NSApp.sendEvent(event)
                }
                events.append(["action": "native-menu-mouse-down-up", "scenario": id, "phase": phase, "theme": theme, "windowID": menuWindow.windowNumber, "point": NSStringFromPoint(point)])
                await settle()
                guard let menuDetail = PanelController.shared.offlineVerificationMenuWindow else {
                    print("OFFLINE_MENU_WINDOW_MISSING \(NSApp.windows.filter(\.isVisible).map { NSStringFromRect($0.frame) })")
                    throw QuotaFailure.invalidResponse
                }
                try capture(menuDetail, prefix + "-menu", scenario: id, phase: phase, theme: theme, provider: provider, clock: clock)
            }
        }
    }
    await closeDetail()
    try JSONSerialization.data(withJSONObject: observations, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appendingPathComponent("observations.json"), options: .atomic)
    let eventData = try events.map { try JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) + Data([10]) }.reduce(Data(), +)
    try eventData.write(to: folder.appendingPathComponent("events.jsonl"), options: .atomic)
    print("CAPTURED: AGY UI suite v1, \(observations.count) visible-window observations; independent verdict pending")
}
