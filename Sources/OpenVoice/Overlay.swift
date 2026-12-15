import AppKit
import OpenVoiceCore
import SwiftUI

extension Color {
    /// Open Voice OS's accent.
    static let ember = Color(red: 0.95, green: 0.45, blue: 0.22)
    static let panel = Color(red: 0.07, green: 0.06, blue: 0.06)
    static let card = Color(red: 0.13, green: 0.12, blue: 0.11)
    static let cardHeader = Color(red: 0.18, green: 0.16, blue: 0.15)
}

/// Open Voice OS's mark: three voice bars in an ember tile.
struct LogoMark: View {
    var size: CGFloat = 22

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.3)
            .fill(LinearGradient(colors: [.ember, .pink], startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: size, height: size)
            .overlay {
                HStack(spacing: size * 0.09) {
                    ForEach([0.3, 0.62, 0.44], id: \.self) { height in
                        Capsule().fill(.white).frame(width: size * 0.13, height: size * height)
                    }
                }
            }
            .accessibilityLabel("Open Voice OS")
    }
}

/// Where the agent hangs from. On a Mac with a notch it joins the notch and starts below it; on any other
/// screen it hangs from the bottom of the menu bar.
enum Notch {
    static var screen: NSScreen? { NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main }

    /// Height of the notch, or 0 when there isn't one.
    static var inset: CGFloat { screen?.safeAreaInsets.top ?? 0 }

    static var top: CGFloat {
        guard let screen else { return 0 }
        return inset > 0 ? screen.frame.maxY : screen.visibleFrame.maxY
    }
}

/// A panel that drops from the menu bar. It never takes focus unless there is something to edit.
/// The window is a fixed, clear canvas so SwiftUI can animate the panel freely inside it.
final class OverlayPanel: NSPanel {
    private static let canvas = NSSize(width: 440, height: 640)
    private var takesKeyboard = false
    private var removal: Task<Void, Never>?
    private var shrinking: Task<Void, Never>?
    override var canBecomeKey: Bool { takesKeyboard }

    init(model: AppModel) {
        super.init(
            contentRect: NSRect(origin: .zero, size: Self.canvas), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        let host = NSHostingView(rootView: OverlayView(model: model, onHeight: { [weak self] in self?.fit($0) })
            .frame(width: Self.canvas.width)
            .frame(maxHeight: .infinity, alignment: .top))
        host.sizingOptions = []
        contentView = host
    }

    /// Grows at once and shrinks after the animation, always hanging from the same top edge.
    private func fit(_ height: CGFloat) {
        let wanted = min(Self.canvas.height, max(height, 1) + 24)
        shrinking?.cancel()
        let apply = { [weak self] in
            guard let self else { return }
            setFrame(NSRect(x: frame.minX, y: frame.maxY - wanted, width: frame.width, height: wanted), display: true)
        }
        guard wanted < frame.height else { return apply() }
        shrinking = Task {
            try? await Task.sleep(for: .milliseconds(450))
            if !Task.isCancelled { apply() }
        }
    }

    func update(_ state: OverlayState, floating: Bool) {
        removal?.cancel()
        takesKeyboard = state.takesKeyboard
        // An idle tab can be clicked; while listening or working the mouse goes straight through.
        ignoresMouseEvents = !(state.hasControls || (!state.isVisible && floating))
        // Ordering out is how a panel gives the keyboard back.
        if !takesKeyboard, isKeyWindow { orderOut(nil) }
        if case .hidden = state, !floating {
            // Leave the window up long enough for the panel to slide away.
            removal = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(400))
                if !Task.isCancelled { self?.orderOut(nil) }
            }
            return
        }
        if !isVisible, let screen = Notch.screen {
            setFrameOrigin(NSPoint(
                x: screen.frame.midX - Self.canvas.width / 2,
                y: Notch.top - frame.height))
        }
        if takesKeyboard { makeKeyAndOrderFront(nil) } else { orderFrontRegardless() }
    }
}

