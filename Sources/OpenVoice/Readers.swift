import EventKit
import Foundation
import OpenVoiceCore

/// Looks things up in the Mac's own apps. Google, Outlook and iCloud accounts added to macOS show up here too.
nonisolated enum Readers {
    static func calendar(days: Int) async throws -> String {
        let store = EKEventStore()
        guard try await store.requestFullAccessToEvents() else {
            throw ChatError("Allow Open Voice OS to read your calendar in System Settings.")
        }
        let start = Calendar.current.startOfDay(for: Date())
        let end = Calendar.current.date(byAdding: .day, value: min(max(days, 1), 31), to: start) ?? start
        let events = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
            .filter { $0.endDate > Date() }
            .sorted { $0.startDate < $1.startDate }
            .prefix(15)
        if events.isEmpty { return "Nothing on the calendar." }
        return events.map {
            "\($0.startDate.formatted(date: .abbreviated, time: $0.isAllDay ? .omitted : .shortened)) "
                + ($0.title ?? "Untitled")
        }.joined(separator: "\n")
    }

    static func reminders() async throws -> String {
        let store = EKEventStore()
        guard try await store.requestFullAccessToReminders() else {
            throw ChatError("Allow Open Voice OS to use Reminders in System Settings.")
        }
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        let lines: [String] = await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { found in
                continuation.resume(returning: (found ?? []).prefix(20).map { reminder in
                    let due = reminder.dueDateComponents.flatMap { Calendar.current.date(from: $0) }
                    return (reminder.title ?? "Untitled")
                        + (due.map { " (\($0.formatted(date: .abbreviated, time: .shortened)))" } ?? "")
                })
            }
        }
        return lines.isEmpty ? "No open reminders." : lines.joined(separator: "\n")
    }

    static func unreadMail() async throws -> String {
        let script = """
        tell application "Mail"
            set out to ""
            set found to (messages of inbox whose read status is false)
            repeat with i from 1 to (count of found)
                if i > 8 then exit repeat
                set m to item i of found
                set out to out & (sender of m) & " | " & (subject of m) & linefeed
            end repeat
            return out
        end tell
        """
        let text = try await Shell.run("/usr/bin/osascript", ["-e", script])
        return text.isEmpty ? "No unread mail." : text
    }
}
