import Foundation
import Testing
@testable import OpenVoiceCore

@Suite struct ProviderTests {
    @Test(arguments: [
        (Provider.openRouter, "https://openrouter.ai/api/v1/chat/completions"),
        (Provider.nvidia, "https://integrate.api.nvidia.com/v1/chat/completions"),
        (Provider.gemini, "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions"),
        (Provider.ollama, "http://localhost:11434/v1/chat/completions"),
    ])
    func buildsChatRequests(provider: Provider, url: String) throws {
        let client = try ChatClient(provider: provider, model: "m", key: "k")
        let request = try client.chatRequest(instructions: "be brief", prompt: "hi")
        #expect(request.url?.absoluteString == url)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer k")
        let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
        #expect(body?["model"] as? String == "m")
        #expect((body?["messages"] as? [[String: String]])?.map { $0["role"] } == ["system", "user"])
    }

    @Test func hostedProvidersRequireAKey() {
        for provider in [Provider.openRouter, .nvidia, .gemini] {
            #expect(throws: ChatError.self) { try ChatClient(provider: provider, model: "m", key: "") }
        }
    }

    @Test func customEndpointsNeverSendAKeyInTheClear() {
        #expect(throws: ChatError.self) {
            try ChatClient(provider: .custom, model: "m", key: "k", customBase: "http://example.com/v1")
        }
        #expect(throws: Never.self) {
            try ChatClient(provider: .custom, model: "m", key: "k", customBase: "http://127.0.0.1:8080/v1/")
            try ChatClient(provider: .custom, model: "m", key: "", customBase: "https://example.com/v1")
        }
        #expect(throws: ChatError.self) {
            try ChatClient(provider: .custom, model: "m", key: "", customBase: "file:///tmp")
        }
    }

    @Test func readsRepliesAndStripsReasoning() throws {
        let data = Data(#"{"choices":[{"message":{"content":"<think>hmm</think>\nHello"}}]}"#.utf8)
        #expect(try ChatClient.reply(from: data, status: 200) == "Hello")
    }

    @Test func surfacesProviderErrors() {
        let openAIStyle = Data(#"{"error":{"message":"Invalid key"}}"#.utf8)
        let geminiStyle = Data(#"[{"error":{"message":"API key not valid"}}]"#.utf8)
        #expect(ChatClient.errorMessage(from: openAIStyle, status: 401) == "Invalid key")
        #expect(ChatClient.errorMessage(from: geminiStyle, status: 400) == "API key not valid")
        #expect(ChatClient.errorMessage(from: Data(), status: 429) == "The provider answered with status 429.")
        #expect(throws: ChatError.self) { try ChatClient.reply(from: openAIStyle, status: 401) }
    }

    @Test func listsModelsWithoutTheGeminiPrefix() throws {
        let data = Data(#"{"data":[{"id":"models/b"},{"id":"a"}]}"#.utf8)
        #expect(try ChatClient.models(from: data, status: 200) == ["a", "b"])
    }
}
