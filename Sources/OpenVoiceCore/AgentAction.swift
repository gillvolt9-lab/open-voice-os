import Foundation

/// One step the language model asked for. Only the kinds listed here can ever run.
public struct AgentAction: Equatable, Sendable {
    public enum Kind: String, Sendable, CaseIterable {
        case answer, edit
        case openApp = "open_app", openURL = "open_url", webSearch = "web_search", webAnswer = "web_answer"
        case weather, showMap = "show_map"
        case readCalendar = "read_calendar", readReminders = "read_reminders", readMail = "read_mail"
        case findFiles = "find_files"
        case createReminder = "create_reminder", createEvent = "create_event", createNote = "create_note"
        case draftEmail = "draft_email", sendMessage = "send_message"
        case music, runShortcut = "run_shortcut", askAgent = "ask_coding_agent"
        case remember, schedule, mcp
        /// Only ever set by a spoken "scratch that", never offered to the language model.
        case undo = "undo_dictation"

        /// Looks something up and changes nothing, so its result can be handed back to the model.
        var mainField: String? {
            switch self {
            case .answer, .edit: "text"
            case .openApp: "name"
            case .openURL: "url"
            case .webSearch, .webAnswer, .findFiles, .showMap: "query"
            case .weather: "place"
            default: nil
            }
        }

        public var isRead: Bool {
            [.webAnswer, .weather, .readCalendar, .readReminders, .readMail, .findFiles].contains(self)
        }
    }

    public var kind: Kind
    public var args: [String: String]

    public init(kind: Kind, args: [String: String]) {
        self.kind = kind
        self.args = args
    }

    public static func parse(_ output: String) -> AgentAction {
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let object = object(in: text), let name = object["action"] as? String
        else { return AgentAction(kind: .answer, args: ["text": text]) }
        // Small models sometimes put the real action inside an answer.
        if name == "answer", let inner = (object["args"] as? [String: Any])?["text"] as? String,
           inner.hasPrefix("{"), self.object(in: inner)?["action"] is String {
            return parse(inner)
        }

        guard let kind = Kind(rawValue: name) else {
            return AgentAction(kind: .answer, args: ["text": "I can't do that yet (\(name))."])
        }
        var raw = object["args"] as? [String: Any] ?? [:]
        // "args": "Paris" instead of {"text": "Paris"}, for actions with one obvious field.
        if let bare = object["args"] as? String, let field = kind.mainField { raw = [field: bare] }
        let args = raw.mapValues { value -> String in
            if let string = value as? String { return string }
            guard JSONSerialization.isValidJSONObject(value),
                  let data = try? JSONSerialization.data(withJSONObject: value, options: .sortedKeys)
            else { return "\(value)" }
            return String(decoding: data, as: UTF8.self)
        }
        return AgentAction(kind: kind, args: args)
    }

    /// The first JSON object in the text, tolerating prose around it and stray closing braces.
    private static func object(in text: String) -> [String: Any]? {
        guard let start = text.firstIndex(of: "{") else { return nil }
        var end = text.endIndex
        for _ in 0..<4 {
            guard let brace = text[start..<end].lastIndex(of: "}") else { return nil }
            if let object = try? JSONSerialization.jsonObject(with: Data(text[start...brace].utf8)) as? [String: Any] {
                return object
            }
            end = brace
        }
        return nil
    }

    /// Anything that writes, sends or runs a program is reviewed first. When the request carried text the
    /// user didn't speak (selection, screen, mail, web), anything that leaves the Mac is reviewed too.
    public func needsConfirmation(untrustedContext: Bool) -> Bool {
        switch kind {
        case .createReminder, .createEvent, .createNote, .draftEmail, .sendMessage,
             .runShortcut, .askAgent, .remember, .schedule, .mcp:
            true
        case .openApp, .openURL, .webSearch, .webAnswer, .weather, .showMap, .music:
            untrustedContext
        case .answer, .edit, .readCalendar, .readReminders, .readMail, .findFiles, .undo:
            false
        }
    }

    public static func webURL(_ string: String) -> URL? {
        let full = string.contains(":") ? string : "https://\(string)"
        guard let url = URL(string: full), ["http", "https"].contains(url.scheme?.lowercased()), url.host() != nil
        else { return nil }
        return url
    }

    public static func date(_ string: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd HH:mm:ss"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: string) { return date }
        }
        return nil
    }

    /// The inverse of `date(_:)`, for values the user changed on the review card.
    public static func string(from date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return formatter.string(from: date)
    }

    /// The first value the action can't do without, if the model left it out.
    public var missingField: String? {
        let required: [String] = switch kind {
        case .answer, .edit: ["text"]
        case .openApp: ["name"]
        case .openURL: ["url"]
        case .webSearch, .webAnswer, .findFiles, .showMap: ["query"]
        case .createReminder: ["title"]
        case .createEvent: ["title", "start"]
        case .createNote: ["body"]
        case .draftEmail, .sendMessage: ["to", "body"]
        case .music: ["command"]
        case .runShortcut: ["name"]
        case .askAgent: ["task"]
        case .remember: ["fact"]
        case .schedule: ["prompt", "time"]
        case .mcp: ["server", "tool"]
        case .weather, .readCalendar, .readReminders, .readMail, .undo: []
        }
        return required.first { args[$0, default: ""].isEmpty }
    }
}
