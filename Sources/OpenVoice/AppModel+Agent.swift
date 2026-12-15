import AppKit
import AVFoundation
import OpenVoiceCore
import UserNotifications

extension AgentAction {
    /// The same step again, even if the model reworded the details of a tool call.
    func repeats(_ other: AgentAction) -> Bool {
        kind == .mcp
            ? other.kind == .mcp && args["server"] == other.args["server"] && args["tool"] == other.args["tool"]
            : self == other
    }
}

/// Where an agent request came from, kept so it can continue after a review.
struct AgentRun {
    var task: AgentTask.ID
    var request: String
    var context: [AgentContext]
    var target: NSRunningApplication?
    var scheduled = false
    var depth = 0
    /// Steps already carried out, so none is proposed twice.
    var done: [AgentAction] = []
}

extension AppModel {
    private static let followUpWindow: TimeInterval = 5 * 60

    func ask(
        _ heard: String, seconds: Double, target: NSRunningApplication?, selection: String
    ) async {
        _ = LanguageModel.takeNotice()
        record(.agent, text: heard, seconds: seconds, app: target?.localizedName)
        var run = AgentRun(task: startTask(heard), request: heard, context: [], target: target)
        if heard.lowercased().hasPrefix("create prompt") {
            finishTask(run.task, .done, "Opened the drawing screen.")
            overlay = .hidden
            return onCreatePrompt()
        }
        if selection.isEmpty, let quick = FastIntent.match(heard) {
            return await perform(quick, run: run)
        }
        overlay = .working("Thinking")
        do {
            if !selection.isEmpty { run.context.append(AgentContext(name: "selected text", text: selection)) }
            if preferences.readScreen {
                run.context.append(AgentContext(name: "screen", text: try await Screen.text()))
            }
            // A follow-up can lean on the last answer. Outside text stays marked as outside text.
            if let previous = exchange, Date().timeIntervalSince(previous.date) < Self.followUpWindow {
                let text = "They asked: \(previous.request)\nYou answered: \(previous.answer.prefix(600))"
                if previous.untrusted {
                    run.context.append(AgentContext(name: "earlier conversation", text: text))
                } else {
                    run.request = "(Earlier: \(text))\nNew request: \(heard)"
                }
            }
            try await think(run)
        } catch {
            finishTask(run.task, .failed, error.localizedDescription)
            present("That didn't work", error.localizedDescription)
        }
    }

    private func think(_ run: AgentRun) async throws {
        let preferences = preferences
        let heard = run.request
        let compact = preferences.provider == .apple
        let instructions = Instructions.agent(
            now: Date(), tools: await hub.promptLines(compact: compact),
            shortcuts: Array(await Shortcuts.names().prefix(compact ? 10 : 30)),
            memories: memories, codingAgents: preferences.codingAgents)
        let (outcome, untrusted) = try await AgentLoop.run(
            run.request, context: run.context, lookedUp: run.depth > 0,
            model: { prompt, lookedUp in
                try await LanguageModel.complete(
                    instructions: lookedUp && !Instructions.asksToAct(heard) ? Instructions.answering : instructions,
                    prompt: prompt,
                    preferences: preferences)
            },
            read: { [weak self] action in
                guard let self else { return "" }
                return try await self.execute(action)
            })

        // A model sometimes asks for the step it just finished; the result is the answer then.
        if case .confirm(let action) = outcome, run.done.contains(where: { $0.repeats(action) }) {
            let result = run.context.last?.text ?? "Done."
            finishTask(run.task, .done, result)
            return present("Done", result)
        }
        switch outcome {
        case .answer(let text):
            exchange = (Date(), run.request, text, untrusted)
            finishTask(run.task, .done, text)
            present("Answer", text + citations(), speak: text)
        case .edit(let text):
            finishTask(run.task, .done, text)
            if run.scheduled { present("Scheduled result", text) } else { await insert(text, into: run.target) }
        case .act(let action):
            await perform(action, run: run)
        case .confirm(let action):
            let addsOnly = [.createReminder, .createEvent, .createNote].contains(action.kind)
            if addsOnly, preferences.quickAdd, !untrusted, !run.scheduled {
                return await perform(action, run: run)
            }
            pending = run
            updateTask(run.task, .waiting, "Waiting for your review.")
            overlay = .confirm(action)
            if run.scheduled { notify("Open Voice OS needs your OK", run.request) }
        }
    }

    /// The user pressed the button on a review card.
    func confirm(_ action: AgentAction) async {
        let run = pending ?? AgentRun(task: startTask(action.kind.rawValue), request: "", context: [], target: nil)
        pending = nil
        await perform(action, run: run)
    }

    /// Runs one allowed action. A hook can still stop it.
    private func execute(_ action: AgentAction) async throws -> String {
        guard await hooks.allows(action) else { throw ChatError("Your before-action hook blocked this.") }
        let result: String
        switch action.kind {
        case .remember:
            let fact = action.args["fact"] ?? ""
            if !fact.isEmpty, !memories.contains(fact) { memories = memories + [fact] }
            result = "I'll remember that."
        case .schedule:
            result = try addSchedule(action.args)
        case .undo:
            result = try await undoLast()
        default:
            result = try await Actions(preferences: preferences, hub: hub).run(action)
        }
        if action.kind == .webAnswer { sources = result }
        if action.kind == .weather { usedWeather = true }
        await hooks.finished(action, result: result)
        return result
    }

