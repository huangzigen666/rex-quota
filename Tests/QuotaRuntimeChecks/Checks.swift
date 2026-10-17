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
    static func main() throws {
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
        print("PASS: silent legacy/modern reads, readable data, denial, restoration and 12 concurrent reads")
    }
}
