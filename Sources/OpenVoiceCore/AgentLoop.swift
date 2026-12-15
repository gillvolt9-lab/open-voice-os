import Foundation

/// Text the user didn't speak. The model is told to treat it as data only.
public struct AgentContext: Equatable, Sendable {
    public var name: String
    public var text: String

    public init(name: String, text: String) {
        self.name = name
        self.text = text
    }

    var block: String {
        let safe = text.replacingOccurrences(of: "</context", with: "< /context", options: .caseInsensitive)
        return "\n<context name=\"\(name)\">\n\(safe.prefix(2500))\n</context>"
    }
}

/// Lets the model look things up before answering. It can read on its own; it never writes on its own.
public enum AgentLoop {
    public static let maxSteps = 5

    public enum Outcome: Equatable, Sendable {
        case answer(String)
        /// Text to type or to put in place of the selection.
        case edit(String)
        /// Ready to run without review.
        case act(AgentAction)
        /// Waiting for the user's approval.
        case confirm(AgentAction)
    }

    public static func run(
        _ request: String, context: [AgentContext], lookedUp: Bool = false,
        model: @Sendable (_ prompt: String, _ lookedUp: Bool) async throws -> String,
        read: @Sendable (AgentAction) async throws -> String
    ) async throws -> (outcome: Outcome, untrusted: Bool) {
        var prompt = request + context.map(\.block).joined()
        var untrusted = !context.isEmpty
        var previous: (action: AgentAction, result: String)?
        var answering = lookedUp

        for _ in 0..<maxSteps {
            var action = AgentAction.parse(try await model(prompt, answering))
            let text = action.args["text"] ?? ""
            if action.kind == .answer, text.hasPrefix("{"), text.contains("\"action\"") {
                prompt += "\nThat was not valid JSON. Reply again with exactly one valid JSON object."
                continue
            }
            // Small models sometimes say "answer" and leave it blank: look the question up instead.
            if action.kind == .answer, text.isEmpty {
                if let previous { return (.answer(previous.result), untrusted) }
                action = AgentAction(kind: .webAnswer, args: ["query": request])
            }
            // A message with no recipient still shows the field, so it can be filled in on the card.
            if action.kind == .draftEmail || action.kind == .sendMessage {
                action.args = ["to": "", "body": ""].merging(action.args) { $1 }
            } else if let missing = action.missingField {
                return (.answer("I didn't catch the \(missing). Could you say that again?"), untrusted)
            }
            // A model that asks for the same thing again is stuck: hand over what it already got.
            if let previous, previous.action == action { return (.answer(previous.result), untrusted) }

            if action.needsConfirmation(untrustedContext: untrusted) { return (.confirm(action), untrusted) }
            switch action.kind {
            case .answer: return (.answer(action.args["text"] ?? ""), untrusted)
            case .edit: return (.edit(action.args["text"] ?? ""), untrusted)
            case let kind where kind.isRead:
                let result = try await read(action)
                previous = (action, result)
                untrusted = true
                answering = true
                prompt += AgentContext(name: "result of \(kind.rawValue)", text: result).block
            default:
                return (.act(action), untrusted)
            }
        }
        return (.answer(previous?.result ?? "I couldn't finish that."), untrusted)
    }
}
