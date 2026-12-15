import Foundation

/// History as files you own. Nothing is uploaded.
public enum HistoryExport {
    public static func csv(_ entries: [HistoryEntry], timeZone: TimeZone = .current) -> String {
        let formatter = Self.formatter(timeZone)
        let rows = entries.map { entry in
            [formatter.string(from: entry.date), entry.mode.rawValue, entry.app, "\(entry.words)",
             "\(Int(entry.seconds))", entry.text].map(cell).joined(separator: ",")
        }
        return (["date,mode,app,words,seconds,text"] + rows).joined(separator: "\n") + "\n"
    }

    public static func markdown(_ entries: [HistoryEntry], timeZone: TimeZone = .current) -> String {
        let formatter = Self.formatter(timeZone)
        let items = entries.sorted { $0.date > $1.date }.map { entry in
            "## \(formatter.string(from: entry.date)) · \(entry.mode == .agent ? "Agent" : "Dictation")"
                + (entry.app.isEmpty ? "" : " · \(entry.app)")
                + "\n\n\(entry.text.isEmpty ? "_Text not saved._" : entry.text)\n"
        }
        return (["# Open Voice OS history\n"] + items).joined(separator: "\n")
    }

    private static func formatter(_ timeZone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }

    /// Quoted for CSV, and a leading = + - @ is defused so a spreadsheet never runs it as a formula.
    private static func cell(_ value: String) -> String {
        let safe = value.first.map { "=+-@\t\r".contains($0) } == true ? "'" + value : value
        return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
