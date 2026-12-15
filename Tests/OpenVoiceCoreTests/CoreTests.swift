import Foundation
import Testing
@testable import OpenVoiceCore

@Suite struct HotkeyTests {
    @Test func holdAndReleaseFinishes() {
        var m = HotkeyMachine()
        #expect(m.handle(.down(.dictation), at: 0) == .start(.dictation))
        #expect(m.handle(.up(.dictation), at: 2) == .finish(.dictation))
        #expect(!m.isRecording)
    }

    @Test func singleQuickTapIsDiscarded() {
        var m = HotkeyMachine()
        _ = m.handle(.down(.dictation), at: 0)
        #expect(m.handle(.up(.dictation), at: 0.1) == .none)
        #expect(m.handle(.tick, at: 0.3) == .none)
        #expect(m.handle(.tick, at: 0.6) == .cancel)
        #expect(!m.isRecording)
    }

    @Test func doubleTapGoesHandsFreeAndOneTapEnds() {
        var m = HotkeyMachine()
        _ = m.handle(.down(.agent), at: 0)
        _ = m.handle(.up(.agent), at: 0.1)
        #expect(m.handle(.down(.agent), at: 0.3) == .handsFree(.agent))
        #expect(m.handle(.up(.agent), at: 0.4) == .none)
        #expect(m.handle(.otherKey, at: 1) == .none)
        #expect(m.handle(.down(.agent), at: 5) == .finish(.agent))
        #expect(m.handle(.up(.agent), at: 5.1) == .none)
    }

    @Test func escapeAndModifierUseCancel() {
        var m = HotkeyMachine()
        _ = m.handle(.down(.dictation), at: 0)
        #expect(m.handle(.escape, at: 1) == .cancel)
        _ = m.handle(.down(.dictation), at: 2)
        #expect(m.handle(.otherKey, at: 2.1) == .cancel)
        #expect(m.handle(.up(.dictation), at: 2.2) == .none)
        #expect(m.handle(.escape, at: 3) == .none)
    }

    @Test func shortcutRightAfterATapNeverLocksRecordingOn() {
        var m = HotkeyMachine()
        _ = m.handle(.down(.dictation), at: 0)
        _ = m.handle(.up(.dictation), at: 0.1)
        _ = m.handle(.down(.dictation), at: 0.3)
        #expect(m.handle(.otherKey, at: 0.35) == .cancel)

        _ = m.handle(.down(.dictation), at: 1)
        _ = m.handle(.up(.dictation), at: 1.1)
        #expect(m.handle(.otherKey, at: 1.2) == .cancel)
        #expect(!m.isRecording)
    }

    @Test func aReleasedKeyIsNotHeld() {
        var m = HotkeyMachine()
        _ = m.handle(.down(.dictation), at: 0)
        #expect(m.isHeld)
        _ = m.handle(.up(.dictation), at: 0.1)
        #expect(!m.isHeld)
        #expect(m.isRecording) // still waiting for a possible second tap
    }

    @Test func warnsOneMinuteBeforeTheLimitAndFinishesAtIt() {
        var m = HotkeyMachine(limit: 20 * 60)
        _ = m.handle(.down(.dictation), at: 0)
        #expect(m.handle(.tick, at: 19 * 60) == .warn)
        #expect(m.handle(.tick, at: 19 * 60 + 1) == .none)
        #expect(m.handle(.tick, at: 20 * 60) == .finish(.dictation))
    }

    @Test func recordsForAnHourByDefaultAndTheLimitCanChange() {
        var m = HotkeyMachine()
        _ = m.handle(.down(.dictation), at: 0)
        #expect(m.handle(.tick, at: 30 * 60) == .none)
        m.limit = 45 * 60
        #expect(m.handle(.tick, at: 44 * 60) == .warn)
        #expect(m.handle(.tick, at: 45 * 60) == .finish(.dictation))
    }
}

