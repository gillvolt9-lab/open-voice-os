import AppKit
import OpenVoiceCore
import UniformTypeIdentifiers

extension AppModel {
    /// Pick a recording and get its text. Everything stays on this Mac.
    func chooseFileToTranscribe() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.message = "Choose a recording to transcribe on this Mac"
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await transcribeFile(url) }
    }

    func transcribeFile(_ url: URL) async {
        overlay = .working("Transcribing file")
        do {
            let text = try await Transcription.file(url, language: preferences.language, words: words) { [weak self] in
                self?.partial = $0
            }
            guard !text.isEmpty else { return show("No speech found", url.lastPathComponent) }
            lastText = text
            show("Transcript: \(url.lastPathComponent)", text)
        } catch {
            show("That didn't work", error.localizedDescription)
        }
    }

    /// Writes the history as a file the user picks.
    func exportHistory(markdown: Bool) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "open-voice-os-history." + (markdown ? "md" : "csv")
        panel.allowedContentTypes = [markdown ? (UTType(filenameExtension: "md") ?? .plainText) : .commaSeparatedText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let text = markdown ? HistoryExport.markdown(history) : HistoryExport.csv(history)
        do {
            try Data(text.utf8).write(to: url, options: .atomic)
        } catch {
            storageError = "Couldn't save the file: \(error.localizedDescription)"
        }
    }
}
