import Foundation

public struct MCPServerConfig: Codable, Equatable, Sendable {
    /// A program to run (stdio), or
    public var command: String?
    public var args: [String]?
    public var env: [String: String]?
    /// a remote server's address (Streamable HTTP).
    public var url: String?
    public var headers: [String: String]?

    public init(command: String, args: [String]?, env: [String: String]? = nil) {
        self.command = command
        self.args = args
        self.env = env
    }

    public init(url: String, headers: [String: String]? = nil) {
        self.url = url
        self.headers = headers
    }

    /// Names of the Keychain secrets this server asks for.
    public var secretNames: [String] {
        let values = Array((env ?? [:]).values) + Array((headers ?? [:]).values)
        return values.compactMap { value in
            value.range(of: "keychain:").map { String(value[$0.upperBound...]) }
        }.sorted()
    }

    /// Where those secrets would end up: the server's origin, or the whole command line.
    public var destination: String {
        if let url = url.flatMap(URL.init(string:)), let host = url.host() {
            return "\(url.scheme ?? "")://\(host)" + (url.port.map { ":\($0)" } ?? "")
        }
        return ([command ?? ""] + (args ?? [])).joined(separator: " ")
    }

    public static func parse(_ data: Data) throws -> [String: MCPServerConfig] {
        struct File: Decodable { var mcpServers: [String: MCPServerConfig] }
        return try JSONDecoder().decode(File.self, from: data).mcpServers
    }
}

public struct MCPTool: Equatable, Sendable {
    public var name: String
    public var description: String
    public var readOnly: Bool
    public var inputSchema: String

    public init(name: String, description: String, readOnly: Bool, inputSchema: String) {
        self.name = name
        self.description = description
        self.readOnly = readOnly
        self.inputSchema = inputSchema
    }
}

