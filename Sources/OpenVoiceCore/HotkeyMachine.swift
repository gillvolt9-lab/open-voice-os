import Foundation

public enum VoiceMode: String, Codable, Sendable {
    case dictation, agent
}

/// Turns key presses into recording commands: hold to talk, double-tap for hands-free.
public struct HotkeyMachine: Sendable {
    public enum Input: Sendable { case down(VoiceMode), up(VoiceMode), escape, otherKey, tick }
    public enum Output: Equatable, Sendable {
        case none, start(VoiceMode), handsFree(VoiceMode), finish(VoiceMode), cancel, warn
    }

    public static let tapThreshold: TimeInterval = 0.25
    public static let doubleTapWindow: TimeInterval = 0.4
    /// The longest a single recording may last; it warns a minute before.
    public var limit: TimeInterval

    private enum State: Sendable {
        case idle
        case held(VoiceMode, since: TimeInterval)
        case tapped(VoiceMode, since: TimeInterval, released: TimeInterval)
        case handsFree(VoiceMode, since: TimeInterval, keyStillDown: Bool)
    }

    private var state = State.idle
    private var warned = false

    public init(limit: TimeInterval = 60 * 60) {
        self.limit = limit
    }

    public var isRecording: Bool {
        if case .idle = state { false } else { true }
    }

    /// The trigger is physically down and this is still a hold, not a finished tap.
    public var isHeld: Bool {
        if case .held = state { true } else { false }
    }

    public mutating func handle(_ input: Input, at time: TimeInterval) -> Output {
        switch (state, input) {
        case (.idle, .down(let mode)):
            return begin(mode, at: time)
        case (.idle, _):
            return .none
        case (_, .escape):
            return end(.cancel)
        case (_, .tick):
            return tick(at: time)
        case (.held(let mode, let since), .up(let released)) where released == mode:
            if time - since < Self.tapThreshold {
                state = .tapped(mode, since: since, released: time)
                return .none
            }
            return end(.finish(mode))
        case (.held, .otherKey), (.tapped, .otherKey), (.handsFree(_, _, keyStillDown: true), .otherKey):
            return end(.cancel)
        case (.tapped(let mode, let since, _), .down(let pressed)):
            guard pressed == mode else { return begin(pressed, at: time) }
            state = .handsFree(mode, since: since, keyStillDown: true)
            return .handsFree(mode)
        case (.handsFree(let mode, let since, true), .up(let released)) where released == mode:
            state = .handsFree(mode, since: since, keyStillDown: false)
            return .none
        case (.handsFree(let mode, _, _), .down(let pressed)) where pressed == mode:
            return end(.finish(mode))
        default:
            return .none
        }
    }

    private mutating func begin(_ mode: VoiceMode, at time: TimeInterval) -> Output {
        state = .held(mode, since: time)
        warned = false
        return .start(mode)
    }

    private mutating func end(_ output: Output) -> Output {
        state = .idle
        return output
    }

    private mutating func tick(at time: TimeInterval) -> Output {
        let mode: VoiceMode
        let since: TimeInterval
        switch state {
        case .idle:
            return .none
        case .tapped(_, _, let released) where time - released >= Self.doubleTapWindow:
            return end(.cancel)
        case .held(let m, let s), .tapped(let m, let s, _), .handsFree(let m, let s, _):
            (mode, since) = (m, s)
        }
        if time - since >= limit { return end(.finish(mode)) }
        if time - since >= limit - 60, !warned {
            warned = true
            return .warn
        }
        return .none
    }
}
