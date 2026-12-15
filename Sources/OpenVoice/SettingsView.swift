import AVFoundation
import OpenVoiceCore
import ServiceManagement
import Speech
import SwiftUI

struct SettingsView: View {
    @Bindable var model: AppModel
    @State private var languages: [String] = []
    @State private var microphones: [AVCaptureDevice] = []
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError = ""
    @State private var confirmingDelete = false
    @State private var voices: [AVSpeechSynthesisVoice] = []

    var body: some View {
        Form {
            Section("Mode") {
                Toggle("Silent mode", isOn: $model.preferences.silent)
                Text("The shortcut opens a box to type in. The microphone stays off and replies are text only.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Shortcuts") {
                keyPicker("Dictation key", $model.preferences.dictationKey, other: model.preferences.agentKey)
                keyPicker("Agent key", $model.preferences.agentKey, other: model.preferences.dictationKey)
                Toggle("⌥ Tab switches between recent tasks", isOn: $model.preferences.taskSwitcher)
            }
            Section("Dictation") {
                Picker("Style", selection: $model.preferences.style) {
                    Text("Raw: exactly what was heard").tag(PolishStyle.raw)
                    Text("Light: remove fillers, tidy up").tag(PolishStyle.light)
                    Text("Polished: fix grammar with a language model").tag(PolishStyle.polished)
                }
                Picker("Language", selection: $model.preferences.language) {
                    ForEach(Array(Set(languages + [model.preferences.language])).sorted(), id: \.self) { id in
                        Text(Locale.current.localizedString(forIdentifier: id) ?? id).tag(id)
                    }
                }
                Picker("Microphone", selection: $model.preferences.microphone) {
                    Text("System default").tag("")
                    ForEach(microphones, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) }
                }
                Stepper("Longest recording: \(model.preferences.maxMinutes) minutes",
                        value: $model.preferences.maxMinutes, in: 1...240, step: 5)
                Picker("Finish hands-free after a pause", selection: $model.preferences.autoFinishSeconds) {
                    Text("Never").tag(0)
                    ForEach([2, 3, 5, 8], id: \.self) { Text("\($0) seconds").tag($0) }
                }
            }
            ProviderSection(model: model).id(model.preferences.provider)
            Section("Agent") {
                Toggle("Let the agent read the screen", isOn: $model.preferences.readScreen)
                Text("Screen text is read on this Mac, then sent to your model provider with the request.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Add reminders, events and notes without asking", isOn: $model.preferences.quickAdd)
                Text("Messages, mail, tools and anything based on outside text are always reviewed.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text(model.preferences.codingFolder.isEmpty
                         ? "Folder coding agents may read: none" : model.preferences.codingFolder)
                        .lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Choose…", action: chooseCodingFolder)
                }
                Toggle("Allow asking Claude Code or Codex (read-only)", isOn: $model.preferences.codingAgents)
                    .disabled(model.preferences.codingFolder.isEmpty)
                Toggle("Notify when a background task finishes", isOn: $model.preferences.notify)
            }
            WebSection(model: model).id(model.preferences.searchEngine)
            Section("Voice replies") {
                Toggle("Speak answers aloud", isOn: $model.preferences.speakAnswers)
                Picker("Voice", selection: $model.preferences.voice) {
                    Text("System default").tag("")
                    ForEach(voices, id: \.identifier) { Text("\($0.name) (\($0.language))").tag($0.identifier) }
                }
                HStack {
                    Text("Speed")
                    Slider(value: $model.preferences.speechRate, in: 0.3...0.7)
                        .accessibilityLabel("Speaking speed")
                    Button("Preview") { model.say("This is how answers will sound.") }
                }
            }
            .disabled(model.preferences.silent)
            Section("Privacy") {
                Toggle("Private mode", isOn: $model.preferences.privateMode)
                Text("Blocks hosted language models, web answers and weather. Integrations you added still run.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Save dictated text and tasks", isOn: $model.preferences.saveHistory)
                Text("Audio is never saved. Speech is transcribed on this Mac.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Delete all my data…", role: .destructive) { confirmingDelete = true }
                    .confirmationDialog("Delete history, dictionary, memories, settings, integration settings and API keys?",
                                        isPresented: $confirmingDelete) {
                        Button("Delete", role: .destructive) { model.deleteEverything() }
                    } message: {
                        Text("Your hooks folder and the integration code you added stay where they are.")
                    }
            }
            Section("General") {
                Picker("Appearance", selection: $model.preferences.appearance) {
                    Text("Match system").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
                .onChange(of: model.preferences.appearance) { _, value in AppDelegate.apply(appearance: value) }
                Toggle("Open at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        do {
                            if enabled { try SMAppService.mainApp.register() }
                            else { try SMAppService.mainApp.unregister() }
                            loginError = ""
                        } catch {
                            loginError = error.localizedDescription
                        }
                    }
                if !loginError.isEmpty { Text(loginError).foregroundStyle(.red) }
                Toggle("Start without opening the window", isOn: $model.preferences.startHidden)
                Toggle("Always show the bar", isOn: $model.preferences.floatingBar)
                    .onChange(of: model.preferences.floatingBar) { model.overlay = model.overlay }
                HStack {
                    Text("Your typing speed")
                    Spacer()
                    Stepper("\(Int(model.preferences.typingSpeed)) words per minute",
                            value: $model.preferences.typingSpeed, in: 10...150, step: 5)
                }
                Button("Show setup again") { model.preferences.onboarded = false }
            }
        }
        .formStyle(.grouped)
        .task {
            voices = AVSpeechSynthesisVoice.speechVoices()
                .filter { $0.language.hasPrefix(String(model.preferences.language.prefix(2))) }
            languages = await DictationTranscriber.supportedLocales.map { $0.identifier(.bcp47) }
            microphones = AVCaptureDevice.DiscoverySession(
                deviceTypes: [.microphone], mediaType: .audio, position: .unspecified).devices
        }
    }

    private func chooseCodingFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK, let url = panel.url { model.preferences.codingFolder = url.path }
    }

    private func keyPicker(_ title: String, _ value: Binding<TriggerKey>, other: TriggerKey) -> some View {
        Picker(title, selection: value) {
            ForEach(TriggerKey.allCases.filter { !$0.conflicts(with: other) }, id: \.self) { Text($0.title).tag($0) }
        }
    }
}

