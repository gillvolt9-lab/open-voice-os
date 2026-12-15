import AppKit
import AVFoundation
import Observation
import OpenVoiceCore

/// What the overlay is showing.
enum OverlayState {
    case hidden
    case listening(VoiceMode, handsFree: Bool)
    case typing
    case switcher(Int)
    case working(String)
    case message(title: String, body: String)
    case confirm(AgentAction)

    /// Something is happening that a background job shouldn't talk over. A finished message isn't.
    var isBusy: Bool {
        switch self {
        case .hidden, .message: false
        default: true
        }
    }

    /// Whether there is anything to click; if not, the mouse goes straight through.
    var hasControls: Bool {
        switch self {
        case .confirm, .typing, .message: true
        default: false
        }
    }

    var takesKeyboard: Bool {
        switch self {
        case .confirm, .typing: true
        default: false
        }
    }

    var isVisible: Bool {
        if case .hidden = self { false } else { true }
    }

    /// Changes whenever the panel should animate to something new.
    var key: String {
        switch self {
        case .hidden: "hidden"
        case .listening(_, let handsFree): "listening \(handsFree)"
        case .typing: "typing"
        case .switcher(let index): "switcher \(index)"
        case .working(let stage): "working \(stage)"
        case .message(let title, let body): "message \(title) \(body)"
        case .confirm(let action): "confirm \(action.kind.rawValue) \(action.args.values.sorted())"
        }
    }
}

@Observable
final class AppModel {
    var preferences: Preferences { didSet { persist { try preferencesStore.save(preferences) } } }
    var history: [HistoryEntry]
    var words: [String] { didSet { persist { try wordStore.save(words) } } }
    var replacements: [Replacement] { didSet { persist { try replacementStore.save(replacements) } } }
    var overlay = OverlayState.hidden { didSet { onOverlayChange() } }
    var partial = ""
    var levels = [Float](repeating: 0, count: 24)
    var warning = ""
    var lastText = ""
    var storageError = ""
    var memories: [String] { didSet { persist { try memoryStore.save(memories) } } }
    var styles: [WritingStyle] { didSet { persist { try styleStore.save(styles) } } }
    var schedules: [ScheduledTask] { didSet { persist { try scheduleStore.save(schedules) } } }
    var tasks: [AgentTask] {
        didSet { persist { try taskStore.save(preferences.saveHistory ? tasks : []) } }
    }

    @ObservationIgnored let hub: IntegrationHub
    @ObservationIgnored let hotkeys = Hotkeys()
    @ObservationIgnored let hooks: Hooks
    @ObservationIgnored let folder: URL
    @ObservationIgnored var onCreatePrompt: () -> Void = {}
    @ObservationIgnored var onOpenWindow: () -> Void = {}
    @ObservationIgnored var pending: AgentRun?
    @ObservationIgnored var exchange: (date: Date, request: String, answer: String, untrusted: Bool)?
    @ObservationIgnored var sources = ""
    @ObservationIgnored var usedWeather = false
    @ObservationIgnored private let memoryStore: JSONStore<[String]>
    @ObservationIgnored private let styleStore: JSONStore<[WritingStyle]>
    @ObservationIgnored private let scheduleStore: JSONStore<[ScheduledTask]>
    @ObservationIgnored private let taskStore: JSONStore<[AgentTask]>
    @ObservationIgnored var onOverlayChange: () -> Void = {}
    @ObservationIgnored private let preferencesStore: JSONStore<Preferences>
    @ObservationIgnored private let historyStore: JSONStore<[HistoryEntry]>
    @ObservationIgnored private let wordStore: JSONStore<[String]>
    @ObservationIgnored private let replacementStore: JSONStore<[Replacement]>
    @ObservationIgnored private var machine = HotkeyMachine()
    @ObservationIgnored private var silence: SilenceDetector?
    @ObservationIgnored private var handsFreeMode: VoiceMode?
    /// What was last typed for the user, and where, so "scratch that" can take it back.
    @ObservationIgnored var lastInsertion: (date: Date, pid: pid_t)?
    @ObservationIgnored private var session: Session?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored let speaker = AVSpeechSynthesizer()
    @ObservationIgnored private var dismissal: Task<Void, Never>?
    @ObservationIgnored private var revealing: Task<Void, Never>?
    @ObservationIgnored private var overlayBeforeListening = OverlayState.hidden
    /// The app and selection captured when the typing box opened, before it took the keyboard.
    @ObservationIgnored private var typingContext: (target: NSRunningApplication?, selection: String)?

