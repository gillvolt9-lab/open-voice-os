import Foundation
import OpenVoiceCore

/// The MCP servers listed in mcp.json.
final class IntegrationHub {
    static let example = #"{"mcpServers": {}}"#

    /// Starting points. Secrets are referred to by name and kept in the Keychain.
    static let presets: [(name: String, note: String, config: MCPServerConfig)] = [
        ("linear", "Needs a Linear API key saved as \"linear\".", MCPServerConfig(
            url: "https://mcp.linear.app/mcp", headers: ["Authorization": "Bearer keychain:linear"])),
        ("github", "Needs a GitHub token saved as \"github\".", MCPServerConfig(
            url: "https://api.githubcopilot.com/mcp/", headers: ["Authorization": "Bearer keychain:github"])),
        ("notion", "Needs a Notion token saved as \"notion\". Uses Notion's own server package.", MCPServerConfig(
            command: "npx", args: ["-y", "@notionhq/notion-mcp-server@2.6.2"], env: ["NOTION_TOKEN": "keychain:notion"])),
        ("files", "Reads and writes one folder, for example an Obsidian vault. Change the path first.",
         MCPServerConfig(command: "npx", args: ["-y", "@modelcontextprotocol/server-filesystem@2.4.3",
                                                  NSHomeDirectory() + "/Documents"])),
    ]

    let url: URL
    private let approvedURL: URL
    private var clients: [String: MCPClient] = [:]
    private var cached: [String: [MCPTool]]?

    init(folder: URL) {
        url = folder.appendingPathComponent("mcp.json")
        approvedURL = folder.appendingPathComponent("approved-secrets.json")
    }

    private var approved: Set<String> {
        JSONStore<Set<String>>(url: approvedURL, fallback: []).load()
    }

    private static func uses(_ config: MCPServerConfig) -> [String] {
        config.secretNames.map { "\($0) → \(config.destination)" }
    }

    /// Secrets these settings would send somewhere the user hasn't agreed to yet.
    func unapprovedUses(in text: String) throws -> [String] {
        let servers = try MCPServerConfig.parse(Data(text.utf8))
        return Set(servers.values.flatMap(Self.uses)).subtracting(approved).sorted()
    }

    func approve(_ uses: [String]) throws {
        try JSONStore<Set<String>>(url: approvedURL, fallback: []).save(approved.union(uses))
    }

    var configText: String { (try? String(contentsOf: url, encoding: .utf8)) ?? Self.example }

    /// The settings text with one more server in it; nothing is saved or run yet.
    static func adding(_ config: MCPServerConfig, named name: String, to text: String) throws -> String {
        var servers = try MCPServerConfig.parse(Data(text.utf8))
        servers[name] = config
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(["mcpServers": servers]), as: UTF8.self)
    }

    func save(_ text: String) async throws {
        _ = try MCPServerConfig.parse(Data(text.utf8))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url, options: .atomic)
        // Server settings can hold tokens.
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        await reset()
    }

    func reset() async {
        for client in clients.values { await client.stop() }
        clients = [:]
        cached = nil
    }

    /// Tools per server; a broken server is reported and doesn't hide the others.
    func discover() async -> (tools: [String: [MCPTool]], errors: [String: String]) {
        var tools: [String: [MCPTool]] = [:]
        var errors: [String: String] = [:]
        let servers: [String: MCPServerConfig]
        do {
            servers = try MCPServerConfig.parse(Data(configText.utf8))
        } catch {
            return ([:], ["mcp.json": error.localizedDescription])
        }
        for (name, config) in servers {
            let allowed = approved
            let destination = config.destination
            let client = clients[name] ?? MCPClient(config: config, secret: { secret in
                allowed.contains("\(secret) → \(destination)") ? KeyStore.read("mcp:\(secret)") : ""
            })
            clients[name] = client
            do {
                tools[name] = try await client.tools()
            } catch {
                errors[name] = error.localizedDescription
            }
        }
        cached = tools
        return (tools, errors)
    }

    /// Small models have little room, so they get fewer tools with shorter descriptions.
    func promptLines(compact: Bool) async -> [String] {
        let tools: [String: [MCPTool]]
        if let cached { tools = cached } else { tools = await discover().tools }
        let lines = tools.sorted { $0.key < $1.key }.flatMap { server, list in
            list.map {
                "- server \(server), tool \($0.name): \($0.description.prefix(compact ? 80 : 200)) "
                    + "\($0.inputSchema.prefix(compact ? 120 : 400))"
            }
        }
        return Array(lines.prefix(compact ? 6 : 20))
    }

    func call(server: String, tool: String, argumentsJSON: String) async throws -> String {
        guard cached?[server]?.contains(where: { $0.name == tool }) == true, let client = clients[server]
        else { throw ChatError("There is no tool \(tool) on \(server).") }
        return String(try await client.call(tool, argumentsJSON: argumentsJSON).prefix(2000))
    }
}
