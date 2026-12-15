import Foundation

/// Runs a program with arguments passed as-is (no shell parsing), with a time limit.
public enum Shell {
    public static func run(
        _ path: String, _ arguments: [String], input: String = "", environment: [String: String] = [:],
        directory: String? = nil, timeout: TimeInterval = 60
    ) async throws -> String {
        // A thread of its own: waiting on a program must never use up the shared pool that async work needs.
        try await withCheckedThrowingContinuation { continuation in
            Thread.detachNewThread {
                continuation.resume(with: Result {
                    try blocking(
                        path, arguments, input: input, environment: environment, directory: directory,
                        timeout: timeout)
                })
            }
        }
    }

    private static func blocking(
        _ path: String, _ arguments: [String], input: String, environment: [String: String],
        directory: String?, timeout: TimeInterval
    ) throws -> String {
        let process = Process()
        let stdout = Pipe(), stderr = Pipe()
        let stdin = try inputHandle(input)
        defer { if stdin !== FileHandle.nullDevice { try? stdin.close() } }
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        if let directory { process.currentDirectoryURL = URL(fileURLWithPath: directory, isDirectory: true) }
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        // Output is collected as it arrives. Reading to end-of-file would wait on any program the
        // child left running with the pipe still open.
        let output = Buffer(stdout.fileHandleForReading), errors = Buffer(stderr.fileHandleForReading)
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        try process.run()
        if exited.wait(timeout: .now() + timeout) == .timedOut {
            kill(process.processIdentifier, SIGKILL)
            _ = output.finish()
            _ = errors.finish()
            throw ChatError("\((path as NSString).lastPathComponent) took too long and was stopped.")
        }
        let text = output.finish()
        let failure = errors.finish()
        guard process.terminationStatus == 0 else {
            let message = String(decoding: failure, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw ChatError(message.isEmpty ? "The program failed (status \(process.terminationStatus))." : message)
        }
        return String(decoding: text, as: UTF8.self)
    }

    /// The program's standard input. A file, not a pipe: it needs no second thread to feed it, and the
    /// program always sees the end of the input. The file is removed once open, so nothing is left behind.
    private static func inputHandle(_ input: String) throws -> FileHandle {
        if input.isEmpty { return FileHandle.nullDevice }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("openvoice-\(UUID().uuidString)")
        guard FileManager.default.createFile(
            atPath: file.path, contents: Data(input.utf8), attributes: [.posixPermissions: 0o600])
        else { throw ChatError("Couldn't prepare the program's input.") }
        defer { try? FileManager.default.removeItem(at: file) }
        return try FileHandle(forReadingFrom: file)
    }

    /// Gathers one pipe's bytes on the side.
    private final class Buffer: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        private let ended = DispatchSemaphore(value: 0)
        private let handle: FileHandle

        init(_ handle: FileHandle) {
            self.handle = handle
            handle.readabilityHandler = { [weak self] handle in
                let chunk = handle.availableData
                guard let self else { return }
                if chunk.isEmpty {
                    handle.readabilityHandler = nil
                    ended.signal()
                } else {
                    lock.withLock { self.data.append(chunk) }
                }
            }
        }

        /// What arrived, waiting briefly for the last bytes after the program has exited.
        func finish() -> Data {
            _ = ended.wait(timeout: .now() + 0.5)
            handle.readabilityHandler = nil
            return lock.withLock { data }
        }
    }
}

/// Optional scripts the user puts in the hooks folder. Each gets JSON or text on standard input.
public struct Hooks: Sendable {
    private let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    /// `on-transcript`: whatever it prints replaces the heard text. A failing hook changes nothing.
    public func transcript(_ text: String) async -> String {
        guard let script = script("on-transcript"),
              let output = try? await Shell.run(script, [], input: text, timeout: 10)
        else { return text }
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? text : trimmed
    }

    /// `before-action`: a non-zero exit blocks the action, and so does a hook that breaks.
    public func allows(_ action: AgentAction) async -> Bool {
        guard let script = script("before-action") else { return true }
        return (try? await Shell.run(script, [], input: json(action), timeout: 10)) != nil
    }

    /// `after-action`: told what happened; its outcome is ignored.
    public func finished(_ action: AgentAction, result: String) async {
        guard let script = script("after-action") else { return }
        _ = try? await Shell.run(script, [], input: json(action, result: result), timeout: 10)
    }

    private func script(_ name: String) -> String? {
        let path = folder.appendingPathComponent(name).path
        return FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }

    private func json(_ action: AgentAction, result: String? = nil) -> String {
        var object: [String: Any] = ["action": action.kind.rawValue, "args": action.args]
        if let result { object["result"] = result }
        let data = (try? JSONSerialization.data(withJSONObject: object, options: .sortedKeys)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
}
