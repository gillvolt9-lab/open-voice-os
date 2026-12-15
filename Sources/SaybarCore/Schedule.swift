import Foundation

/// A request to run later, once or on a rhythm.
public struct ScheduledTask: Codable, Identifiable, Equatable, Sendable {
    public enum Repeat: String, Codable, CaseIterable, Sendable {
        case never, hourly, daily, weekdays, weekly
    }

    public var id = UUID()
    public var prompt: String
    public var next: Date
    public var repeats: Repeat

    public init(prompt: String, next: Date, repeats: Repeat) {
        self.prompt = prompt
        self.next = next
        self.repeats = repeats
    }

    /// The first run after `now`, or nil if it was a one-off. Missed runs are not replayed.
    public func following(after now: Date, calendar: Calendar = .current) -> Date? {
        let step: (Calendar.Component, Int)? = switch repeats {
        case .never: nil
        case .hourly: (.hour, 1)
        case .daily, .weekdays: (.day, 1)
        case .weekly: (.day, 7)
        }
        guard let step else { return nil }
        var date = next
        var count = 0
        // Counting from the original time keeps "9:00" at 9:00 across clock changes.
        while date <= now || (repeats == .weekdays && calendar.isDateInWeekend(date)) {
            count += 1
            guard let advanced = calendar.date(byAdding: step.0, value: step.1 * count, to: next) else { return nil }
            date = advanced
        }
        return date
    }
}
