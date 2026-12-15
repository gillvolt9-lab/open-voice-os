import Foundation
import FoundationModels
import OpenVoiceCore

enum LanguageModel {
    static func client(_ preferences: Preferences) throws -> ChatClient {
        try ChatClient(
            provider: preferences.provider, model: preferences.model,
            key: preferences.provider.acceptsKey ? KeyStore.read(KeyStore.account(for: preferences)) : "",
            customBase: preferences.customBase)
    }

    /// Set when the on-device model answered because the chosen provider couldn't. Read once, then cleared.
    private(set) static var notice = ""

    static func takeNotice() -> String {
        defer { notice = "" }
        return notice
    }

    static func complete(instructions: String, prompt: String, preferences: Preferences) async throws -> String {
        do {
            return try await ask(instructions: instructions, prompt: prompt, preferences: preferences)
        } catch {
            // A hosted provider being down shouldn't stop dictation. The on-device model keeps the text local.
            guard preferences.fallbackToLocal, !isLocal(preferences),
                  case .available = SystemLanguageModel.default.availability,
                  let reply = try? await onDevice(instructions: instructions, prompt: prompt)
            else { throw error }
            notice = "Used the on-device model because \(preferences.provider.title) did not answer."
            return reply
        }
    }

    private static func ask(instructions: String, prompt: String, preferences: Preferences) async throws -> String {
        if preferences.privateMode, !isLocal(preferences) {
            throw ChatError("Private mode is on. Pick Apple on-device or Ollama in Settings.")
        }
        guard preferences.provider == .apple else {
            return try await client(preferences).complete(instructions: instructions, prompt: prompt)
        }
        return try await onDevice(instructions: instructions, prompt: prompt)
    }

    private static func onDevice(instructions: String, prompt: String) async throws -> String {
        guard case .available = SystemLanguageModel.default.availability else {
            throw ChatError("Turn on Apple Intelligence, or pick another provider in Settings.")
        }
        return try await LanguageModelSession(instructions: instructions)
            .respond(to: prompt, options: GenerationOptions(temperature: 0)).content
    }

    static func isLocal(_ preferences: Preferences) -> Bool {
        switch preferences.provider {
        case .apple, .ollama: true
        case .custom: ["localhost", "127.0.0.1", "::1"].contains(URL(string: preferences.customBase)?.host() ?? "")
        default: false
        }
    }
}