@Suite struct PolishTests {
    @Test func lightRemovesFillersAndStutters() {
        #expect(TextPolish.light("Um, so the the report is, uh, ready.", language: "en-US")
            == "So the report is, ready.")
    }

    @Test func lightKeepsRealWords() {
        #expect(TextPolish.light("I had had enough of the ER.", language: "en-US") == "I had had enough of the ER.")
        #expect(TextPolish.light("um carro", language: "pt-BR") == "Um carro")
        #expect(TextPolish.light("We launched a new line of shoes.", language: "en-US")
            == "We launched a new line of shoes.")
    }

    @Test func lightHandlesSpokenNewLine() {
        #expect(TextPolish.light("Hi Sam. New line. See you soon.", language: "en-US") == "Hi Sam.\nSee you soon.")
    }

    @Test func replacementsMatchWholeWordsAndTreatTextLiterally() {
        let rules = [Replacement(from: "say bar", to: "Open Voice OS"), Replacement(from: "c", to: "$0\\")]
        #expect(TextPolish.apply(rules, to: "Say Bar is nice, c.") == "Open Voice OS is nice, $0\\.")
        #expect(TextPolish.apply(rules, to: "abc") == "abc")
    }

    @Test func rejectsModelOutputThatIsNotACleanup() {
        #expect(TextPolish.accept("Hello there.", for: "hello there") == "Hello there.")
        #expect(TextPolish.accept("\"Hello there.\"", for: "hello there") == "Hello there.")
        #expect(TextPolish.accept(String(repeating: "Sure! ", count: 40), for: "what is rust") == nil)
        #expect(TextPolish.accept("  ", for: "hello") == nil)
    }
}

@Suite struct AgentTests {
    @Test func parsesJSONWrappedInProse() {
        let action = AgentAction.parse("Sure:\n```json\n{\"action\":\"open_app\",\"args\":{\"name\":\"Notes\"}}\n```")
        #expect(action.kind == .openApp)
        #expect(action.args["name"] == "Notes")
    }

    @Test func plainTextIsAnAnswerAndUnknownActionsNeverRun() {
        #expect(AgentAction.parse("Paris.").kind == .answer)
        #expect(AgentAction.parse("Paris.").args["text"] == "Paris.")
        #expect(AgentAction.parse("{\"action\":\"rm_rf\",\"args\":{}}").kind == .answer)
    }

    @Test func unwrapsAnActionNestedInsideAnAnswer() {
        let output = #"{"action":"answer","args":{"text":"{\"action\":\"open_app\",\"args\":{\"name\":\"Notes\"}}}"}}"#
        let action = AgentAction.parse(output)
        #expect(action.kind == .openApp)
        #expect(action.args["name"] == "Notes")
    }

    @Test func keepsMCPArgumentsAsJSON() {
        let action = AgentAction.parse(
            #"{"action":"mcp","args":{"server":"s","tool":"t","arguments":{"n":2,"ok":true}}}"#)
        #expect(action.kind == .mcp)
        let data = Data((action.args["arguments"] ?? "").utf8)
        let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect(object?["n"] as? Int == 2)
        #expect(object?["ok"] as? Bool == true)
    }

    @Test func reportsWhatTheModelLeftOut() {
        #expect(AgentAction(kind: .openApp, args: [:]).missingField == "name")
        #expect(AgentAction(kind: .createEvent, args: ["title": "x"]).missingField == "start")
        #expect(AgentAction(kind: .createReminder, args: ["title": "x"]).missingField == nil)
    }

    @Test func writingActionsNeedConfirmation() {
        for kind in [AgentAction.Kind.createReminder, .createEvent, .draftEmail, .sendMessage, .mcp] {
            #expect(AgentAction(kind: kind, args: [:]).needsConfirmation(untrustedContext: false))
        }
        #expect(!AgentAction(kind: .openApp, args: [:]).needsConfirmation(untrustedContext: false))
        #expect(!AgentAction(kind: .answer, args: [:]).needsConfirmation(untrustedContext: true))
    }

    @Test func untrustedContextForcesConfirmationOfOutboundActions() {
        for kind in [AgentAction.Kind.openURL, .webSearch, .openApp, .music, .weather, .webAnswer] {
            #expect(AgentAction(kind: kind, args: [:]).needsConfirmation(untrustedContext: true))
        }
    }

    @Test func onlyWebURLsAreOpenable() {
        #expect(AgentAction.webURL("example.com")?.absoluteString == "https://example.com")
        #expect(AgentAction.webURL("http://a.test/x") != nil)
        #expect(AgentAction.webURL("file:///etc/passwd") == nil)
        #expect(AgentAction.webURL("javascript:alert(1)") == nil)
    }

    @Test func parsesModelDates() {
        #expect(AgentAction.date("2026-12-15T17:00") != nil)
        #expect(AgentAction.date("2026-12-15 17:00:00") != nil)
        #expect(AgentAction.date("tomorrow") == nil)
        #expect(AgentAction.date("2026-12-15T17:00").map(AgentAction.string) == "2026-12-15T17:00")
    }
}

@Suite struct InsightsTests {
    @Test func computesTotalsSpeedSavingsAndStreak() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let entries = [
            HistoryEntry(date: now, mode: .dictation, words: 80, seconds: 30, app: "Notes", text: ""),
            HistoryEntry(date: now - 86_400, mode: .agent, words: 40, seconds: 30, app: "Mail", text: ""),
        ]
        let insights = Insights(entries: entries, now: now, calendar: calendar)
        #expect(insights.totalWords == 120)
        #expect(insights.wordsPerMinute == 120)
        #expect(insights.minutesSaved == 2.0) // 120 words at 40 wpm is 3 min, minus 1 min speaking
        #expect(insights.streakDays == 2)
        #expect(insights.daily.count == 7)
        #expect(insights.daily.last?.words == 80)
    }

