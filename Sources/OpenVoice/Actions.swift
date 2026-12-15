import AppKit
import EventKit
import OpenVoiceCore

/// Carries out an action that has already been allowed. Returns a short text to show or hand to the model.
struct Actions {
    let preferences: Preferences
    let hub: IntegrationHub

    func run(_ action: AgentAction) async throws -> String {
        let args = action.args
        func required(_ key: String) throws -> String {
            guard let value = args[key], !value.isEmpty else { throw ChatError("Missing \(key).") }
            return value
        }
        switch action.kind {
        case .answer, .edit:
            return args["text"] ?? ""
        case .openApp:
            return try await openApp(required("name"))
        case .openURL:
            guard let url = AgentAction.webURL(try required("url")) else {
                throw ChatError("Only web addresses can be opened.")
            }
            NSWorkspace.shared.open(url)
            return "Opened \(url.host() ?? "the page")."
        case .webSearch:
            try open("https://duckduckgo.com/", ["q": required("query")])
            return "Searching the web."
        case .webAnswer:
            return try await search(required("query"))
        case .weather:
            try blockedByPrivateMode("Weather")
            let place = args["place"] ?? ""
            guard !place.isEmpty else { return "Tell me which city you want the weather for." }
            return try await Weather.report(for: place)
        case .showMap:
            let query = try required("query")
            let from = args["from"] ?? ""
            try open("maps://", from.isEmpty ? ["q": query] : ["saddr": from, "daddr": query])
            return "Opened Maps."
        case .readCalendar:
            return try await Readers.calendar(days: Int(args["days"] ?? "") ?? 1)
        case .readReminders:
            return try await Readers.reminders()
        case .readMail:
            return try await Readers.unreadMail()
        case .findFiles:
            let found = try await Shell.run("/usr/bin/mdfind", ["-name", required("query")])
                .split(separator: "\n").prefix(8)
            return found.isEmpty ? "No files found." : found.joined(separator: "\n")
        case .createReminder:
            return try await createReminder(title: required("title"), due: args["due"])
        case .createEvent:
            return try await createEvent(title: required("title"), start: required("start"), end: args["end"])
        case .createNote:
            let html = { (text: String) in
                text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                    .replacingOccurrences(of: "\n", with: "<br>")
            }
            let title = args["title"].flatMap { $0.isEmpty ? nil : "<h1>\(html($0))</h1>" } ?? ""
            // Values are passed as script arguments, never spliced into the script.
            try await appleScript(
                "tell application \"Notes\" to make new note with properties {body:(item 1 of argv)}",
                title + html(try required("body")))
            return "Note saved."
        case .draftEmail:
            var components = URLComponents()
            components.scheme = "mailto"
            components.path = args["to"] ?? ""
            components.queryItems = [
                URLQueryItem(name: "subject", value: args["subject"] ?? ""),
                URLQueryItem(name: "body", value: args["body"] ?? ""),
            ]
            guard let url = components.url, NSWorkspace.shared.open(url) else {
                throw ChatError("No mail app could open the draft.")
            }
            return "Draft opened. Nothing was sent."
        case .sendMessage:
            try await appleScript(
                "tell application \"Messages\" to send (item 2 of argv) to participant (item 1 of argv) "
                    + "of (1st account whose service type = iMessage)",
                try required("to"), try required("body"))
            return "Message sent."
        case .music:
            return try await music(required("command").lowercased(), app: args["app"] ?? "")
        case .runShortcut:
            let name = try required("name")
            guard await Shortcuts.names().contains(name) else { throw ChatError("There is no Shortcut called \(name).") }
            let input = args["input"] ?? ""
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("openvoice-\(UUID()).txt")
            defer { try? FileManager.default.removeItem(at: file) }
            if !input.isEmpty { try Data(input.utf8).write(to: file) }
            let output = try await Shell.run(
                Shortcuts.path, ["run", name] + (input.isEmpty ? [] : ["--input-path", file.path]), timeout: 120)
            return output.isEmpty ? "Ran \(name)." : String(output.prefix(2000))
        case .askAgent:
            return try await askCodingAgent(args["agent"] ?? "claude", task: required("task"))
        case .mcp:
            return try await hub.call(
                server: required("server"), tool: required("tool"), argumentsJSON: args["arguments"] ?? "{}")
        case .remember, .schedule:
            throw ChatError("That is handled by the app.")
        }
    }

    private func blockedByPrivateMode(_ what: String) throws {
        if preferences.privateMode { throw ChatError("\(what) is off while private mode is on.") }
    }

    private func open(_ address: String, _ query: [String: String]) throws {
        var components = URLComponents(string: address)
        components?.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = components?.url, NSWorkspace.shared.open(url) else { throw ChatError("Couldn't open that.") }
    }

    /// Numbered results the model can cite.
    private func search(_ query: String) async throws -> String {
        try blockedByPrivateMode("Web search")
        let engine = preferences.searchEngine
        let service = try WebSearch(
            engine: engine, key: engine.requiresKey ? KeyStore.read("search:\(engine.rawValue)") : "",
            address: preferences.searxngAddress)
        let results = try await service.search(query)
        if results.isEmpty { return "No results for \(query)." }
        return results.enumerated()
            .map { "[\($0.offset + 1)] \($0.element.title)\n\($0.element.url)\n\($0.element.snippet)" }
            .joined(separator: "\n\n")
    }

