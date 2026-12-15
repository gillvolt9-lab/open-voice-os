import Charts
import OpenVoiceCore
import SwiftUI

enum Page: String, CaseIterable, Identifiable {
    case home, history, tasks, insights, dictionary, memory, integrations, settings, help

    var id: Self { self }
    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .home: "house"
        case .history: "clock"
        case .tasks: "checklist"
        case .memory: "brain"
        case .help: "questionmark.circle"
        case .insights: "chart.bar"
        case .dictionary: "character.book.closed"
        case .integrations: "puzzlepiece.extension"
        case .settings: "gearshape"
        }
    }
}

struct DashboardView: View {
    @Bindable var model: AppModel
    @State var page: Page? = .home

    var body: some View {
        NavigationSplitView {
            List(Page.allCases, selection: $page) { item in
                Label(item.title, systemImage: item.symbol).tag(item)
            }
            .safeAreaInset(edge: .top) {
                HStack(spacing: 8) {
                    LogoMark()
                    Text("Open Voice OS").font(.headline)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 6)
            }
            .navigationSplitViewColumnWidth(170)
        } detail: {
            PageView(model: model, page: page ?? .home)
                .id(page)
                .transition(.opacity)
                .animation(.easeInOut(duration: 0.2), value: page)
        }
        .tint(.ember)
        .frame(minWidth: 760, minHeight: 520)
        .safeAreaInset(edge: .bottom) {
            if !model.storageError.isEmpty {
                Text(model.storageError).foregroundStyle(.red).padding(6)
            }
        }
        .sheet(isPresented: Binding(get: { !model.preferences.onboarded }, set: { _ in })) {
            OnboardingView(model: model)
        }
    }
}

struct PageView: View {
    @Bindable var model: AppModel
    let page: Page

    var body: some View {
        Group {
            switch page {
            case .home: HomeView(model: model)
            case .history: HistoryView(model: model)
            case .tasks: TasksView(model: model)
            case .memory: MemoryView(model: model)
            case .help: HelpView(model: model)
            case .insights: InsightsView(model: model)
            case .dictionary: DictionaryView(model: model)
            case .integrations: IntegrationsView(model: model)
            case .settings: SettingsView(model: model)
            }
        }
        .navigationTitle(page.title)
    }
}

private struct Tile: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.system(size: 28, weight: .semibold, design: .rounded)).monospacedDigit()
                .contentTransition(.numericText())
                .animation(.smooth, value: value)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: Look.corner))
        .accessibilityElement(children: .combine)
    }
}

private struct StatRow: View {
    let insights: Insights

    var body: some View {
        HStack(spacing: Look.gap) {
            Tile(value: insights.totalWords.formatted(), label: "Words spoken")
            Tile(value: insights.wordsPerMinute.formatted(), label: "Words per minute")
            Tile(value: "\(Int(insights.minutesSaved.rounded())) min", label: "Saved vs typing")
            Tile(value: "\(insights.streakDays)", label: "Day streak")
        }
    }
}

/// Spacing and corners used on every screen, so the window feels like one piece.
private enum Look {
    static let corner: CGFloat = 12
    static let gap: CGFloat = 12
}

private struct HomeView: View {
    let model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: Look.gap) {
                    LogoMark(size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Open Voice OS").font(.title2.bold())
                        Text("Speak instead of typing").foregroundStyle(.secondary)
                    }
                }
                HStack(alignment: .top, spacing: Look.gap) {
                    ShortcutCard(
                        key: model.preferences.dictationKey, title: "Dictate into any app",
                        detail: "Hold and speak, then release. Double-tap to go hands-free.")
                    ShortcutCard(
                        key: model.preferences.agentKey, title: "Ask, edit or act",
                        detail: "Ask a question, change selected text, or set a reminder.")
                }
                StatRow(insights: Insights(entries: model.history, typingSpeed: model.preferences.typingSpeed))
                if !model.lastText.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Last result").font(.headline)
                        Text(model.lastText)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Look.gap + 2)
                            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: Look.corner))
                    }
                }
            }
            .padding(24)
        }
    }
}

private struct ShortcutCard: View {
    let key: TriggerKey
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(key.title)
                .font(.system(.callout, design: .monospaced).bold())
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color.ember.opacity(0.18), in: RoundedRectangle(cornerRadius: 7))
            Text(title).font(.headline)
            Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 130, alignment: .topLeading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: Look.corner))
        .accessibilityElement(children: .combine)
    }
}

private struct HistoryView: View {
    let model: AppModel
    @State private var query = ""
    @State private var selection = Set<HistoryEntry.ID>()

