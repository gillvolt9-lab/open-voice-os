import Foundation

/// One request to the agent, shown on the Tasks page while it runs and after.
nonisolated struct AgentTask: Codable, Identifiable, Sendable {
    enum Status: String, Codable, Sendable { case running, waiting, done, failed }

    var id = UUID()
    var date = Date()
    var request: String
    var status = Status.running
    var result = ""
}

/// How dictation should read in one particular app.
nonisolated struct WritingStyle: Codable, Equatable, Sendable {
    var app: String
    var instruction: String
}