struct OverlayView: View {
    let model: AppModel
    var onHeight: (CGFloat) -> Void = { _ in }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(bottomLeadingRadius: 24, bottomTrailingRadius: 24)
    }

    private var motion: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.4, bounce: 0.22)
    }

    var body: some View {
        VStack {
            if model.overlay.isVisible {
                panel.transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            } else if model.preferences.floatingBar {
                LogoMark(size: 18)
                    .padding(.horizontal, 18)
                    .padding(.top, 5 + Notch.inset)
                    .padding(.bottom, 5)
                    .background(Color.panel, in: shape)
                    .contentShape(Rectangle())
                    .onTapGesture { model.onOpenWindow() }
                    .transition(.opacity)
                    .help("Open Voice OS is ready. Click to open the window.")
                    .accessibilityElement()
                    .accessibilityLabel("Open Voice OS")
                    .accessibilityAddTraits(.isButton)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeight($0) }
        .animation(motion, value: model.overlay.key)
        .environment(\.colorScheme, .dark)
        .tint(.ember)
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                LogoMark()
                Text(status)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .contentTransition(.opacity)
                Spacer(minLength: 16)
                if case .listening = model.overlay {
                    LevelMeter(levels: model.levels)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: model.levels)
                }
                if case .working = model.overlay { ProgressView().controlSize(.small) }
            }
            content.transition(.opacity.combined(with: reduceMotion ? .identity : .scale(scale: 0.96, anchor: .top)))
        }
        .padding(EdgeInsets(top: 14 + Notch.inset, leading: 14, bottom: 14, trailing: 14))
        .frame(width: 400, alignment: .leading)
        .background(Color.panel, in: shape)
        .overlay(alignment: .bottom) {
            Capsule()
                .fill(LinearGradient(colors: [.clear, .ember, .clear], startPoint: .leading, endPoint: .trailing))
                .frame(height: 2)
                .padding(.horizontal, 30)
        }
        .clipShape(shape)
        .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
    }

    private var status: String {
        switch model.overlay {
        case .listening(let mode, _): mode == .dictation ? "Dictating" : "Listening"
        case .working(let stage): stage
        case .typing: "Silent mode"
        case .switcher: "Recent tasks"
        case .confirm: "Check before it happens"
        case .message, .hidden: "Open Voice OS"
        }
    }

    @ViewBuilder private var content: some View {
        switch model.overlay {
        case .hidden, .working:
            EmptyView()
        case .typing:
            TypingView(model: model)
        case .switcher(let index):
            SwitcherView(tasks: Array(model.tasks.reversed().prefix(5)), selected: index)
        case .listening(_, let handsFree):
            ListeningView(model: model, handsFree: handsFree)
        case .message(let title, let body):
            MessageView(model: model, title: title, text: body)
        case .confirm(let action):
            ActionCard(model: model, action: action)
                .id(model.overlay.key)
        }
    }
}

private struct LevelMeter: View {
    let levels: [Float]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(levels.indices, id: \.self) { index in
                Capsule().fill(Color.ember).frame(width: 3, height: 3 + CGFloat(levels[index]) * 17)
            }
        }
        .frame(height: 20)
        .accessibilityHidden(true)
    }
}

private struct ListeningView: View {
    let model: AppModel
    let handsFree: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.partial.isEmpty {
                Text(model.partial).lineLimit(3).truncationMode(.head).contentTransition(.interpolate)
            }
            Text(model.warning.isEmpty ? (handsFree ? "Hands-free. Tap the key to finish, Esc to cancel."
                                                    : "Release to finish, Esc to cancel.") : model.warning)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

private struct SwitcherView: View {
    let tasks: [AgentTask]
    let selected: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(tasks.enumerated()), id: \.element.id) { index, task in
                HStack {
                    TaskStatusIcon(status: task.status)
                    Text(task.request).lineLimit(1)
                    Spacer()
                }
                .padding(8)
                .background(index == selected ? Color.ember.opacity(0.22) : .clear,
                            in: RoundedRectangle(cornerRadius: 8))
            }
            Text("Tab for the next one, release ⌥ to open.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct TaskStatusIcon: View {
    let status: AgentTask.Status

    var body: some View {
        switch status {
        case .running: Image(systemName: "circle.dotted").accessibilityLabel("Running")
        case .waiting: Image(systemName: "hand.raised.fill").foregroundStyle(.yellow).accessibilityLabel("Waiting")
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Done")
        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red).accessibilityLabel("Failed")
        }
    }
}

private struct TypingView: View {
    let model: AppModel
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Type a request", text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...6)
                .padding(10)
                .background(Color.card, in: RoundedRectangle(cornerRadius: 10))
                .focused($focused)
                .onSubmit { model.submit(typed: text) }
                .onExitCommand { model.overlay = .hidden }
            Text("Return to send, Esc to close.").font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { focused = true }
    }
}

private struct MessageView: View {
    let model: AppModel
    let title: String
    let text: String

    private var links: [URL] {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let found = detector?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []
        return Array(found.compactMap(\.url).filter { ["http", "https"].contains($0.scheme) }.prefix(4))
    }

    var body: some View {
        Card(symbol: "sparkle", title: title) {
            ScrollView {
                Text(text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: min(220, CGFloat(text.count / 46 + 1 + text.filter(\.isNewline).count) * 18))
            // Addresses are shown by their host so it's clear where each one goes.
            ForEach(links, id: \.self) { url in
                Link(url.host() ?? url.absoluteString, destination: url).font(.caption).help(url.absoluteString)
            }
            HStack {
                Spacer()
                Button("Copy") { FocusedApp.copy(text) }
                Button("Close") { model.overlay = .hidden }
            }
        }
    }
}

/// A titled card: header strip on top, content below.
struct Card<Content: View>: View {
    let symbol: String
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Label {
                Text(title).font(.headline)
            } icon: {
                Image(systemName: symbol).foregroundStyle(Color.ember)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.cardHeader)
            VStack(alignment: .leading, spacing: 9) { content }
                .padding(12)
        }
        .background(Color.card)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
