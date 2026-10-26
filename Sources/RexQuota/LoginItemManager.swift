import Combine
import Foundation

/// The public installer supports both /Applications and ~/Applications, so the
/// app manages a user LaunchAgent instead of relying on SMAppService's
/// location-sensitive main-app registration. The existing login item on this
/// Mac uses the same label and is therefore preserved rather than duplicated.
@MainActor
final class LoginItemManager: ObservableObject {
    static let shared = LoginItemManager()

    static let label = "local.rex.quota.login"

    @Published private(set) var enabled = false
    @Published private(set) var statusMessage: String?

    private let appURL: URL
    private let homeDirectory: URL
    private let launchAgentsDirectory: URL
    private let launchctl: ([String]) -> (Int32, String)
    private let fileManager = FileManager.default

    var plistURL: URL { launchAgentsDirectory.appendingPathComponent("\(Self.label).plist") }
    var canManage: Bool {
        let path = appURL.path
        return path.hasPrefix("/Applications/") || path.hasPrefix(homeDirectory.appendingPathComponent("Applications", isDirectory: true).path + "/")
    }

    init(appURL: URL = Bundle.main.bundleURL,
         homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
         launchctl: @escaping ([String]) -> (Int32, String) = LoginItemManager.systemLaunchctl) {
        self.appURL = appURL
        self.homeDirectory = homeDirectory
        self.launchAgentsDirectory = homeDirectory.appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        self.launchctl = launchctl
        refresh()
    }

    func refresh() {
        statusMessage = nil
        guard fileManager.fileExists(atPath: plistURL.path) else { enabled = false; return }
        guard let data = try? Data(contentsOf: plistURL), let path = Self.appPath(from: data) else {
            enabled = false
            statusMessage = "登录项文件无法读取，请关闭后重新开启"
            return
        }
        enabled = true
        if path != appURL.path {
            guard canManage else {
                statusMessage = "当前 App 不在应用程序目录；登录项未被修改"
                return
            }
            do {
                try writePlist()
                statusMessage = "登录项已更新到当前 App 路径"
            } catch {
                statusMessage = "登录项仍指向旧路径，请关闭后重新开启"
            }
        }
    }

    func setEnabled(_ value: Bool) {
        guard canManage else {
            statusMessage = "请把 App 放入应用程序目录后再设置登录启动"
            return
        }
        statusMessage = nil
        if value { enable() } else { disable() }
    }

    private func enable() {
        do {
            try writePlist()
        } catch {
            enabled = false
            statusMessage = "无法写入登录项：\(error.localizedDescription)"
            return
        }
        _ = launchctl(["bootout", "gui/\(getuid())/\(Self.label)"])
        let (status, output) = launchctl(["bootstrap", "gui/\(getuid())", plistURL.path])
        if status != 0 && !output.localizedCaseInsensitiveContains("already") && !output.contains("37") {
            enabled = fileManager.fileExists(atPath: plistURL.path)
            statusMessage = "登录项已保存，但系统加载失败：\(output.isEmpty ? "launchctl \(status)" : output)"
            return
        }
        refresh()
    }

    private func disable() {
        _ = launchctl(["bootout", "gui/\(getuid())/\(Self.label)"])
        do {
            if fileManager.fileExists(atPath: plistURL.path) {
                try fileManager.removeItem(at: plistURL)
            }
        } catch {
            statusMessage = "无法移除登录项：\(error.localizedDescription)"
        }
        refresh()
    }

    private func writePlist() throws {
        try fileManager.createDirectory(at: launchAgentsDirectory, withIntermediateDirectories: true)
        let data = try Self.plistData(appPath: appURL.path)
        if fileManager.fileExists(atPath: plistURL.path) {
            let backup = launchAgentsDirectory.appendingPathComponent("\(Self.label).plist.bak-\(Self.dateStamp())")
            if !fileManager.fileExists(atPath: backup.path) {
                try fileManager.copyItem(at: plistURL, to: backup)
            }
        }
        let temp = launchAgentsDirectory.appendingPathComponent(".\(Self.label).plist.tmp-\(UUID().uuidString)")
        try data.write(to: temp, options: .atomic)
        try fileManager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: temp.path)
        if fileManager.fileExists(atPath: plistURL.path) {
            _ = try fileManager.replaceItemAt(plistURL, withItemAt: temp)
        } else {
            try fileManager.moveItem(at: temp, to: plistURL)
        }
    }

    static func plistData(appPath: String) throws -> Data {
        let value: [String: Any] = [
            "Label": label,
            "ProgramArguments": ["/usr/bin/open", "-g", appPath],
            "RunAtLoad": true,
            "LimitLoadToSessionType": "Aqua"
        ]
        return try PropertyListSerialization.data(fromPropertyList: value, format: .xml, options: 0)
    }

    static func appPath(from data: Data) -> String? {
        guard let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
            let arguments = object["ProgramArguments"] as? [String], arguments.count >= 3,
            arguments[0] == "/usr/bin/open", arguments[1] == "-g" else { return nil }
        return arguments[2]
    }

    private static func dateStamp() -> String {
        let formatter = DateFormatter(); formatter.dateFormat = "yyyyMMdd"; formatter.timeZone = .current
        return formatter.string(from: Date())
    }

    nonisolated private static func systemLaunchctl(_ arguments: [String]) -> (Int32, String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        let pipe = Pipe(); process.standardError = pipe; process.standardOutput = pipe
        do {
            try process.run(); process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return (process.terminationStatus, String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
        } catch {
            return (-1, error.localizedDescription)
        }
    }
}
