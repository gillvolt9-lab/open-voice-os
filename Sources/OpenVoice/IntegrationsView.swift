import AppKit
import OpenVoiceCore
import SwiftUI

struct IntegrationsView: View {
    let model: AppModel
    @State private var config = ""
    @State private var status = ""
    @State private var busy = false
    @State private var secretName = ""
    @State private var secretValue = ""
    @State private var shortcuts: [String] = []
    @State private var toApprove: [String] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Built in: apps, web, weather, maps, Calendar, Reminders, Mail, Messages, Notes, Music, "
                     + "Spotify, files, and your \(shortcuts.count) Shortcuts. Google, Outlook and iCloud accounts "
                     + "added to macOS work through Calendar and Mail.")
                Text("Other services connect as MCP servers. Local ones are programs that run on your Mac, so only "
                     + "add ones you trust. Every tool call is shown to you before it runs.")
                    .foregroundStyle(.secondary)

                HStack {
                    Menu("Add a preset") {
                        ForEach(IntegrationHub.presets, id: \.name) { preset in
                            Button("\(preset.name): \(preset.note)") {
                                do {
                                    config = try IntegrationHub.adding(preset.config, named: preset.name, to: config)
                                    status = "\(preset.note) Not tested against the live service. "
                                        + "Press Save and connect."
                                } catch {
                                    status = "Fix the settings text first: \(error.localizedDescription)"
                                }
                            }
                        }
                    }
                    .fixedSize()
                    Button("Copy settings to share") {
                        FocusedApp.copy(config)
                        status = "Copied. Check that no token is written directly in it before sharing."
                    }
                }
                TextEditor(text: $config)
                    .font(.system(.body, design: .monospaced))
                    .frame(height: 180)
                    .border(.quaternary)
                    .accessibilityLabel("MCP server configuration")
                HStack {
                    Button("Save and connect", action: review)
                        .disabled(busy)
                        .confirmationDialog(
                            "Send these saved secrets?",
                            isPresented: Binding(get: { !toApprove.isEmpty }, set: { if !$0 { toApprove = [] } })
                        ) {
                            Button("Allow") {
                                do {
                                    try model.hub.approve(toApprove)
                                    connect()
                                } catch {
                                    status = error.localizedDescription
                                }
                            }
                        } message: {
                            Text(toApprove.joined(separator: "\n")
                                 + "\nOnly allow addresses you trust with that token.")
                        }
                    if busy { ProgressView().controlSize(.small) }
                }
                if !status.isEmpty { Text(status).textSelection(.enabled) }

                GroupBox("Secrets") {
                    VStack(alignment: .leading) {
                        Text("Save a token here, then write keychain:name where it belongs in the settings.")
                            .font(.caption).foregroundStyle(.secondary)
                        HStack {
                            TextField("Name", text: $secretName).frame(width: 140)
                            SecureField("Token", text: $secretValue)
                            Button("Save") {
                                do {
                                    try KeyStore.save(secretValue, account: "mcp:\(secretName)")
                                    status = "Saved \(secretName) to the Keychain."
                                    secretValue = ""
                                    Task { await model.hub.reset() }
                                } catch {
                                    status = error.localizedDescription
                                }
                            }
                            .disabled(secretName.isEmpty)
                        }
                    }
                }
                BuilderView(model: model, config: $config, status: $status)
                GroupBox("Hooks") {
                    HStack {
                        Text("Scripts named on-transcript, before-action or after-action run at those moments.")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Open folder") {
                            let folder = model.folder.appendingPathComponent("hooks", isDirectory: true)
                            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(folder)
                        }
                    }
                }
            }
            .padding(20)
        }
        .onAppear { config = model.hub.configText }
        .task { shortcuts = await Shortcuts.names(refresh: true) }
    }

    private func review() {
        do {
            toApprove = try model.hub.unapprovedUses(in: config)
            if toApprove.isEmpty { connect() }
        } catch {
            status = "Not saved: \(error.localizedDescription)"
        }
    }

    private func connect() {
        busy = true
        Task {
            do {
                try await model.hub.save(config)
                let found = await model.hub.discover()
                let ok = found.tools.map { "\($0.key): \($0.value.count) tools" }
                let failed = found.errors.map { "\($0.key): \($0.value)" }
                status = (ok + failed).sorted().joined(separator: "\n")
                if status.isEmpty { status = "Saved. No servers configured." }
            } catch {
                status = "Not saved: \(error.localizedDescription)"
            }
            busy = false
        }
    }
}

/// Writes a small integration from a description. The code is shown, and nothing runs until the user adds it.
private struct BuilderView: View {
    let model: AppModel
    @Binding var config: String
    @Binding var status: String
    @State private var name = ""
    @State private var wish = ""
    @State private var code = ""
    @State private var busy = false

    var body: some View {
        GroupBox("Build an integration") {
            VStack(alignment: .leading) {
                TextField("Short name", text: $name, prompt: Text("dice"))
                TextField("What should it do?", text: $wish, prompt: Text("Roll dice"))
                HStack {
                    Button("Write the code", action: write).disabled(busy || name.isEmpty || wish.isEmpty)
                    if busy { ProgressView().controlSize(.small) }
                }
                if !code.isEmpty {
                    Text("Read this before adding it. It will run on your Mac with your permissions.")
                        .font(.caption).foregroundStyle(.orange)
                    TextEditor(text: $code)
                        .font(.system(.caption, design: .monospaced))
                        .frame(height: 200)
                        .accessibilityLabel("Generated server code")
                    Button("I've read it: add to settings", action: add)
                }
            }
        }
    }

    private func write() {
        busy = true
        let preferences = model.preferences
        let request = "Integration: \(wish)"
        Task {
            do {
                let reply = try await LanguageModel.complete(
                    instructions: Self.instructions, prompt: request, preferences: preferences)
                code = reply.replacingOccurrences(of: "(?m)^```.*$", with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            } catch {
                status = error.localizedDescription
            }
            busy = false
        }
    }

    private func add() {
        let safe = name.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "-" }
        guard !safe.isEmpty else { return status = "Use letters or numbers in the name." }
        do {
            let folder = model.folder.appendingPathComponent("integrations/\(safe)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("server.py")
            try Data(code.utf8).write(to: file, options: .atomic)
            config = try IntegrationHub.adding(
                MCPServerConfig(command: "python3", args: [file.path]), named: safe, to: config)
            status = "Added \(safe). Press Save and connect to start it."
            code = ""
        } catch {
            status = error.localizedDescription
        }
    }

    private static let instructions = """
    Write a Model Context Protocol server in Python 3 using only the standard library. Reply with code only.
    Read one JSON-RPC message per line from stdin and print one reply per line with flush=True.
    Ignore messages without an "id". Answer "initialize" with {"protocolVersion":"2025-06-18","capabilities":{}}.
    Answer "tools/list" with {"tools":[{"name":..., "description":..., "inputSchema":{"type":"object",...}}]}.
    Answer "tools/call" with {"content":[{"type":"text","text":...}]}. Each reply is
    {"jsonrpc":"2.0","id":...,"result":...}.
    """
}
