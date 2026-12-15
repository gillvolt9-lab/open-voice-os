import Foundation

public enum Provider: String, Codable, CaseIterable, Sendable {
    case apple, ollama, openRouter, nvidia, gemini, custom

    public var title: String {
        switch self {
        case .apple: "Apple on-device"
        case .ollama: "Ollama (this Mac)"
        case .openRouter: "OpenRouter"
        case .nvidia: "NVIDIA"
        case .gemini: "Google Gemini"
        case .custom: "Custom (OpenAI-compatible)"
        }
    }

    public var baseURL: String? {
        switch self {
        case .apple, .custom: nil
        case .ollama: "http://localhost:11434/v1"
        case .openRouter: "https://openrouter.ai/api/v1"
        case .nvidia: "https://integrate.api.nvidia.com/v1"
        case .gemini: "https://generativelanguage.googleapis.com/v1beta/openai"
        }
    }

    /// Only a starting point: model names change, so Settings can load the provider's current list.
    public var defaultModel: String {
        switch self {
        case .apple, .custom: ""
        case .ollama: "qwen2.5:3b"
        case .openRouter: "openrouter/auto"
        case .nvidia: "nvidia/nemotron-3.5-lightning-30b-a3b"
        case .gemini: "gemini-3.8-flash"
        }
    }

    public var requiresKey: Bool { [.openRouter, .nvidia, .gemini].contains(self) }
    public var acceptsKey: Bool { requiresKey || self == .custom }

    public var keyPage: URL? {
        switch self {
        case .openRouter: URL(string: "https://openrouter.ai/keys")
        case .nvidia: URL(string: "https://build.nvidia.com/settings/api-keys")
        case .gemini: URL(string: "https://aistudio.google.com/apikey")
        default: nil
        }
    }
}

public struct ChatError: LocalizedError, Sendable {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

/// The OpenAI-compatible chat API that Ollama, OpenRouter, NVIDIA and Gemini all speak.
public struct ChatClient: Sendable {
    private let base: URL
    private let model: String
    private let key: String

    public init(provider: Provider, model: String, key: String, customBase: String = "") throws {
        let address = provider.baseURL ?? customBase
        guard let url = URL(string: address), let host = url.host(), ["http", "https"].contains(url.scheme)
        else { throw ChatError("Enter a valid server address for \(provider.title).") }
        if !key.isEmpty, url.scheme != "https", !HTTP.isLocal(host) {
            throw ChatError("An API key is only sent over HTTPS.")
        }
        if provider.requiresKey, key.isEmpty {
            throw ChatError("Add your \(provider.title) API key in Settings.")
        }
        base = url
        self.model = model.isEmpty ? provider.defaultModel : model
        self.key = key
    }

    public func chatRequest(instructions: String, prompt: String) throws -> URLRequest {
        var request = authorized("chat/completions")
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model,
            "temperature": 0.2,
            "messages": [["role": "system", "content": instructions], ["role": "user", "content": prompt]],
        ])
        return request
    }

    public func complete(instructions: String, prompt: String) async throws -> String {
        let (data, status) = try await send(chatRequest(instructions: instructions, prompt: prompt))
        return try Self.reply(from: data, status: status)
    }

    public func models() async throws -> [String] {
        let (data, status) = try await send(authorized("models"))
        return try Self.models(from: data, status: status)
    }

    static func reply(from data: Data, status: Int) throws -> String {
        let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let choices = object?["choices"] as? [[String: Any]]
        guard status == 200, let content = (choices?.first?["message"] as? [String: Any])?["content"] as? String
        else { throw ChatError(errorMessage(from: data, status: status)) }
        return content
            .replacingOccurrences(of: "(?s)<think>.*?</think>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func errorMessage(from data: Data, status: Int) -> String {
        let json = try? JSONSerialization.jsonObject(with: data)
        let object = json as? [String: Any] ?? (json as? [[String: Any]])?.first
        return (object?["error"] as? [String: Any])?["message"] as? String
            ?? "The provider answered with status \(status)."
    }

    static func models(from data: Data, status: Int) throws -> [String] {
        let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard status == 200, let list = object?["data"] as? [[String: Any]]
        else { throw ChatError(errorMessage(from: data, status: status)) }
        return list.compactMap { $0["id"] as? String }
            .map { $0.hasPrefix("models/") ? String($0.dropFirst(7)) : $0 }
            .sorted()
    }

    private func authorized(_ path: String) -> URLRequest {
        var request = URLRequest(url: base.appending(path: path), timeoutInterval: 60)
        if !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        return request
    }

    private func send(_ request: URLRequest) async throws -> (Data, Int) {
        try await HTTP.send(request)
    }
}

enum HTTP {
    static func send(_ request: URLRequest) async throws -> (Data, Int) {
        let (data, response) = try await URLSession.shared.data(for: request, delegate: NoRedirects())
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    static func isLocal(_ host: String) -> Bool { ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host) }
}

/// A redirect could carry the key to another host.
final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
