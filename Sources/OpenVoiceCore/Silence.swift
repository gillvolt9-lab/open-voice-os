import Foundation

/// Tells when someone has finished talking: speech was heard, then it stayed quiet.
public struct SilenceDetector: Sendable {
    /// A level (0 to 1) above this counts as speech. Room noise sits well below it.
    public static let speechLevel: Float = 0.12

    private let quiet: TimeInterval
    private var heardSpeech = false
    private var quietSince: TimeInterval?

    public init(quiet: TimeInterval) {
        self.quiet = quiet
    }

    /// Feed each new level; true means the pause has lasted long enough.
    public mutating func feed(level: Float, at time: TimeInterval) -> Bool {
        if level >= Self.speechLevel {
            heardSpeech = true
            quietSince = nil
            return false
        }
        guard heardSpeech else { return false }
        let since = quietSince ?? time
        quietSince = since
        return time - since >= quiet
    }
}