private struct WebSection: View {
    @Bindable var model: AppModel
    @State private var key = ""
    @State private var status = ""

    private var engine: WebSearch.Engine { model.preferences.searchEngine }

    var body: some View {
        Section("Web answers") {
            Picker("Search with", selection: $model.preferences.searchEngine) {
                ForEach(WebSearch.Engine.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            if engine == .searxng {
                TextField("Server address", text: $model.preferences.searxngAddress, prompt: Text("https://host"))
            }
            if engine.requiresKey {
                HStack {
                    SecureField("API key", text: $key, prompt: Text("Paste your key"))
                    Button("Save") {
                        do {
                            try KeyStore.save(key, account: "search:\(engine.rawValue)")
                            status = "Key saved."
                            key = ""
                        } catch {
                            status = error.localizedDescription
                        }
                    }
                    .disabled(key.isEmpty)
                }
            }
            if !status.isEmpty { Text(status) }
            Text("Your question is sent to the search service you pick. Weather uses open-meteo.com.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct ProviderSection: View {
    @Bindable var model: AppModel
    @State private var key = ""
    @State private var hasKey = false
    @State private var models: [String] = []
    @State private var status = ""
    @State private var busy = false

    private var provider: Provider { model.preferences.provider }
    private var account: String { KeyStore.account(for: model.preferences) }

    var body: some View {
        Section("Language model (Polished, Edit and Agent)") {
            Picker("Provider", selection: $model.preferences.provider) {
                ForEach(Provider.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            if provider == .custom {
                TextField("Server address", text: $model.preferences.customBase, prompt: Text("https://host/v1"))
            }
            if provider.acceptsKey {
                HStack {
                    SecureField("API key", text: $key, prompt: Text(hasKey ? "Saved in Keychain" : "Paste your key"))
                        .onSubmit(saveKey)
                    Button("Save", action: saveKey).disabled(key.isEmpty)
                    if hasKey {
                        Button("Remove", role: .destructive) {
                            key = ""
                            saveKey()
                        }
                    }
                }
                if let page = provider.keyPage { Link("Get a key from \(provider.title)", destination: page) }
            }
            if !LanguageModel.isLocal(model.preferences) {
                Toggle("If it doesn't answer, use the on-device model", isOn: $model.preferences.fallbackToLocal)
            }
            if provider != .apple {
                TextField("Model", text: $model.preferences.model, prompt: Text("model id"))
                if !models.isEmpty {
                    Picker("Available models", selection: $model.preferences.model) {
                        ForEach(Array(Set(models + [model.preferences.model])).sorted(), id: \.self) {
                            Text($0).tag($0)
                        }
                    }
                }
            }
            HStack {
                if provider != .apple {
                    Button("Load models") {
                        run {
                            models = try await LanguageModel.client(model.preferences).models()
                            return "\(models.count) models found."
                        }
                    }
                }
                Button("Test") {
                    run {
                        let reply = try await LanguageModel.complete(
                            instructions: "Reply with the single word OK.", prompt: "Test",
                            preferences: model.preferences)
                        return "Working. The model replied: \(reply.prefix(60))"
                    }
                }
                if busy { ProgressView().controlSize(.small) }
            }
            .disabled(busy)
            if !status.isEmpty { Text(status).textSelection(.enabled) }
            Text(provider == .apple || provider == .ollama
                 ? "Your text stays on this Mac."
                 : "Your text is sent to \(provider.title) when a model is used.")
                .font(.caption).foregroundStyle(.secondary)
        }
        // A custom server's key belongs to its host, so editing the address changes which key applies.
        .onChange(of: account, initial: true) { hasKey = provider.acceptsKey && !KeyStore.read(account).isEmpty }
    }

    private func saveKey() {
        do {
            try KeyStore.save(key, account: account)
            hasKey = !key.isEmpty
            status = key.isEmpty ? "Key removed." : "Key saved."
            key = ""
        } catch {
            status = error.localizedDescription
        }
    }

    private func run(_ work: @escaping () async throws -> String) {
        busy = true
        status = ""
        Task {
            do { status = try await work() } catch { status = error.localizedDescription }
            busy = false
        }
    }
}
