import AppKit
import OpenVoiceCore
import ScreenCaptureKit
import SwiftUI

/// Point at things on screen: draw around them, say or type what you want, get a prompt with a marked screenshot.
final class Annotator {
    private final class Canvas: NSWindow {
        override var canBecomeKey: Bool { true }
    }

    private var window: NSWindow?

    func open(done: @escaping (String) -> Void) {
        // The first screen is the one captured below.
        guard window == nil, let screen = NSScreen.screens.first else { return }
        let window = Canvas(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.level = .floating
        window.isOpaque = false
        window.backgroundColor = .clear
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: AnnotationView(
            cancel: { [weak self] in self?.close() },
            finish: { [weak self] strokes, note in
                self?.close()
                Task {
                    do {
                        // Let the canvas leave the screen before taking the picture.
                        try await Task.sleep(for: .milliseconds(250))
                        try await Self.copy(strokes: strokes, note: note, size: screen.frame.size)
                        done("A marked screenshot and your text are on the clipboard. Paste them into your assistant.")
                    } catch {
                        done(error.localizedDescription)
                    }
                }
            }))
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        self.window = window
    }

    private func close() {
        window?.orderOut(nil)
        window = nil
    }

    private static func copy(strokes: [[CGPoint]], note: String, size: CGSize) async throws {
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()
            throw ChatError("Allow Screen Recording for Open Voice OS in System Settings, then reopen it.")
        }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) else {
            throw ChatError("No display to capture.")
        }
        let configuration = SCStreamConfiguration()
        configuration.width = display.width * 2
        configuration.height = display.height * 2
        let shot = try await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(display: display, excludingWindows: []), configuration: configuration)

        let image = NSImage(size: size, flipped: true) { bounds in
            NSImage(cgImage: shot, size: bounds.size).draw(
                in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
            for (index, points) in strokes.enumerated() {
                guard let first = points.first else { continue }
                let path = NSBezierPath()
                path.move(to: first)
                points.dropFirst().forEach { path.line(to: $0) }
                path.lineWidth = 4
                NSColor.systemOrange.setStroke()
                path.stroke()
                ("\(index + 1)" as NSString).draw(at: first, withAttributes: [
                    .font: NSFont.boldSystemFont(ofSize: 22), .foregroundColor: NSColor.white,
                    .backgroundColor: NSColor.systemOrange,
                ])
            }
            return true
        }
        let marks = strokes.isEmpty ? "" : "\nThe screenshot has areas numbered 1 to \(strokes.count)."
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image, (note + marks) as NSString])
    }
}

private struct AnnotationView: View {
    let cancel: () -> Void
    let finish: ([[CGPoint]], String) -> Void
    @State private var strokes: [[CGPoint]] = []
    @State private var current: [CGPoint] = []
    @State private var note = ""
    @FocusState private var focused: Bool

    var body: some View {
        ZStack(alignment: .bottom) {
            SwiftUI.Canvas { context, _ in
                for (index, points) in (strokes + [current]).enumerated() where !points.isEmpty {
                    var path = Path()
                    path.addLines(points)
                    context.stroke(path, with: .color(.ember), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    if index < strokes.count {
                        context.draw(Text("\(index + 1)").font(.title2.bold()).foregroundStyle(Color.ember),
                                     at: points[0])
                    }
                }
            }
            .background(Color.black.opacity(0.12))
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { current.append($0.location) }
                .onEnded { _ in
                    strokes.append(current)
                    current = []
                })

            VStack(alignment: .leading, spacing: 8) {
                Text("Draw around what you mean. Type below, or hold your dictation key to speak.")
                    .font(.headline)
                TextField("What should be done with it?", text: $note, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...4)
                    .focused($focused)
                HStack {
                    Button("Undo") { _ = strokes.popLast() }.disabled(strokes.isEmpty)
                    Spacer()
                    Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                    Button("Copy prompt") { finish(strokes, note) }
                        .keyboardShortcut(.return, modifiers: .command)
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding(16)
            .frame(width: 520)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: 14))
            .environment(\.colorScheme, .dark)
            .tint(.ember)
            .padding(.bottom, 80)
        }
        .onAppear { focused = true }
    }
}
