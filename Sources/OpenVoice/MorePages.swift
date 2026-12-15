import OpenVoiceCore
import SwiftUI

struct TasksView: View {
    let model: AppModel

    var body: some View {
        List {
            if !model.schedules.isEmpty {
                Section("Scheduled") {
                    ForEach(model.schedules) { task in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(task.prompt)
                                Text("\(task.next.formatted(date: .abbreviated, time: .shortened)) · \(task.repeats.rawValue)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Remove") { model.schedules = model.schedules.filter { $0.id != task.id } }
                        }
                    }
                }
            }
            Section("Recent requests") {
                if model.tasks.isEmpty {
                    Text("Ask the agent for something and it shows up here.").foregroundStyle(.secondary)
                }
                ForEach(model.tasks.reversed()) { task in
                    HStack(alignment: .top) {
                        TaskStatusIcon(status: task.status)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(task.request)
                            if !task.result.isEmpty {
                                Text(task.result).lineLimit(6).textSelection(.enabled).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }
}

struct MemoryView: View {
    @Bindable var model: AppModel
    @State private var fact = ""
    @State private var app = ""
    @State private var instruction = ""

    var body: some View {
        Form {
            Section("Things to remember (sent with agent requests)") {
                ForEach(model.memories, id: \.self) { item in
                    HStack {
                        Text(item)
                        Spacer()
                        Button("Forget") { model.memories = model.memories.filter { $0 != item } }
                    }
                }
                HStack {
                    TextField("For example: my manager is Sam", text: $fact).onSubmit(remember)
                    Button("Add", action: remember).disabled(fact.isEmpty)
                }
            }
            Section("Writing style per app (used by Polished dictation)") {
                ForEach(model.styles, id: \.app) { style in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(style.app)
                            Text(style.instruction).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Remove") { model.styles = model.styles.filter { $0 != style } }
                    }
                }
                TextField("App name", text: $app, prompt: Text("Messages"))
                TextField("How it should read", text: $instruction, prompt: Text("Casual, no greeting"))
                Button("Add style") {
                    model.styles = model.styles.filter { $0.app != app }
                        + [WritingStyle(app: app, instruction: instruction)]
                    app = ""
                    instruction = ""
                }
                .disabled(app.isEmpty || instruction.isEmpty)
            }
        }
        .formStyle(.grouped)
    }

    private func remember() {
        let value = fact.trimmingCharacters(in: .whitespaces)
        if !value.isEmpty, !model.memories.contains(value) { model.memories = model.memories + [value] }
        fact = ""
    }
}

struct HelpView: View {
    let model: AppModel

    private var rows: [(String, String)] {
        let dictate = model.preferences.dictationKey.title
        let agent = model.preferences.agentKey.title
        return [
            ("Hold \(dictate)", "Dictate into the front app"),
            ("Double-tap \(dictate)", "Hands-free; tap once to finish"),
            ("Hold \(agent)", "Ask, edit the selection, or act"),
            ("Esc", "Cancel"),
            ("Hold \(agent), say \"scratch that\"", "Undo the last dictation"),
            ("Menu bar › Transcribe a file…", "Turn a recording into text on this Mac"),
            ("\"Remind me…\", \"Add to my calendar…\"", "Reminders and events, reviewed first"),
            ("\"What's the weather in…\", \"Who is…\"", "Web answers with sources"),
            ("\"What's on my calendar\", \"Any unread mail\"", "Reads Calendar and Mail"),
            ("\"Every weekday at 9, read my mail\"", "Schedules it"),
            ("\"Remember that…\"", "Saves it for later requests"),
            ("\"Create prompt\"", "Draw on the screen and build a prompt"),
        ]
    }

    var body: some View {
        List {
            Section("How to use Open Voice OS") {
                ForEach(rows, id: \.0) { row in
                    LabeledContent(row.0, value: row.1)
                }
            }
            Section("New in 0.3") {
                Text("Longer recordings, hands-free that ends on a pause, transcribing audio files, undo by voice, "
                     + "exporting history, and a fallback when a hosted model is down.")
            }
        }
    }
}
