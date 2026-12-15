import Foundation

/// Short, unambiguous commands that run at once without a language model.
public enum FastIntent {
    public static func match(_ phrase: String) -> AgentAction? {
        let text = phrase.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        let lower = text.lowercased()
        let music = [
            "play": "play", "resume": "play", "pause": "pause", "pause the music": "pause",
            "next": "next", "next song": "next", "next track": "next", "skip": "next",
            "previous song": "previous", "previous track": "previous", "what's playing": "now",
        ]
        if ["scratch that", "undo that", "undo", "undo dictation"].contains(lower) {
            return AgentAction(kind: .undo, args: [:])
        }
        if let command = music[lower] { return AgentAction(kind: .music, args: ["command": command]) }

        for prefix in ["search for ", "google "] where lower.hasPrefix(prefix) {
            return AgentAction(kind: .webSearch, args: ["query": String(text.dropFirst(prefix.count))])
        }
        for prefix in ["open ", "launch "] where lower.hasPrefix(prefix) {
            var name = String(text.dropFirst(prefix.count))
            if name.lowercased().hasPrefix("the ") { name = String(name.dropFirst(4)) }
            if name.lowercased().hasSuffix(" app") { name = String(name.dropLast(4)) }
            // Longer phrases and addresses are for the model to sort out.
            guard (1...3).contains(name.split(separator: " ").count), !name.contains(".") else { return nil }
            return AgentAction(kind: .openApp, args: ["name": name])
        }
        return nil
    }
}
