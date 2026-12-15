import OpenVoiceCore
import SwiftUI

/// The review step: every value can be edited before anything happens.
struct ActionCard: View {
    let model: AppModel
    let action: AgentAction
    @State private var args: [String: String]
    @State private var revealed = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: AppModel, action: AgentAction) {
        self.model = model
        self.action = action
        _args = State(initialValue: action.args)
    }

    private var style: (symbol: String, title: String, button: String) {
        switch action.kind {
        case .createReminder: ("bell.fill", "New reminder", "Add reminder")
        case .createEvent: ("calendar", "New event", "Add event")
        case .createNote: ("note.text", "New note", "Save note")
        case .draftEmail: ("envelope.fill", "New email", "Open draft")
        case .sendMessage: ("message.fill", "New message", "Send")
        case .mcp: ("puzzlepiece.extension.fill", "Integration tool", "Run")
        case .runShortcut: ("square.stack.3d.up.fill", "Run a Shortcut", "Run")
        case .askAgent: ("terminal.fill", "Ask a coding agent", "Run")
        case .remember: ("brain", "Remember this", "Remember")
        case .schedule: ("clock.arrow.circlepath", "New schedule", "Schedule")
        case .openURL: ("safari.fill", "Open page", "Open")
        case .webSearch, .webAnswer: ("magnifyingglass", "Web search", "Search")
        case .weather: ("cloud.sun.fill", "Weather", "Look up")
        case .showMap: ("map.fill", "Maps", "Open")
        case .openApp: ("app.fill", "Open app", "Open")
        case .music: ("music.note", "Music", "Do it")
        case .findFiles, .readCalendar, .readReminders, .readMail: ("doc.text.magnifyingglass", "Look up", "Allow")
        case .undo: ("arrow.uturn.backward", "Undo", "Undo")
        case .answer, .edit: ("sparkle", "Continue?", "Continue")
        }
    }

    /// Reading order for the fields of each kind; anything the model added comes after, so nothing is hidden.
    private var keys: [String] {
        let order = ["to", "subject", "title", "start", "end", "due", "time", "repeat", "body", "prompt", "server",
                     "tool", "arguments", "name", "input", "agent", "task", "fact"]
        let known = order.filter { args[$0] != nil }
        return known + args.keys.filter { !order.contains($0) }.sorted()
    }

    var body: some View {
        Card(symbol: style.symbol, title: style.title) {
            ForEach(keys, id: \.self) { key in
                Group {
                    field(key)
                    if key != keys.last { Divider() }
                }
                .opacity(isShown(key) ? 1 : 0)
                .offset(y: isShown(key) || reduceMotion ? 0 : 6)
            }
            HStack {
                Spacer()
                Button("Cancel") {
                    model.pending = nil
                    model.overlay = .hidden
                }.keyboardShortcut(.cancelAction)
                Button(style.button) {
                    let reviewed = AgentAction(kind: action.kind, args: args)
                    Task { await model.confirm(reviewed) }
                }
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.borderedProminent)
                // Nothing can be approved before every field is on screen.
                .disabled(revealed < keys.count)
            }
        }
        .task {
            for count in 1...max(1, keys.count) {
                withAnimation(.smooth(duration: 0.25)) { revealed = count }
                try? await Task.sleep(for: .milliseconds(90))
            }
        }
    }

    private func isShown(_ key: String) -> Bool {
        (keys.firstIndex(of: key) ?? 0) < revealed
    }

    @ViewBuilder private func field(_ key: String) -> some View {
        let value = Binding(get: { args[key] ?? "" }, set: { args[key] = $0 })
        if ["start", "end", "due", "time"].contains(key), AgentAction.date(value.wrappedValue) != nil {
            DatePicker(selection: date(value)) {
                Label(key.capitalized, systemImage: "clock").foregroundStyle(.secondary)
            }
        } else if key == "title" {
            VStack(spacing: 4) {
                TextField("Title", text: value).textFieldStyle(.plain).font(.title3.weight(.semibold))
                Rectangle().fill(Color.ember).frame(height: 2)
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if key != "body" {
                    Text(key.capitalized).foregroundStyle(.secondary).frame(width: 74, alignment: .leading)
                }
                TextField(key.capitalized, text: value, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(key == "body" ? 3...8 : 1...4)
                    .padding(.horizontal, key == "to" ? 9 : 0)
                    .padding(.vertical, key == "to" ? 3 : 0)
                    .background(key == "to" ? Color.ember.opacity(0.18) : .clear, in: Capsule())
                    .accessibilityLabel(key.capitalized)
            }
        }
    }

    private func date(_ value: Binding<String>) -> Binding<Date> {
        Binding(
            get: { AgentAction.date(value.wrappedValue) ?? Date() },
            set: { value.wrappedValue = AgentAction.string(from: $0) })
    }
}
