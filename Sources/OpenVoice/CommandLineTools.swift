import AppKit
import AVFoundation
import OpenVoiceCore
import SwiftUI

/// Checks that need no microphone or permissions:
///   --transcribe <audio file> [language]  the file path used by Transcribe a file
///   --transcribe-live <audio file> [language]  the path live dictation uses, fed from a file
///   --agent "<request>" [provider]      plans an action and prints it without running it
///   --ask "<question>" [provider]       answers, using only web and weather lookups
///   --snapshot <folder>                 draws the screens to PNG files with sample data
///   --add-mcp <name> <url | command…>   adds an integration to mcp.json
///   --make-icon <folder.iconset>         draws the app icon in every size macOS asks for
enum CommandLineTools {
    static func run(_ arguments: [String]) {
        Task { @MainActor in
            do {
                try await perform(arguments)
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
                exit(1)
            }
        }
        NSApplication.shared.run()
    }

    private static func perform(_ arguments: [String]) async throws {
        guard arguments.count >= 2 || arguments == ["--check-overlay"] else { throw ChatError("Usage: --transcribe|--agent|--snapshot <value>") }
        let value = arguments.count > 1 ? arguments[1] : ""
        switch arguments[0] {
        case "--transcribe":
            let language = arguments.count > 2 ? arguments[2] : "en-US"
            print(try await Transcription.file(URL(fileURLWithPath: value), language: language, words: []))
        case "--transcribe-live":
            print(try await transcribe(value, language: arguments.count > 2 ? arguments[2] : "en-US"))
        case "--agent":
            var preferences = Preferences()
            if arguments.count > 2, let provider = Provider(rawValue: arguments[2]) {
                preferences.provider = provider
            }
            let output = try await LanguageModel.complete(
                instructions: Instructions.agent(now: Date()), prompt: value,
                preferences: preferences)
            let action = AgentAction.parse(output)
            print(action.kind.rawValue, action.args)
        case "--ask":
            var preferences = Preferences()
            if arguments.count > 2, let provider = Provider(rawValue: arguments[2]) {
                preferences.provider = provider
            }
            let settings = preferences
            let actions = Actions(preferences: settings, hub: IntegrationHub(folder: AppModel.defaultFolder))
            let result = try await AgentLoop.run(
                value, context: [],
                model: { prompt, lookedUp in
                    let reply = try await LanguageModel.complete(
                        instructions: lookedUp && !Instructions.asksToAct(value)
                            ? Instructions.answering : Instructions.agent(now: Date()), prompt: prompt,
                        preferences: settings)
                    if ProcessInfo.processInfo.environment["OPENVOICE_DEBUG"] != nil { print("[model] \(reply)") }
                    return reply
                },
                read: { action in
                    // Nothing personal is read from the command line.
                    guard [.weather, .webAnswer].contains(action.kind) else { return "Not available here." }
                    let found = try await actions.run(action)
                    print("[looked up: \(action.kind.rawValue)]\n\(found.prefix(300))\n")
                    return found
                })
            print(result.outcome)
        case "--check-overlay":
            let data = FileManager.default.temporaryDirectory.appendingPathComponent("openvoice-check-\(UUID())")
            defer { try? FileManager.default.removeItem(at: data) }
            let model = AppModel(folder: data)
            let panel = OverlayPanel(model: model)
            panel.alphaValue = 0
            let states: [(String, OverlayState)] = [
                ("listening", .listening(.dictation, handsFree: false)),
                ("message", .message(title: "Answer", body: "Short.")), ("hidden", .hidden),
            ]
            let screens = NSScreen.screens.map { "\(Int($0.frame.width))x\(Int($0.frame.height)) notch=\(Int($0.safeAreaInsets.top))" }
            print("screens: \(screens.joined(separator: ", ")); agent hangs from y=\(Int(Notch.top))")
            for (name, state) in states {
                model.overlay = state
                panel.update(state, floating: false)
                try await Task.sleep(for: .seconds(1))
                print("\(name): visible=\(panel.isVisible) height=\(Int(panel.frame.height)) "
                      + "clickThrough=\(panel.ignoresMouseEvents)")
            }
        case "--make-icon":
            let folder = URL(fileURLWithPath: value)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for points in [16, 32, 128, 256, 512] {
                for scale in [1, 2] {
                    let pixels = CGFloat(points * scale)
                    let renderer = ImageRenderer(content: AppIconArt().frame(width: pixels, height: pixels))
                    renderer.scale = 1
                    guard let image = renderer.cgImage,
                          let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
                    else { throw ChatError("Couldn't draw the \(points)pt icon.") }
                    try png.write(to: folder.appendingPathComponent("icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
                }
            }
            print("Wrote the icon to \(folder.path)")
        case "--add-mcp":
            guard arguments.count > 2 else { throw ChatError("Usage: --add-mcp <name> <url | command…>") }
            let config = arguments[2].hasPrefix("http")
                ? MCPServerConfig(url: arguments[2])
                : MCPServerConfig(command: arguments[2], args: Array(arguments.dropFirst(3)))
            let hub = IntegrationHub(folder: AppModel.defaultFolder)
            try await hub.save(try IntegrationHub.adding(config, named: value, to: hub.configText))
            print("Added \(value).")
        case "--snapshot":
            try await snapshot(into: URL(fileURLWithPath: value))
        default:
            throw ChatError("Unknown option \(arguments[0]).")
        }
    }

    private static func transcribe(_ path: String, language: String) async throws -> String {
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
        let (stream, continuation) = AsyncStream.makeStream(of: AudioChunk.self)
        while file.framePosition < file.length,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096) {
            try file.read(into: buffer)
            continuation.yield(AudioChunk(buffer: buffer))
        }
        continuation.finish()
        return try await Transcription.run(stream, language: language, words: []) { _ in }
    }

    private static func snapshot(into folder: URL) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("openvoice-snapshot-\(UUID())")
        defer { try? FileManager.default.removeItem(at: data) }
        let model = AppModel(folder: data)
        model.preferences.onboarded = true
        model.preferences.provider = .openRouter
        model.history = (0..<12).map(sampleEntry)
        model.words = ["Open Voice OS", "Kubernetes"]
        model.replacements = [Replacement(from: "my email", to: "name@example.com")]
        model.memories = ["My manager is Sam"]
        model.styles = [WritingStyle(app: "Mail", instruction: "Formal, with a greeting.")]
        model.schedules = [ScheduledTask(prompt: "Read my unread mail", next: Date() + 3600, repeats: .weekdays)]
        model.tasks = [
            AgentTask(request: "What's the weather in Toronto", status: .done, result: "-3°C and snow."),
            AgentTask(request: "Text Sam that I'm late", status: .waiting, result: "Waiting for your review."),
        ]

        for page in Page.allCases {
            try await render(PageView(model: model, page: page).tint(.ember), size: NSSize(width: 640, height: 760),
                       to: folder.appendingPathComponent("\(page.rawValue).png"))
        }
        try await render(DashboardView(model: model), size: NSSize(width: 900, height: 620),
                   to: folder.appendingPathComponent("window.png"))
        try await render(OnboardingView(model: model), size: nil, to: folder.appendingPathComponent("onboarding.png"))
        model.partial = "Remind me to send the report tomorrow at five"
        model.levels = (0..<24).map { Float(($0 * 7) % 11) / 11 }
        let states: [(String, OverlayState)] = [
            ("overlay-listening", .listening(.agent, handsFree: false)),
            ("overlay-working", .working("Polishing")),
            ("overlay-typing", .typing),
            ("overlay-switcher", .switcher(0)),
            ("overlay-message", .message(title: "Answer", body: "Paris is the capital of France.")),
            ("overlay-confirm", .confirm(AgentAction(
                kind: .createReminder, args: ["title": "Send the report", "due": "2026-12-15T17:00"]))),
            ("overlay-email", .confirm(AgentAction(kind: .draftEmail, args: [
                "to": "sam@example.com", "subject": "Friday notes", "body": "Hi Sam,\n\nThe draft is ready.",
            ]))),
        ]
        for (name, state) in states {
            model.overlay = state
            try await render(OverlayView(model: model), size: nil, to: folder.appendingPathComponent("\(name).png"))
        }
        print("Wrote screens to \(folder.path)")
    }

