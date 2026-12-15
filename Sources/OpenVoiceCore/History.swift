import Foundation

public struct HistoryEntry: Codable, Identifiable, Sendable {
    public var id = UUID()
    public var date: Date
    public var mode: VoiceMode
    public var words: Int
    public var seconds: Double
    public var app: String
    public var text: String

    public init(date: Date, mode: VoiceMode, words: Int, seconds: Double, app: String, text: String) {
        self.date = date
        self.mode = mode
        self.words = words
        self.seconds = seconds
        self.app = app
        self.text = text
    }

    /// Uses the system word breaker, so languages without spaces count correctly.
    public static func wordCount(_ text: String) -> Int {
        var count = 0
        text.enumerateSubstrings(in: text.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, _ in
            count += 1
        }
        return count
    }
}

public struct Insights: Sendable {
    public static let typingWordsPerMinute = 40.0

    public let totalWords: Int
    public let sessions: Int
    public let wordsPerMinute: Int
    public let minutesSaved: Double
    public let streakDays: Int
    public let daily: [(date: Date, words: Int)]

    public init(
        entries: [HistoryEntry], now: Date = Date(), calendar: Calendar = .current,
        typingSpeed: Double = Insights.typingWordsPerMinute
    ) {
        // Typed requests have no speaking time and don't count as speech.
        let words = entries.filter { $0.seconds > 0 }.reduce(0) { $0 + $1.words }
        let minutes = entries.reduce(0) { $0 + $1.seconds } / 60
        totalWords = words
        sessions = entries.count
        wordsPerMinute = minutes > 0 ? Int((Double(words) / minutes).rounded()) : 0
        minutesSaved = max(0, Double(words) / max(1, typingSpeed) - minutes)

        let byDay = Dictionary(grouping: entries) { calendar.startOfDay(for: $0.date) }
        let today = calendar.startOfDay(for: now)
        func day(_ back: Int) -> Date { calendar.date(byAdding: .day, value: -back, to: today) ?? today }
        daily = (0..<7).reversed().map { back in
            (day(back), byDay[day(back), default: []].filter { $0.seconds > 0 }.reduce(0) { $0 + $1.words })
        }
        // A streak survives until the end of the day after the last use.
        var back = byDay[today] == nil ? 1 : 0
        var streak = 0
        while byDay[day(back)] != nil {
            streak += 1
            back += 1
        }
        streakDays = streak
    }
}

/// A JSON file that never silently destroys data it cannot read.
public struct JSONStore<Value: Codable & Sendable>: Sendable {
    public let url: URL
    private let fallback: Value

    public init(url: URL, fallback: Value) {
        self.url = url
        self.fallback = fallback
    }

    public func load() -> Value {
        guard let data = try? Data(contentsOf: url) else { return fallback }
        if let value = try? JSONDecoder().decode(Value.self, from: data) { return value }
        if let value = overlayOnFallback(data) { return value }
        let backup = url.appendingPathExtension("unreadable")
        try? FileManager.default.removeItem(at: backup)
        try? FileManager.default.moveItem(at: url, to: backup)
        return fallback
    }

    /// A file written before a field existed still loads: its values are laid over the fallback's.
    private func overlayOnFallback(_ data: Data) -> Value? {
        guard let base = try? JSONEncoder().encode(fallback),
              var merged = try? JSONSerialization.jsonObject(with: base) as? [String: Any],
              let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        merged.merge(saved) { $1 }
        guard let combined = try? JSONSerialization.data(withJSONObject: merged) else { return nil }
        return try? JSONDecoder().decode(Value.self, from: combined)
    }

    public func save(_ value: Value) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