public struct MCPError: LocalizedError, Sendable {
    public let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// A minimal Model Context Protocol client over stdio: initialize, list tools, call a tool.
public actor MCPClient {
    private static let timeout: Duration = .seconds(30)
    private let config: MCPServerConfig
    private var process: Process?
    private var input: FileHandle?
    private var nextID = 0
    private var pending: [Int: CheckedContinuation<Data, any Error>] = [:]
    private let secret: @Sendable (String) -> String
    private var headers: [String: String] = [:]
    private var connected = false

    /// `secret` looks up values written as `keychain:name` in the settings file.
    public init(config: MCPServerConfig, secret: @escaping @Sendable (String) -> String = { _ in "" }) {
        self.config = config
        self.secret = secret
    }

    public func tools() async throws -> [MCPTool] {
        try await connect()
        var tools: [MCPTool] = []
        var cursor: String?
        repeat {
            let result = try await request("tools/list", cursor.map { ["cursor": $0] } ?? [:])
            for tool in result["tools"] as? [[String: Any]] ?? [] {
                guard let name = tool["name"] as? String else { continue }
                let schema = (tool["inputSchema"] as? [String: Any])
                    .flatMap { try? JSONSerialization.data(withJSONObject: $0, options: .sortedKeys) }
                let hints = tool["annotations"] as? [String: Any]
                tools.append(MCPTool(
                    name: name,
                    description: tool["description"] as? String ?? "",
                    readOnly: hints?["readOnlyHint"] as? Bool ?? false,
                    inputSchema: schema.map { String(decoding: $0, as: UTF8.self) } ?? "{}"))
            }
            cursor = result["nextCursor"] as? String
        } while cursor != nil
        return tools
    }

    public func call(_ tool: String, argumentsJSON: String) async throws -> String {
        try await connect()
        let trimmed = argumentsJSON.isEmpty ? "{}" : argumentsJSON
        guard let arguments = try JSONSerialization.jsonObject(with: Data(trimmed.utf8)) as? [String: Any]
        else { throw MCPError("Tool arguments must be a JSON object.") }
        let result = try await request("tools/call", ["name": tool, "arguments": arguments])
        var text = (result["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }
            .joined(separator: "\n")
        if text.isEmpty, let structured = result["structuredContent"],
           let data = try? JSONSerialization.data(withJSONObject: structured, options: [.prettyPrinted, .sortedKeys]) {
            text = String(decoding: data, as: UTF8.self)
        }
        if result["isError"] as? Bool == true { throw MCPError(text.isEmpty ? "The tool failed." : text) }
        return text
    }

    public func stop() {
        process?.terminate()
        connected = false
        headers = [:]
        closed()
    }

    private func connect() async throws {
        if config.url != nil {
            if !connected { try await connectRemote() }
            return
        }
        if process?.isRunning == true { return }
        guard let command = config.command else { throw MCPError("This server needs a command or a url.") }
        let process = Process()
        let stdin = Pipe(), stdout = Pipe()
        // `env` resolves the command on PATH without a shell, so arguments are never re-interpreted.
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [command] + (config.args ?? [])
        var environment = ProcessInfo.processInfo.environment.merging(try resolve(config.env ?? [:])) { $1 }
        environment["PATH"] = (environment["PATH"] ?? "/usr/bin:/bin") + ":/opt/homebrew/bin:/usr/local/bin"
        process.environment = environment
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        try process.run()
        self.process = process
        input = stdin.fileHandleForWriting
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)

        let output = stdout.fileHandleForReading
        Task.detached { [weak self] in
            do {
                for try await line in output.bytes.lines { await self?.receive(Data(line.utf8)) }
            } catch {}
            await self?.closed()
        }

        do {
            try await handshake()
        } catch {
            stop()
            throw error
        }
    }

    private func connectRemote() async throws {
        guard let address = config.url, let url = URL(string: address), let host = url.host(),
              url.scheme == "https" || (url.scheme == "http" && HTTP.isLocal(host))
        else { throw MCPError("Remote servers need an https address.") }
        headers = try resolve(config.headers ?? [:])
        try await handshake()
        connected = true
    }

    private func handshake() async throws {
        _ = try await request("initialize", [
            "protocolVersion": "2025-06-18", "capabilities": [String: Any](),
            "clientInfo": ["name": "Open Voice OS", "version": "0.2"],
        ])
        let initialized = try JSONSerialization.data(
            withJSONObject: ["jsonrpc": "2.0", "method": "notifications/initialized"])
        if config.url == nil { try write(initialized) } else { _ = try await post(initialized) }
    }

    private func resolve(_ values: [String: String]) throws -> [String: String] {
        try values.mapValues { value in
            guard let marker = value.range(of: "keychain:") else { return value }
            let name = String(value[marker.upperBound...])
            let found = secret(name)
            if found.isEmpty {
                throw MCPError("Save the secret \"\(name)\" and press Save and connect on the Integrations page.")
            }
            return value.replacingCharacters(in: marker.lowerBound..., with: found)
        }
    }

    /// One Streamable HTTP message. The reply is plain JSON or a server-sent event stream.
    private func post(_ body: Data) async throws -> Data {
        guard let url = config.url.flatMap(URL.init(string:)) else { throw MCPError("Remote address missing.") }
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("2025-06-18", forHTTPHeaderField: "MCP-Protocol-Version")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (bytes, response) = try await URLSession.shared.bytes(for: request, delegate: NoRedirects())
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            // An expired session: start over on the next call.
            if status == 404 { connected = false; headers = [:] }
            throw MCPError(status == 401 ? "The server refused the sign-in (401)."
                                         : "The server answered with status \(status).")
        }
        if let session = http.value(forHTTPHeaderField: "Mcp-Session-Id") { headers["Mcp-Session-Id"] = session }
        var data = Data()
        if http.value(forHTTPHeaderField: "Content-Type")?.contains("text/event-stream") == true {
            // Stop at our reply: a server may keep the stream open.
            for try await line in bytes.lines where line.hasPrefix("data:") {
                let payload = Data(line.dropFirst(5).utf8)
                let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any]
                if object?["id"] != nil, object?["method"] == nil { return payload }
            }
        } else {
            for try await byte in bytes {
                data.append(byte)
                if data.count > 4_000_000 { throw MCPError("The server's reply was too large.") }
            }
        }
        return data
    }

    private func request(_ method: String, _ params: [String: Any]) async throws -> [String: Any] {
        nextID += 1
        let id = nextID
        let message: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method, "params": params]
        let data = try JSONSerialization.data(withJSONObject: message)
        if config.url != nil { return try decode(try await post(data)) }
        let timer = Task {
            try await Task.sleep(for: Self.timeout)
            self.fail(id, MCPError("The integration server did not answer."))
        }
        defer { timer.cancel() }
        let reply = try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            do {
                try write(data)
            } catch {
                fail(id, error)
            }
        }
        return try decode(reply)
    }

    private func decode(_ reply: Data) throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: reply) as? [String: Any]
        if let error = object?["error"] as? [String: Any] {
            throw MCPError(error["message"] as? String ?? "The integration server returned an error.")
        }
        return object?["result"] as? [String: Any] ?? [:]
    }

    private func write(_ data: Data) throws {
        guard let input else { throw MCPError("The integration server is not running.") }
        try input.write(contentsOf: data + Data([0x0A]))
    }

    private func receive(_ line: Data) {
        // Servers sometimes print logs on stdout; anything that isn't a reply we wait for is skipped.
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              object["method"] == nil, let id = object["id"] as? Int
        else { return }
        pending.removeValue(forKey: id)?.resume(returning: line)
    }

    private func fail(_ id: Int, _ error: any Error) {
        pending.removeValue(forKey: id)?.resume(throwing: error)
    }

    private func closed() {
        for id in pending.keys { fail(id, MCPError("The integration server stopped.")) }
        process = nil
        input = nil
    }
}