    /// Made-up history for the screen drawings. Typed step by step so older compilers keep up.
    private static func sampleEntry(_ index: Int) -> HistoryEntry {
        let age: TimeInterval = Double(index) * 40_000
        let date = Date().addingTimeInterval(-age)
        let mode: VoiceMode = index % 3 == 0 ? .agent : .dictation
        let words: Int = 30 + index * 7
        let seconds: Double = 20 + Double(index)
        let app: String = index % 2 == 0 ? "Notes" : "Mail"
        let number: Int = index + 1
        let text = "Sample sentence number \(number) for the preview."
        return HistoryEntry(date: date, mode: mode, words: words, seconds: seconds, app: app, text: text)
    }

    private static func render(_ view: some View, size: NSSize?, to url: URL) async throws {
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size ?? host.fittingSize), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.contentView = host
        // Views only start their appearance tasks in an ordered window, so keep one far off screen.
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        if size == nil { window.setContentSize(host.fittingSize) }
        host.layoutSubtreeIfNeeded()
        // Sleeping, not spinning the run loop, lets views' own main-actor tasks run.
        try await Task.sleep(for: .seconds(1.5))
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])?.write(to: url)
    }
}

/// The app icon: the logo on a soft dark tile, with room around it the way macOS icons have.
private struct AppIconArt: View {
    var body: some View {
        GeometryReader { geometry in
            let side = geometry.size.width
            ZStack {
                RoundedRectangle(cornerRadius: side * 0.225)
                    .fill(Color.panel)
                    .frame(width: side * 0.8, height: side * 0.8)
                    .shadow(color: .black.opacity(0.35), radius: side * 0.02, y: side * 0.01)
                LogoMark(size: side * 0.5)
            }
            .frame(width: side, height: side)
        }
    }
}
