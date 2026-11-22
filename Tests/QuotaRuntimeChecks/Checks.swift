import Foundation
import Security
import LocalAuthentication
import QuotaRuntime

struct CheckFailure: Error { let message: String }
final class ConcurrentReadState: @unchecked Sendable {
    let lock = NSLock()
    var active = 0
    var maximum = 0
    var allowedUI = false
    func enter() {
        lock.withLock {
            active += 1; maximum = max(maximum, active)
            var allowed: DarwinBoolean = true
            _ = SecKeychainGetUserInteractionAllowed(&allowed)
            allowedUI = allowedUI || allowed.boolValue
        }
    }
    func leave() { lock.withLock { active -= 1 } }
}
func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() { throw CheckFailure(message: message) }
}

@main
struct RuntimeChecks {
    static func main() async throws {
        var original: DarwinBoolean = false
        guard SecKeychainGetUserInteractionAllowed(&original) == errSecSuccess else {
            throw CheckFailure(message: "cannot inspect keychain interaction policy")
        }
        defer { _ = SecKeychainSetUserInteractionAllowed(original.boolValue) }
        _ = SecKeychainSetUserInteractionAllowed(true)
        var legacyAllowsUI = true
        var modernAllowsUI = true
        let fixture = Data("synthetic-quota-check".utf8)
        let result = Credentials.read(service: "synthetic-test", copyMatching: { query, output in
            var allowed: DarwinBoolean = true
            _ = SecKeychainGetUserInteractionAllowed(&allowed)
            legacyAllowsUI = allowed.boolValue
            let attributes = query as NSDictionary
            let refusesUI = (attributes[kSecUseAuthenticationUI as String] as? String) == (kSecUseAuthenticationUIFail as String)
            modernAllowsUI = !refusesUI && (attributes[kSecUseAuthenticationContext as String] as? LAContext)?.interactionNotAllowed != true
            output?.pointee = fixture as CFData
            return errSecSuccess
        })
        try expect(!legacyAllowsUI, "RED: scheduled read still permits legacy keychain password dialogs")
        try expect(!modernAllowsUI, "modern authentication must not prompt")
        try expect(result == fixture, "authorized data must remain readable")
        var restored: DarwinBoolean = false
        _ = SecKeychainGetUserInteractionAllowed(&restored)
        try expect(restored.boolValue, "interaction policy must be restored after success")
        for status in [errSecInteractionNotAllowed, errSecAuthFailed, errSecItemNotFound] {
            let denied = Credentials.read(service: "synthetic-test", copyMatching: { _, _ in status })
            try expect(denied == nil, "denied, locked and missing items fail closed")
            _ = SecKeychainGetUserInteractionAllowed(&restored)
            try expect(restored.boolValue, "interaction policy must be restored after failure")
        }
        _ = SecKeychainSetUserInteractionAllowed(false)
        _ = Credentials.read(service: "synthetic-test", copyMatching: { _, _ in errSecItemNotFound })
        _ = SecKeychainGetUserInteractionAllowed(&restored)
        try expect(!restored.boolValue, "never enable interaction for a caller that disabled it")
        _ = SecKeychainSetUserInteractionAllowed(true)
        let concurrent = ConcurrentReadState()
        DispatchQueue.concurrentPerform(iterations: 12) { _ in
            _ = Credentials.read(service: "synthetic-test", copyMatching: { _, _ in
                concurrent.enter()
                Thread.sleep(forTimeInterval: 0.01)
                concurrent.leave()
                return errSecInteractionNotAllowed
            })
        }
        try expect(concurrent.maximum == 1 && !concurrent.allowedUI, "concurrent reads must not race the process-wide interaction flag")
        _ = SecKeychainGetUserInteractionAllowed(&restored)
        try expect(restored.boolValue, "restore policy after concurrent failures")
        // DeepSeek key import: dotenv/raw parsing and the save seam stay local and testable.
        try expect(Credentials.parseDeepSeekKey("DEEPSEEK_API_KEY=sk-synthetic-dotenv\nOTHER=x\n") == "sk-synthetic-dotenv", "dotenv key import")
        try expect(Credentials.parseDeepSeekKey("export DEEPSEEK_API_KEY=\"sk-synthetic-quoted\"\n") == "sk-synthetic-quoted", "export prefix and quotes are stripped")
        try expect(Credentials.parseDeepSeekKey("sk-synthetic-raw-key\n") == "sk-synthetic-raw-key", "bare key file import")
        try expect(Credentials.parseDeepSeekKey("OTHER=1\n") == nil, "missing key is rejected")
        try expect(Credentials.parseDeepSeekKey("DEEPSEEK_API_KEY=bad key") == nil, "whitespace key is rejected")
        try expect(Credentials.parseDeepSeekKey("DEEPSEEK_API_KEY=short") == nil, "short key is rejected")
        var importedKey: String?
        let fixtureKey = "sk-synthetic-import-12345"
        try Credentials.importDeepSeekKey(fromContents: "DEEPSEEK_API_KEY=\(fixtureKey)\n", save: { importedKey = $0; return true })
        try expect(importedKey == fixtureKey, "import passes the exact key to the keychain seam")
        var saveFailure = false
        do {
            try Credentials.importDeepSeekKey(fromContents: "DEEPSEEK_API_KEY=\(fixtureKey)\n", save: { _ in false })
        } catch Credentials.ImportFailure.saveFailed { saveFailure = true }
        try expect(saveFailure, "keychain save failure surfaces")
        try await checkDeepSeekRotation(key: fixtureKey)
        print("PASS: synthetic DeepSeek key import, scoped writes and in-flight rotation")
        print("PASS: silent legacy/modern reads, readable data, denial, restoration and 12 concurrent reads")
    }

    nonisolated static func checkDeepSeekRotation(key fixtureKey: String) async throws {
        var stored: [String: Any] = [:]
        func save(_ key: String) -> Bool {
            Credentials.saveDeepSeek(key, update: { _, changes in
                stored = (changes as NSDictionary) as? [String: Any] ?? [:]
                return errSecSuccess
            }, add: { _, _ in errSecParam })
        }
        func load() -> DeepSeekCredential? {
            Credentials.deepSeekCredential(environment: [:], copyMatching: { query, output in
                guard (query as NSDictionary)[kSecReturnAttributes as String] as? Bool == true else { return errSecParam }
                output?.pointee = stored as CFDictionary
                return errSecSuccess
            })
        }
        try expect(save(fixtureKey), "synthetic Keychain update succeeds")
        let initial = load()
        try expect(initial?.scope != nil && stored[kSecValueData as String] as? Data == Data(fixtureKey.utf8), "read the opaque epoch together with the unchanged key representation")
        let response = Data(#"{"balance_infos":[{"currency":"CNY","total_balance":"8"}]}"#.utf8)
        let steady = await ProviderClient.readDeepSeek(credential: load, fetch: { _ in response })
        try expect(steady.snapshot.balance == "8" && steady.credential == initial, "unchanged credential accepts the response")
        let rotated = await ProviderClient.readDeepSeek(credential: load, fetch: { _ in
            _ = save("sk-synthetic-rotated-12345")
            return response
        })
        try expect(load()?.scope != initial?.scope && rotated.snapshot.balance == nil && rotated.credential == nil, "rotation during a request discards the old balance")
        // An older binary updates the item value but leaves the newer attribute intact.
        stored[kSecValueData as String] = Data("sk-synthetic-legacy-writer".utf8)
        let changedByLegacyWriter = load()
        try expect(changedByLegacyWriter != nil && changedByLegacyWriter?.scope == nil,
                   "a marker for a different key must not authorize history restoration")
    }
}
