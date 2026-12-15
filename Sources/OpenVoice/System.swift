import AppKit
import Carbon.HIToolbox
import OpenVoiceCore
import ScreenCaptureKit
import Vision

/// Reading and writing text in whichever app has focus.
enum FocusedApp {
    static var isSecureInput: Bool { IsSecureEventInputEnabled() }

    static func selectedText() async -> String {
        guard !isSecureInput else { return "" }
        var focused: CFTypeRef?
        let system = AXUIElementCreateSystemWide()
        if AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
           let focused {
            var value: CFTypeRef?
            // swiftlint:disable:next force_cast
            let element = focused as! AXUIElement
            if AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &value) == .success {
                return value as? String ?? ""
            }
        }
        // Apps without Accessibility text support: copy, read, restore.
        // shortcut: some editors copy the whole line when nothing is selected; revisit per app if it bites.
        let board = NSPasteboard.general
        let saved = snapshot(board)
        let before = board.changeCount
        press(CGKeyCode(kVK_ANSI_C))
        try? await Task.sleep(for: .milliseconds(150))
        guard board.changeCount != before else { return "" }
        let text = board.string(forType: .string) ?? ""
        restore(saved, to: board)
        return text
    }

    /// Pastes, then puts the user's clipboard back.
    static func paste(_ text: String) async {
        let board = NSPasteboard.general
        let saved = snapshot(board)
        board.clearContents()
        board.setString(text, forType: .string)
        // Tells clipboard managers not to keep this entry.
        board.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        let ours = board.changeCount
        press(CGKeyCode(kVK_ANSI_V))
        try? await Task.sleep(for: .milliseconds(500))
        if board.changeCount == ours { restore(saved, to: board) }
    }

    /// ⌘Z in the front app.
    static func undo() { press(CGKeyCode(kVK_ANSI_Z)) }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private static func press(_ key: CGKeyCode) {
        let source = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down)
            event?.flags = .maskCommand
            event?.post(tap: .cgAnnotatedSessionEventTap)
        }
    }

    private static func snapshot(_ board: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]] {
        (board.pasteboardItems ?? []).map { item in
            Dictionary(uniqueKeysWithValues: item.types.compactMap { type in
                item.data(forType: type).map { (type, $0) }
            })
        }
    }

    private static func restore(_ saved: [[NSPasteboard.PasteboardType: Data]], to board: NSPasteboard) {
        board.clearContents()
        board.writeObjects(saved.map { contents in
            let item = NSPasteboardItem()
            for (type, data) in contents { item.setData(data, forType: type) }
            return item
        })
    }
}

enum Screen {
    /// On-device text recognition of the main display, only used when the user turned it on.
    static func text() async throws -> String {
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()
            throw ChatError("Allow Screen Recording for Open Voice OS in System Settings, then reopen it.")
        }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) else { return "" }
        let configuration = SCStreamConfiguration()
        configuration.width = display.width * 2
        configuration.height = display.height * 2
        let image = try await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(display: display, excludingWindows: []), configuration: configuration)
        return try await recognize(image)
    }

    private nonisolated static func recognize(_ image: CGImage) async throws -> String {
        let request = RecognizeTextRequest()
        let lines = try await request.perform(on: image).compactMap { $0.topCandidates(1).first?.string }
        return String(lines.joined(separator: "\n").prefix(4000))
    }
}
