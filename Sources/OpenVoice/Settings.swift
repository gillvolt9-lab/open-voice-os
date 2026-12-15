import Foundation
import OpenVoiceCore
import Security

nonisolated struct Preferences: Codable, Sendable {
    var dictationKey = TriggerKey.command
    var agentKey = TriggerKey.rightOption
    var style = PolishStyle.light
    var language = Locale.current.identifier(.bcp47)
    var microphone = ""
    var provider = Provider.apple
    var models: [String: String] = [:]
    var customBase = ""
    var saveHistory = true
    var readScreen = false
    var speakAnswers = true
    var silent = false
    var appearance = "system"
    var onboarded = false
    var searchEngine = WebSearch.Engine.wikipedia
    var searxngAddress = ""
    var privateMode = false
    var typingSpeed = 40.0
    var voice = ""
    var speechRate = 0.5
    var floatingBar = false
    var startHidden = false
    var quickAdd = false
    var codingAgents = false
    var codingFolder = ""
    var taskSwitcher = false
    var notify = true
    var maxMinutes = 60
    /// Seconds of quiet that end a hands-free recording; 0 means never.
    var autoFinishSeconds = 0
    var fallbackToLocal = true

    var model: String {
        get { models[provider.rawValue] ?? provider.defaultModel }
        set { models[provider.rawValue] = newValue }
    }
}

/// API keys live in the Keychain, one per provider (and per host for custom endpoints).
nonisolated enum KeyStore {
    private static let service = "io.github.gillvolt9-lab.open-voice-os.apikey"

    static func account(for preferences: Preferences) -> String {
        guard preferences.provider == .custom else { return preferences.provider.rawValue }
        return "custom:\(URL(string: preferences.customBase)?.host() ?? "")"
    }

    static func read(_ account: String) -> String {
        var result: CFTypeRef?
        var query = base(account)
        query[kSecReturnData as String] = true
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data
        else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    /// An empty value removes the key.
    static func save(_ key: String, account: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        SecItemDelete(base(account) as CFDictionary)
        guard !trimmed.isEmpty else { return }
        var item = base(account)
        item[kSecValueData as String] = Data(trimmed.utf8)
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw ChatError("The Keychain refused the key (error \(status)).") }
    }

    static func deleteAll() {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword,
                       kSecAttrService as String: service] as CFDictionary)
    }

    private static func base(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }
}