    private var entries: [HistoryEntry] {
        model.history.reversed().filter { query.isEmpty || $0.text.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        List(entries, selection: $selection) { entry in
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.text.isEmpty ? "Text not saved (\(entry.words) words)" : entry.text)
                    .lineLimit(4)
                Text("\(entry.date.formatted(date: .abbreviated, time: .shortened)) · "
                     + "\(entry.mode == .agent ? "Agent" : "Dictation") · \(entry.app)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .contextMenu {
                Button("Copy") { FocusedApp.copy(entry.text) }
                Button("Delete", role: .destructive) { model.delete([entry.id]) }
            }
        }
        .searchable(text: $query)
        .toolbar {
            Menu("Export", systemImage: "square.and.arrow.up") {
                Button("As Markdown…") { model.exportHistory(markdown: true) }
                Button("As CSV…") { model.exportHistory(markdown: false) }
            }
            .disabled(model.history.isEmpty)
        }
        .onDeleteCommand { model.delete(selection) }
        .overlay {
            if entries.isEmpty {
                ContentUnavailableView("Nothing here yet", systemImage: "waveform",
                                       description: Text("What you dictate shows up here."))
            }
        }
    }
}

private struct InsightsView: View {
    let model: AppModel

    var body: some View {
        let insights = Insights(entries: model.history, typingSpeed: model.preferences.typingSpeed)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                StatRow(insights: insights)
                Text("Words in the last 7 days").font(.headline)
                Chart(insights.daily, id: \.date) { day in
                    BarMark(x: .value("Day", day.date, unit: .day), y: .value("Words", day.words))
                        .foregroundStyle(Color.ember)
                }
                .frame(height: 220)
                Text("Time saved assumes typing at \(Int(model.preferences.typingSpeed)) words per minute. "
                     + "Change it in Settings.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Copy share card") {
                    let renderer = ImageRenderer(content: ShareCard(insights: insights))
                    renderer.scale = 2
                    guard let image = renderer.nsImage else { return }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.writeObjects([image])
                }
            }
            .padding(20)
        }
    }
}

/// A picture of the numbers to paste anywhere. Nothing is uploaded.
private struct ShareCard: View {
    let insights: Insights

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                LogoMark(size: 28)
                Text("My voice, in numbers").font(.title3.bold())
            }
            StatRow(insights: insights)
        }
        .padding(24)
        .frame(width: 640)
        .background(Color.panel)
        .environment(\.colorScheme, .dark)
    }
}

private struct DictionaryView: View {
    @Bindable var model: AppModel
    @State private var word = ""
    @State private var from = ""
    @State private var to = ""
    @State private var pasted = ""

    private var suggestions: [String] {
        Terms.unusual(in: pasted).filter { !model.words.contains($0) }
    }

    var body: some View {
        Form {
            Section("Find names in text") {
                TextEditor(text: $pasted).frame(height: 60).accessibilityLabel("Text to scan for names")
                if !suggestions.isEmpty {
                    Button("Add all \(suggestions.count)") { model.words = model.words + suggestions }
                    ForEach(suggestions.prefix(30), id: \.self) { term in
                        HStack {
                            Text(term)
                            Spacer()
                            Button("Add") { model.words = model.words + [term] }
                        }
                    }
                } else if !pasted.isEmpty {
                    Text("No new names found.").foregroundStyle(.secondary)
                }
            }
            Section("Names and terms to spell correctly") {
                ForEach(model.words, id: \.self) { item in
                    row(item) { model.words = model.words.filter { $0 != item } }
                }
                HStack {
                    TextField("New word", text: $word).onSubmit(addWord)
                    Button("Add", action: addWord).disabled(word.isEmpty)
                }
            }
            Section("Replacements") {
                ForEach(model.replacements, id: \.from) { rule in
                    row("\(rule.from)  →  \(rule.to)") {
                        model.replacements = model.replacements.filter { $0 != rule }
                    }
                }
                HStack {
                    TextField("When I say", text: $from)
                    TextField("Write", text: $to)
                    Button("Add") {
                        model.replacements = model.replacements.filter { $0.from != from }
                            + [Replacement(from: from, to: to)]
                        from = ""
                        to = ""
                    }
                    .disabled(from.isEmpty || to.isEmpty)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func row(_ text: String, remove: @escaping () -> Void) -> some View {
        HStack {
            Text(text)
            Spacer()
            Button("Remove \(text)", systemImage: "minus.circle", action: remove)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
        }
    }

    private func addWord() {
        let value = word.trimmingCharacters(in: .whitespaces)
        if !value.isEmpty, !model.words.contains(value) { model.words = model.words + [value] }
        word = ""
    }
}
