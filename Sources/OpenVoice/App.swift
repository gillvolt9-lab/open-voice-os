import AppKit
import SwiftUI

@main
enum Entry {
    static func main() {
        if CommandLine.arguments.dropFirst().first?.hasPrefix("--") == true {
            CommandLineTools.run(Array(CommandLine.arguments.dropFirst()))
        } else {
            OpenVoiceApp.main()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private var panel: OverlayPanel?
    private let annotator = Annotator()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let panel = OverlayPanel(model: model)
        self.panel = panel
        model.onOverlayChange = { [weak self] in
            guard let self else { return }
            panel.update(model.overlay, floating: model.preferences.floatingBar)
        }
        model.onCreatePrompt = { [weak self] in self?.createPrompt() }
        model.onOpenWindow = {
            NSApp.activate()
            NSApp.windows.first { $0.title == "Open Voice OS" }?.makeKeyAndOrderFront(nil)
        }
        model.hotkeys.start()
        model.startScheduler()
        if model.preferences.floatingBar { panel.update(.hidden, floating: true) }
        if model.preferences.startHidden, model.preferences.onboarded {
            DispatchQueue.main.async { NSApp.windows.filter { $0.title == "Open Voice OS" }.forEach { $0.close() } }
        }
        Self.apply(appearance: model.preferences.appearance)
    }

    func createPrompt() {
        annotator.open { [weak self] message in self?.model.show("Prompt ready", message) }
    }

    // Permission may have been granted while we were in the background.
    func applicationDidBecomeActive(_ notification: Notification) {
        model.hotkeys.start()
    }

    // The app keeps listening from the menu bar after its window closes.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    static func apply(appearance: String) {
        NSApp.appearance = switch appearance {
        case "light": NSAppearance(named: .aqua)
        case "dark": NSAppearance(named: .darkAqua)
        default: nil
        }
    }
}

struct OpenVoiceApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Open Voice OS", id: "main") {
            DashboardView(model: delegate.model)
        }
        MenuBarExtra("Open Voice OS", systemImage: "waveform") {
            MenuContent(model: delegate.model, createPrompt: delegate.createPrompt)
        }
    }
}

private struct MenuContent: View {
    @Bindable var model: AppModel
    let createPrompt: () -> Void
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(model.hotkeys.isRunning
             ? "Hold \(model.preferences.dictationKey.title) to \(model.preferences.silent ? "type" : "dictate")"
             : "Needs Accessibility access")
        Toggle("Silent mode", isOn: $model.preferences.silent)
        Button("Open Open Voice OS") {
            openWindow(id: "main")
            NSApp.activate()
        }
        Button("Copy last result") { FocusedApp.copy(model.lastText) }
            .disabled(model.lastText.isEmpty)
        Button("Point and prompt…", action: createPrompt)
        Button("Transcribe a file…") { model.chooseFileToTranscribe() }
        Button("Undo last dictation") { model.undoFromMenu() }
        if !model.tasks.isEmpty {
            Menu("Recent tasks") {
                ForEach(model.tasks.reversed().prefix(5)) { task in
                    Button(String(task.request.prefix(50))) { model.show(task.request, task.result) }
                }
            }
        }
        Divider()
        Button("Quit Open Voice OS") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
