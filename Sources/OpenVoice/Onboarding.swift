import AVFoundation
import SwiftUI

struct OnboardingView: View {
    @Bindable var model: AppModel
    @State private var microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    @State private var accessibility = AXIsProcessTrusted()
    @State private var practice = ""
    @State private var typed = ""
    @State private var typingStarted: Date?
    private let sample = "The quick notes I type today can be spoken tomorrow."

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Set up Open Voice OS").font(.title2.bold())
            step("1. Microphone", "So Open Voice OS can hear you.", done: microphone) {
                Button("Allow") {
                    Task {
                        if await !AVCaptureDevice.requestAccess(for: .audio) {
                            open("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
                        }
                    }
                }
            }
            step("2. Accessibility", "So the shortcut works everywhere and text can be typed for you.",
                 done: accessibility) {
                Button("Allow") {
                    // The literal value of kAXTrustedCheckOptionPrompt.
                    _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
                }
            }
            if model.preferences.dictationKey == .fn {
                step("The 🌐 key", "Set “Press 🌐 key to” to Do Nothing, or fn will also open the emoji picker.",
                     done: false) {
                    Button("Keyboard settings") {
                        open("x-apple.systempreferences:com.apple.Keyboard-Settings.extension")
                    }
                }
            }
            Text("3. Try it: click the box, hold \(model.preferences.dictationKey.title), speak, release.")
                .font(.headline)
            TextEditor(text: $practice)
                .frame(height: 70)
                .border(.quaternary)
                .accessibilityLabel("Practice area")
            Text("4. Optional: type this to measure your speed.").font(.headline)
            Text(sample).foregroundStyle(.secondary)
            TextField("Type the sentence", text: $typed)
                .textFieldStyle(.roundedBorder)
                .onChange(of: typed) {
                    if typingStarted == nil, !typed.isEmpty { typingStarted = Date() }
                    guard let started = typingStarted, typed.count >= sample.count else { return }
                    // Five characters count as one word, the usual typing measure.
                    let minutes = max(Date().timeIntervalSince(started), 1) / 60
                    model.preferences.typingSpeed = min(150, max(10, (Double(sample.count) / 5 / minutes).rounded()))
                }
            Text("Typing speed: \(Int(model.preferences.typingSpeed)) words per minute")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(microphone && accessibility ? "Done" : "Finish later") { model.preferences.onboarded = true }
                    .buttonStyle(.borderedProminent)
                    .tint(.ember)
            }
        }
        .padding(24)
        .frame(width: 520)
        .task {
            // macOS doesn't announce permission changes.
            while !Task.isCancelled {
                microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
                accessibility = AXIsProcessTrusted()
                if accessibility { model.hotkeys.start() }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func step(
        _ title: String, _ detail: String, done: Bool, @ViewBuilder action: () -> some View
    ) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if done {
                Label("Done", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                action()
            }
        }
    }

    private func open(_ address: String) {
        if let url = URL(string: address) { NSWorkspace.shared.open(url) }
    }
}