    @Test func typedRequestsDoNotCountAsSpeech() {
        let entries = [
            HistoryEntry(date: Date(), mode: .dictation, words: 60, seconds: 30, app: "", text: ""),
            HistoryEntry(date: Date(), mode: .agent, words: 500, seconds: 0, app: "", text: ""),
        ]
        let insights = Insights(entries: entries)
        #expect(insights.totalWords == 60)
        #expect(insights.wordsPerMinute == 120)
    }

    @Test func countsWords() {
        #expect(HistoryEntry.wordCount("Hello, world — it's 5 o'clock.") == 5)
        #expect(HistoryEntry.wordCount("") == 0)
    }
}

@Suite struct StoreTests {
    struct Options: Codable, Sendable, Equatable {
        var name = "default"
        var silent = false
    }

    @Test func settingsSavedBeforeANewFieldExistedAreKept() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = JSONStore(url: folder.appendingPathComponent("o.json"), fallback: Options())
        try Data(#"{"name":"mine"}"#.utf8).write(to: store.url)
        #expect(store.load() == Options(name: "mine", silent: false))
    }

    @Test func roundTripsAndPreservesUnreadableFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = JSONStore<[Replacement]>(url: folder.appendingPathComponent("r.json"), fallback: [])
        #expect(store.load() == [])
        try store.save([Replacement(from: "a", to: "b")])
        #expect(store.load() == [Replacement(from: "a", to: "b")])

        try Data("not json".utf8).write(to: store.url)
        #expect(store.load() == [])
        #expect(FileManager.default.fileExists(atPath: store.url.appendingPathExtension("unreadable").path))
    }
}

@Suite struct MCPTests {
    static let server = """
    import sys, json
    for line in sys.stdin:
        m = json.loads(line)
        if "id" not in m: continue
        if m["method"] == "initialize": r = {"protocolVersion": "2025-06-18", "capabilities": {}}
        elif m["method"] == "tools/list":
            r = {"tools": [{"name": "echo", "description": "Echo", "annotations": {"readOnlyHint": True}}]}
        else: r = {"content": [{"type": "text", "text": m["params"]["arguments"]["say"]}]}
        print("log noise", flush=True)
        print(json.dumps({"jsonrpc": "2.0", "id": m["id"], "result": r}), flush=True)
    """

    @Test func listsAndCallsTools() async throws {
        let client = MCPClient(config: MCPServerConfig(command: "python3", args: ["-u", "-c", Self.server]))
        let tools = try await client.tools()
        #expect(tools == [MCPTool(name: "echo", description: "Echo", readOnly: true, inputSchema: "{}")])
        let reply = try await client.call("echo", argumentsJSON: #"{"say":"hi"}"#)
        #expect(reply == "hi")
        await client.stop()
    }

    @Test func deadServerFailsInsteadOfHanging() async {
        let client = MCPClient(config: MCPServerConfig(command: "false", args: []))
        await #expect(throws: (any Error).self) { try await client.tools() }
    }

    @Test func readsStandardConfig() throws {
        let data = Data(#"{"mcpServers":{"x":{"command":"npx","args":["-y","pkg"],"env":{"K":"v"}}}}"#.utf8)
        let config = try MCPServerConfig.parse(data)
        #expect(config["x"]?.args == ["-y", "pkg"])
        #expect(config["x"]?.env?["K"] == "v")
    }
}