    private func music(_ command: String, app: String) async throws -> String {
        let spotify = app.lowercased().contains("spotify")
        let player = spotify ? "Spotify" : "Music"
        var commands = [
            "play": "play", "pause": "pause", "next": "next track", "previous": "previous track",
            "now": "get name of current track & \" by \" & artist of current track",
        ]
        if !spotify { commands["lyrics"] = "get lyrics of current track" }
        guard let script = commands[command] else { throw ChatError("\(player) can't do \(command).") }
        let output = try await Shell.run("/usr/bin/osascript", ["-e", "tell application \"\(player)\" to \(script)"])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return output.isEmpty ? "Done." : output
    }

    /// Read-only on purpose. Claude Code: `--restricted` removes the tools that run commands or fetch pages,
    /// ignores your settings files and keeps file access inside the working folder; plan mode makes no edits.
    /// Codex: a read-only sandbox, without your config file or a saved session.
    private func askCodingAgent(_ name: String, task: String) async throws -> String {
        let folder = preferences.codingFolder
        var isDirectory: ObjCBool = false
        guard preferences.codingAgents, !folder.isEmpty,
              FileManager.default.fileExists(atPath: folder, isDirectory: &isDirectory), isDirectory.boolValue
        else { throw ChatError("Choose a folder for coding agents in Settings first.") }
        let arguments: [String]
        switch name.lowercased() {
        case "claude":
            arguments = ["claude", "-p", "--restricted", "--strict-mcp-config", "--permission-mode", "plan", " \(task)"]
        case "codex":
            arguments = ["codex", "exec", "--sandbox", "read-only", "--ignore-user-config", "--ephemeral",
                         "--skip-git-repo-check", " \(task)"]
        default:
            throw ChatError("Open Voice OS can ask claude or codex.")
        }
        let path = (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin")
            + ":\(NSHomeDirectory())/.local/bin:/opt/homebrew/bin:/usr/local/bin"
        let output = try await Shell.run(
            "/bin/zsh", ["-lc", "exec \"$0\" \"$@\""] + arguments, environment: ["PATH": path],
            directory: folder, timeout: 300)
        return String(output.prefix(4000))
    }

    private func appleScript(_ line: String, _ values: String...) async throws {
        _ = try await Shell.run("/usr/bin/osascript", ["-e", "on run argv", "-e", line, "-e", "end run", "--"] + values)
    }

    private func openApp(_ name: String) async throws -> String {
        let folders = ["/Applications", "/System/Applications", "/System/Applications/Utilities",
                       NSHomeDirectory() + "/Applications"]
        let apps = folders.flatMap { folder in
            ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [])
                .filter { $0.hasSuffix(".app") }
                .map { (name: String($0.dropLast(4)), path: "\(folder)/\($0)") }
        }
        let wanted = name.lowercased()
        guard let app = apps.first(where: { $0.name.lowercased() == wanted })
            ?? apps.first(where: { $0.name.lowercased().contains(wanted) })
        else { throw ChatError("No app called \(name) was found.") }
        _ = try await NSWorkspace.shared.openApplication(
            at: URL(fileURLWithPath: app.path), configuration: NSWorkspace.OpenConfiguration())
        return "Opened \(app.name)."
    }

    private func createReminder(title: String, due: String?) async throws -> String {
        let store = EKEventStore()
        guard try await store.requestFullAccessToReminders() else {
            throw ChatError("Allow Open Voice OS to use Reminders in System Settings.")
        }
        let reminder = EKReminder(eventStore: store)
        reminder.title = title
        reminder.calendar = store.defaultCalendarForNewReminders()
        if let due, !due.isEmpty {
            guard let date = AgentAction.date(due) else { throw ChatError("I couldn't read the date \(due).") }
            reminder.dueDateComponents = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute], from: date)
            reminder.addAlarm(EKAlarm(absoluteDate: date))
        }
        try store.save(reminder, commit: true)
        return "Reminder added."
    }

    private func createEvent(title: String, start: String, end: String?) async throws -> String {
        guard let from = AgentAction.date(start) else { throw ChatError("I couldn't read the date \(start).") }
        let store = EKEventStore()
        guard try await store.requestWriteOnlyAccessToEvents() else {
            throw ChatError("Allow Open Voice OS to add calendar events in System Settings.")
        }
        let event = EKEvent(eventStore: store)
        event.title = title
        event.startDate = from
        event.endDate = end.flatMap(AgentAction.date).flatMap { $0 > from ? $0 : nil }
            ?? from.addingTimeInterval(3600)
        event.calendar = store.defaultCalendarForNewEvents
        try store.save(event, span: .thisEvent)
        return "Event added."
    }
}

/// The user's own Shortcuts are integrations that need no code.
enum Shortcuts {
    static let path = "/usr/bin/shortcuts"
    private static var cached: [String]?

    static func names(refresh: Bool = false) async -> [String] {
        if let cached, !refresh { return cached }
        let output = (try? await Shell.run(path, ["list"], timeout: 15)) ?? ""
        let names = output.split(separator: "\n").map(String.init)
        cached = names
        return names
    }
}
