import Foundation
import QuotaCore
import QuotaRuntime

@main
struct QuotaNativeProbe {
    static func main() async throws {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "--state-directory"), args.indices.contains(index + 1) else {
            print("Usage: QuotaNativeProbe --state-directory <owned test directory> [--providers codex,agy] [--proxy http://host:port]"); return
        }
        let directory = URL(fileURLWithPath: args[index + 1], isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let proxyIndex = args.firstIndex(of: "--proxy")
        let proxy = proxyIndex.flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil } ?? ""
        let ids = args.firstIndex(of: "--providers").flatMap { args.indices.contains($0 + 1) ? args[$0 + 1].split(separator: ",").map(String.init) : nil }
            ?? QuotaSnapshot.disconnected.providers.map(\.id)
        let client = ProviderClient(stateDirectory: directory, proxy: proxy)
        let values = await withTaskGroup(of: ProviderSnapshot.self, returning: [ProviderSnapshot].self) { group in
            for id in ids { group.addTask { await client.read(id) } }
            var values: [ProviderSnapshot] = []; for await value in group { values.append(value) }; return values.sorted { $0.id < $1.id }
        }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(QuotaSnapshot(providers: values))
        let file = directory.appendingPathComponent("live-check.json")
        try data.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        print(String(decoding: data, as: UTF8.self))
    }
}
