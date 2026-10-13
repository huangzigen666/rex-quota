import Foundation
import Darwin

// Each instance owns exactly one child. No shell, no broad process-name kills.
public final class ChildCommand: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    public init() {}
    public func cancel() { lock.withLock { cancelled = true } }
    private var isCancelled: Bool { lock.withLock { cancelled } }
    public func run(executable: URL, arguments: [String], directory: URL, environment: [String: String], timeout: Double = 25, codexRPC: Bool = false) async throws -> Data {
        try await withTaskCancellationHandler {
            try await Task.detached(priority: .utility) { [self] in
                try blockingRun(executable: executable, arguments: arguments, directory: directory, environment: environment, timeout: timeout, codexRPC: codexRPC)
            }.value
        } onCancel: { self.cancel() }
    }
    private func blockingRun(executable: URL, arguments: [String], directory: URL, environment: [String: String], timeout: Double, codexRPC: Bool) throws -> Data {
        if isCancelled { throw QuotaFailure.cancelled }
        let process = Process(); let output = Pipe(); let input = Pipe()
        process.executableURL = executable; process.arguments = arguments; process.currentDirectoryURL = directory; process.environment = environment
        process.standardOutput = output; process.standardInput = input; process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw QuotaFailure.unavailable }
        let pid = process.processIdentifier
        defer {
            try? input.fileHandleForWriting.close()
            if process.isRunning {
                process.terminate()
                let grace = ProcessInfo.processInfo.systemUptime + 0.5
                while process.isRunning && ProcessInfo.processInfo.systemUptime < grace { usleep(10_000) }
                if process.isRunning { kill(pid, SIGKILL) }
            }
            process.waitUntilExit()
            try? output.fileHandleForReading.close()
        }
        func send(_ object: [String: Any]) throws {
            var bytes = try JSONSerialization.data(withJSONObject: object); bytes.append(10)
            do { try input.fileHandleForWriting.write(contentsOf: bytes) } catch { throw QuotaFailure.unavailable }
        }
        // A child closing stdin must not deliver SIGPIPE to the desktop app.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        if codexRPC {
            try send(["id": 1, "method": "initialize", "params": ["clientInfo": ["name": "rex_quota", "title": "余量", "version": "0.3.0"], "capabilities": ["experimentalApi": false]]])
        } else { try? input.fileHandleForWriting.close() }
        let fd = output.fileHandleForReading.fileDescriptor
        guard fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK) != -1 else { throw QuotaFailure.unavailable }
        var buffer = Data(); var received = 0; var initialized = false
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var bytes = [UInt8](repeating: 0, count: 16_384)
        while true {
            if isCancelled { throw QuotaFailure.cancelled }
            if ProcessInfo.processInfo.systemUptime >= deadline { throw QuotaFailure.timeout }
            var descriptor = pollfd(fd: fd, events: Int16(POLLIN | POLLHUP), revents: 0)
            let polled = poll(&descriptor, 1, 100)
            if polled < 0 && errno != EINTR { throw QuotaFailure.unavailable }
            var eof = false
            while true {
                let count = Darwin.read(fd, &bytes, bytes.count)
                if count > 0 {
                    received += count; guard received <= 2 * 1024 * 1024 else { throw QuotaFailure.invalidResponse }
                    buffer.append(contentsOf: bytes.prefix(count))
                } else { eof = count == 0; break }
            }
            if codexRPC {
                while let newline = buffer.firstIndex(of: 10) {
                    let line = Data(buffer[..<newline]); buffer.removeSubrange(...newline)
                    guard let message = try? QuotaParsing.object(line) else { continue }
                    if message["id"] as? Int == 1, !initialized {
                        guard message["error"] == nil else { throw QuotaFailure.unavailable }
                        initialized = true; try send(["method": "initialized"]); try send(["id": 2, "method": "account/rateLimits/read"])
                    } else if message["id"] as? Int == 2, initialized {
                        if let error = message["error"] as? [String: Any] {
                            throw (error["code"] as? Int == -32600 ? QuotaFailure.needsAuth : QuotaFailure.network)
                        }
                        guard let result = message["result"] as? [String: Any] else { throw QuotaFailure.invalidResponse }
                        return try JSONSerialization.data(withJSONObject: result)
                    }
                }
            }
            if eof {
                process.waitUntilExit()
                guard !codexRPC, process.terminationStatus == 0 else { throw QuotaFailure.unavailable }
                return buffer
            }
        }
    }
}