    func perform(_ action: AgentAction, run: AgentRun) async {
        updateTask(run.task, .running, "")
        overlay = .working("Working")
        do {
            let result = try await execute(action)
            // What came back from a lookup or tool goes to the model, so it can answer or take the next step.
            let informs = action.kind.isRead || [.mcp, .runShortcut, .askAgent].contains(action.kind)
            if informs, !run.request.isEmpty, run.depth < 3 {
                var next = run
                next.depth += 1
                next.done.append(action)
                next.context.append(AgentContext(name: "result of \(action.kind.rawValue)", text: result))
                overlay = .working("Thinking")
                do { return try await think(next) } catch {
                    // Without a model the raw result is still worth showing.
                }
            }
            lastText = result
            finishTask(run.task, .done, result)
            present("Done", result)
        } catch {
            finishTask(run.task, .failed, error.localizedDescription)
            present("That didn't work", error.localizedDescription)
        }
    }

    private func citations() -> String {
        let credit = usedWeather ? "\n\n\(Weather.credit)" : ""
        usedWeather = false
        guard !sources.isEmpty else { return credit }
        let lines = sources.components(separatedBy: "\n\n").compactMap { block -> String? in
            let parts = block.components(separatedBy: "\n")
            return parts.count > 1 ? "\(parts[0])\n\(parts[1])" : nil
        }
        sources = ""
        return (lines.isEmpty ? "" : "\n\nSources:\n" + lines.joined(separator: "\n")) + credit
    }

    /// Shows a result without interrupting something the user has since started.
    func present(_ title: String, _ text: String, speak: String = "") {
        let note = LanguageModel.takeNotice()
        let body = note.isEmpty ? text : "\(text)\n\n(\(note))"
        switch overlay {
        case .listening, .typing, .confirm:
            notify(title, body)
        default:
            show(title, body)
            if !speak.isEmpty, preferences.speakAnswers, !preferences.silent { say(speak) }
        }
    }

    func say(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        if !preferences.voice.isEmpty { utterance.voice = AVSpeechSynthesisVoice(identifier: preferences.voice) }
        utterance.rate = Float(preferences.speechRate)
        speaker.speak(utterance)
    }

    func notify(_ title: String, _ body: String) {
        // Notifications need a real app bundle.
        guard preferences.notify, Bundle.main.bundleIdentifier != nil else { return }
        if !preferences.silent { NSSound(named: "Glass")?.play() }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = String(body.prefix(200))
        Task {
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert])) == true else { return }
            try? await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }

    // MARK: Tasks

    private func startTask(_ request: String) -> AgentTask.ID {
        let task = AgentTask(request: request)
        tasks = Array((tasks + [task]).suffix(100))
        return task.id
    }

    private func updateTask(_ id: AgentTask.ID, _ status: AgentTask.Status, _ result: String) {
        tasks = tasks.map { task in
            guard task.id == id else { return task }
            var changed = task
            changed.status = status
            changed.result = result
            return changed
        }
    }

    private func finishTask(_ id: AgentTask.ID, _ status: AgentTask.Status, _ result: String) {
        updateTask(id, status, result)
    }

    // MARK: Schedules

    private func addSchedule(_ args: [String: String]) throws -> String {
        guard let time = AgentAction.date(args["time"] ?? ""), let prompt = args["prompt"], !prompt.isEmpty else {
            throw ChatError("A schedule needs a request and a time.")
        }
        var task = ScheduledTask(
            prompt: prompt, next: time, repeats: .init(rawValue: args["repeat"] ?? "") ?? .never)
        if time <= Date() {
            guard let next = task.following(after: Date()) else { throw ChatError("That time has already passed.") }
            task.next = next
        }
        schedules = schedules + [task]
        return "Scheduled for \(task.next.formatted(date: .abbreviated, time: .shortened)). Open Voice OS must be running."
    }

    /// Checks twice a minute. A schedule can look things up on its own; anything that writes waits for review.
    func startScheduler() {
        Task { [weak self] in
            while !Task.isCancelled {
                await self?.runDueSchedules()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    private func runDueSchedules() async {
        // One at a time, and never over something the user is doing.
        guard !overlay.isBusy,
              let due = schedules.first(where: { $0.next <= Date() }) else { return }
        schedules = schedules.compactMap { task in
            guard task.id == due.id else { return task }
            guard let next = task.following(after: Date()) else { return nil }
            var moved = task
            moved.next = next
            return moved
        }
        let run = AgentRun(task: startTask(due.prompt), request: due.prompt, context: [], target: nil, scheduled: true)
        do {
            try await think(run)
            notify("Scheduled: \(due.prompt)", tasks.last { $0.id == run.task }?.result ?? "")
        } catch {
            finishTask(run.task, .failed, error.localizedDescription)
            notify("A schedule failed", error.localizedDescription)
        }
    }
}
