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

    static func complete(instructions: String, prompt: String, preferences: Preferences) async throws -> String {
        if preferences.privateMode, !isLocal(preferences) {
            throw ChatError("Private mode is on. Pick Apple on-device or Ollama in Settings.")
        }
        guard preferences.provider == .apple else {
            return try await client(preferences).complete(instructions: instructions, prompt: prompt)
        }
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