    private struct Session {
        let mode: VoiceMode
        let recorder: Recorder
        let audio: AsyncStream<AudioChunk>.Continuation
        let transcript: Task<String, any Error>
        let started = Date()
        let target: NSRunningApplication?
    }

    static var defaultFolder: URL {
        URL.applicationSupportDirectory.appendingPathComponent("Open Voice OS", isDirectory: true)
    }

    init(folder: URL = AppModel.defaultFolder) {
        preferencesStore = JSONStore(url: folder.appendingPathComponent("preferences.json"), fallback: Preferences())
        historyStore = JSONStore(url: folder.appendingPathComponent("history.json"), fallback: [])
        wordStore = JSONStore(url: folder.appendingPathComponent("dictionary.json"), fallback: [])
        replacementStore = JSONStore(url: folder.appendingPathComponent("replacements.json"), fallback: [])
        hub = IntegrationHub(folder: folder)
        hooks = Hooks(folder: folder.appendingPathComponent("hooks", isDirectory: true))
        self.folder = folder
        memoryStore = JSONStore(url: folder.appendingPathComponent("memories.json"), fallback: [])
        styleStore = JSONStore(url: folder.appendingPathComponent("styles.json"), fallback: [])
        scheduleStore = JSONStore(url: folder.appendingPathComponent("schedules.json"), fallback: [])
        taskStore = JSONStore(url: folder.appendingPathComponent("tasks.json"), fallback: [])
        memories = memoryStore.load()
        styles = styleStore.load()
        schedules = scheduleStore.load()
        // Anything still marked running was cut off by quitting.
        tasks = taskStore.load().map { task in
            var loaded = task
            if task.status == .running || task.status == .waiting { loaded.status = .failed }
            return loaded
        }
        preferences = preferencesStore.load()
        history = historyStore.load()
        words = wordStore.load()
        replacements = replacementStore.load()
        hotkeys.keys = { [unowned self] in (preferences.dictationKey, preferences.agentKey) }
        hotkeys.isRecording = { [unowned self] in machine.isRecording }
        hotkeys.onInput = { [unowned self] in handle($0) }
        hotkeys.onSwitch = { [unowned self] in
            guard preferences.taskSwitcher, !tasks.isEmpty, !machine.isRecording else { return false }
            switchTask()
            return true
        }
        hotkeys.onSwitchEnd = { [unowned self] in endSwitching() }
        // Switching apps mid-hold means the key was a shortcut, even if its other key never reached the tap.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handle(.otherKey) }
        }
    }

    func handle(_ input: HotkeyMachine.Input) {
        // While a card or box has the keyboard, holding ⌘ belongs to it (⌘↩, ⌘C, ⌘V), not to voice.
        if case .down(let mode) = input, overlay.takesKeyboard, key(for: mode).isShortcutModifier,
           !machine.isRecording { return }
        switch machine.handle(input, at: ProcessInfo.processInfo.systemUptime) {
        case .none: break
        case .start(let mode): begin(mode)
        case .handsFree(let mode):
            if preferences.silent {
                machine = HotkeyMachine()
                ticker?.cancel()
                openTypingBox()
            } else {
                if session == nil { startCapture(mode) }
                if session != nil {
                    handsFreeMode = mode
                    reveal(.listening(mode, handsFree: true))
                }
            }
        case .finish:
            if preferences.silent {
                ticker?.cancel()
                openTypingBox()
            } else {
                finish()
            }
        case .cancel:
            handsFreeMode = nil
            revealing?.cancel()
            discard()
            // A shortcut must not lose the message the user was reading.
            if case .listening = overlay { overlay = overlayBeforeListening }
        case .warn: warning = "1 minute left"
        }
    }

    private func key(for mode: VoiceMode) -> TriggerKey {
        mode == .dictation ? preferences.dictationKey : preferences.agentKey
    }

    private func begin(_ mode: VoiceMode) {
        revealing?.cancel()
        discard()
        machine.limit = Double(max(1, preferences.maxMinutes)) * 60
        partial = ""
        warning = ""
        levels = levels.map { _ in 0 }
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                self?.handle(.tick)
            }
        }
        if preferences.silent { return }
        if key(for: mode).isShortcutModifier {
            // Wait a moment so that ⌘C and friends never open the microphone.
            revealing = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(200))
                if !Task.isCancelled, self?.machine.isHeld == true { self?.startCapture(mode) }
            }
        } else {
            startCapture(mode)
        }
    }

    private func startCapture(_ mode: VoiceMode) {
        let (stream, continuation) = AsyncStream.makeStream(of: AudioChunk.self)
        let recorder = Recorder()
        do {
            try recorder.start(deviceID: preferences.microphone, into: continuation) { [weak self] level in
                guard let self else { return }
                levels = Array(levels.dropFirst()) + [level]
                endOnPause(level)
            }
        } catch {
            machine = HotkeyMachine()
            ticker?.cancel()
            show("Microphone problem", error.localizedDescription)
            return
        }
        silence = preferences.autoFinishSeconds > 0
            ? SilenceDetector(quiet: TimeInterval(preferences.autoFinishSeconds)) : nil
        let language = preferences.language
        let dictionary = words
        let transcript = Task { [weak self] in
            try await Transcription.run(stream, language: language, words: dictionary) { self?.partial = $0 }
        }
        session = Session(
            mode: mode, recorder: recorder, audio: continuation, transcript: transcript,
            target: NSWorkspace.shared.frontmostApplication)
        reveal(.listening(mode, handsFree: false))
    }

    /// In hands-free mode, a long enough pause after speaking is the same as tapping the key to finish.
    private func endOnPause(_ level: Float) {
        guard let mode = handsFreeMode, var detector = silence else { return }
        let paused = detector.feed(level: level, at: ProcessInfo.processInfo.systemUptime)
        silence = detector
        guard paused else { return }
        handsFreeMode = nil
        handle(.down(mode))
        handle(.up(mode))
    }

    private func reveal(_ state: OverlayState) {
        if case .listening = state {
            if case .listening = overlay {} else { overlayBeforeListening = overlay }
        }
        revealing?.cancel()
        dismissal?.cancel()
        speaker.stopSpeaking(at: .immediate)
        overlay = state
    }

    private func openTypingBox() {
        let target = NSWorkspace.shared.frontmostApplication
        Task {
            let selection = await FocusedApp.selectedText()
            typingContext = (target, selection)
            reveal(.typing)
        }
    }

    func submit(typed: String) {
        let request = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty, let context = typingContext else { return }
        typingContext = nil
        overlay = .working("Thinking")
        Task {
            // Give the keyboard back to the app before anything is pasted into it.
            try? await Task.sleep(for: .milliseconds(150))
            await ask(request, seconds: 0, target: context.target, selection: context.selection)
        }
    }

    private func discard() {
        ticker?.cancel()
        handsFreeMode = nil
        silence = nil
        guard let session else { return }
        session.recorder.stop()
        session.transcript.cancel()
        session.audio.finish()
        self.session = nil
    }

    private func finish() {
        ticker?.cancel()
        handsFreeMode = nil
        silence = nil
        guard let session else { return }
        self.session = nil
        session.recorder.stop()
        session.audio.finish()
        let seconds = Date().timeIntervalSince(session.started)
        reveal(.working("Transcribing"))
        Task {
            do {
                var heard = try await session.transcript.value
                if !heard.isEmpty { heard = await hooks.transcript(heard) }
                guard !heard.isEmpty else {
                    // A briefly held shortcut key with nothing said is not worth a message.
                    if seconds < 2 { overlay = .hidden } else { show("Nothing heard", "Check the microphone in Settings.") }
                    return
                }
                switch session.mode {
                case .dictation: await dictate(heard, seconds: seconds, target: session.target)
                case .agent:
                    let selection = await FocusedApp.selectedText()
                    await ask(heard, seconds: seconds, target: session.target, selection: selection)
                }
            } catch {
                show("That didn't work", error.localizedDescription)
            }
        }
    }

    private func dictate(_ heard: String, seconds: Double, target: NSRunningApplication?) async {
        _ = LanguageModel.takeNotice()
        var text = heard
        var problem = ""
        if preferences.style != .raw {
            text = TextPolish.light(heard, language: preferences.language)
        }
        if preferences.style == .polished, !text.isEmpty {
            overlay = .working("Polishing")
            do {
                let output = try await LanguageModel.complete(
                    instructions: polishInstructions(for: target),
                    prompt: text, preferences: preferences)
                if let cleaned = TextPolish.accept(output, for: text) {
                    text = cleaned
                } else {
                    problem = "The model's rewrite didn't match what you said, so light cleanup was used."
                }
            } catch {
                problem = "Inserted without polishing: \(error.localizedDescription)"
            }
        }
        text = TextPolish.apply(replacements, to: text)
        record(.dictation, text: text, seconds: seconds, app: target?.localizedName)
        await insert(text, into: target)
        if !problem.isEmpty { show("Polish skipped", problem) }
    }

    private func polishInstructions(for target: NSRunningApplication?) -> String {
        let app = target?.localizedName ?? ""
        let style = styles.first { !$0.app.isEmpty && app.localizedCaseInsensitiveContains($0.app) }
        return TextPolish.polishInstructions(dictionary: words)
            + (style.map { "\nWriting style for this app: \($0.instruction)" } ?? "")
    }

    /// Never pastes into a different app than the one the user was speaking to.
    func insert(_ text: String, into target: NSRunningApplication?) async {
        lastText = text
        if !AXIsProcessTrusted() || FocusedApp.isSecureInput
            || NSWorkspace.shared.frontmostApplication?.processIdentifier != target?.processIdentifier {
            FocusedApp.copy(text)
            return show("Copied to the clipboard", text)
        }
        overlay = .hidden
        await FocusedApp.paste(text)
        lastInsertion = target.map { (Date(), $0.processIdentifier) }
    }

    /// Short notices close by themselves; anything longer stays until dismissed.
    func show(_ title: String, _ body: String) {
        overlay = .message(title: title, body: body)
        dismissal?.cancel()
        guard body.count < 80 else { return }
        dismissal = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { self?.overlay = .hidden }
        }
    }

    func record(_ mode: VoiceMode, text: String, seconds: Double, app: String?) {
        // With history off, only the counts are kept so Insights still works.
        let entry = HistoryEntry(
            date: Date(), mode: mode, words: HistoryEntry.wordCount(text), seconds: seconds,
            app: app ?? "", text: preferences.saveHistory ? text : "")
        history = Array((history + [entry]).suffix(5000))
        persist { try historyStore.save(history) }
    }

    /// Option-Tab steps back through recent tasks; letting go of Option shows the chosen one.
    func switchTask() {
        if case .switcher(let index) = overlay {
            overlay = .switcher((index + 1) % min(tasks.count, 5))
        } else {
            overlay = .switcher(0)
        }
    }

    func endSwitching() {
        guard case .switcher(let index) = overlay else { return }
        let recent = Array(tasks.reversed())
        guard index < recent.count else { return overlay = .hidden }
        show(recent[index].request, recent[index].result.isEmpty ? "Still working." : recent[index].result)
    }

    func deleteEverything() {
        history = []
        words = []
        replacements = []
        memories = []
        styles = []
        schedules = []
        tasks = []
        lastText = ""
        exchange = nil
        KeyStore.deleteAll()
        // Scripts and code the user wrote are theirs to remove.
        let kept = ["hooks", "integrations"]
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        where !kept.contains(name) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
        preferences = Preferences()
        Task { await hub.reset() }
    }

    /// ⌘Z in the app the last dictation went to. Only works soon after, and only in that app.
    func undoLast() async throws -> String {
        guard let last = lastInsertion, Date().timeIntervalSince(last.date) < 120,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == last.pid, AXIsProcessTrusted()
        else { throw ChatError("There's nothing recent to undo in this app.") }
        lastInsertion = nil
        FocusedApp.undo()
        return "Undone."
    }

    func undoFromMenu() {
        Task {
            // Let the menu close so the keystroke reaches the app underneath.
            try? await Task.sleep(for: .milliseconds(300))
            do { show("Done", try await undoLast()) } catch { show("Nothing to undo", error.localizedDescription) }
        }
    }

    func delete(_ ids: Set<HistoryEntry.ID>) {
        history = history.filter { !ids.contains($0.id) }
        persist { try historyStore.save(history) }
    }

    private func persist(_ write: () throws -> Void) {
        do {
            try write()
            storageError = ""
        } catch {
            storageError = "Couldn't save: \(error.localizedDescription)"
        }
    }
}
