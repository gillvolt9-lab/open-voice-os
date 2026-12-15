import AVFoundation
import CoreAudio
import OpenVoiceCore
import Speech

/// AVAudioPCMBuffer isn't Sendable; each one is handed over once and never touched again by the producer.
nonisolated struct AudioChunk: @unchecked Sendable {
    let buffer: AVAudioPCMBuffer
}

nonisolated enum Transcription {
    /// The on-device recogniser for a language, and how to read its results.
    private struct Engine {
        let module: any SpeechModule
        let read: @Sendable (@Sendable (String, Bool) async -> Void) async throws -> Void
    }

    private static func engine(for language: String) async throws -> Engine {
        let wanted = Locale(identifier: language)
        if SpeechTranscriber.isAvailable,
           let locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted) {
            let module = SpeechTranscriber(
                locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
            return Engine(module: module) { deliver in
                for try await result in module.results { await deliver(String(result.text.characters), result.isFinal) }
            }
        }
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: wanted) else {
            throw ChatError("macOS can't transcribe \(language) on this Mac.")
        }
        let module = DictationTranscriber(
            locale: locale, contentHints: [], transcriptionOptions: [.punctuation],
            reportingOptions: [.volatileResults], attributeOptions: [])
        return Engine(module: module) { deliver in
            for try await result in module.results { await deliver(String(result.text.characters), result.isFinal) }
        }
    }

    /// Transcribes on the device until the stream ends.
    static func run(
        _ audio: AsyncStream<AudioChunk>, language: String, words: [String],
        onPartial: @escaping @MainActor @Sendable (String) -> Void
    ) async throws -> String {
        let engine = try await engine(for: language)
        return try await analyze(audio, module: engine.module, words: words, read: engine.read, onPartial: onPartial)
    }

    /// Transcribes an audio file of any length on the device. The analyser reads the file itself, a piece at a
    /// time, so a long recording never has to fit in memory.
    static func file(
        _ url: URL, language: String, words: [String],
        onPartial: @escaping @MainActor @Sendable (String) -> Void = { _ in }
    ) async throws -> String {
        let engine = try await engine(for: language)
        let audio: AVAudioFile
        do { audio = try AVAudioFile(forReading: url) } catch {
            throw ChatError("That file isn't audio macOS can read (try wav, mp3, m4a, aiff or caf).")
        }
        if let install = try await AssetInventory.assetInstallationRequest(supporting: [engine.module]) {
            try await install.downloadAndInstall()
        }
        let analyzer = SpeechAnalyzer(modules: [engine.module])
        if !words.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = words
            try await analyzer.setContext(context)
        }
        let transcript = Transcript(onPartial: onPartial)
        let reader = Task { try await engine.read { text, isFinal in await transcript.add(text, isFinal: isFinal) } }
        do {
            try await analyzer.start(inputAudioFile: audio, finishAfterFile: true)
            try await reader.value
        } catch {
            reader.cancel()
            await analyzer.cancelAndFinishNow()
            throw error
        }
        return await transcript.text
    }

    private actor Transcript {
        private var final = ""
        private var volatile = ""
        private let onPartial: @MainActor @Sendable (String) -> Void

        init(onPartial: @escaping @MainActor @Sendable (String) -> Void) {
            self.onPartial = onPartial
        }

        func add(_ text: String, isFinal: Bool) async {
            if isFinal {
                final += text
                volatile = ""
            } else {
                volatile = text
            }
            await onPartial(final + volatile)
        }

        var text: String { (final + volatile).trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    private static func analyze(
        _ audio: AsyncStream<AudioChunk>, module: any SpeechModule, words: [String],
        read: @escaping @Sendable (@Sendable (String, Bool) async -> Void) async throws -> Void,
        onPartial: @escaping @MainActor @Sendable (String) -> Void
    ) async throws -> String {
        if let install = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            try await install.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else {
            throw ChatError("The speech model for this language isn't ready.")
        }
        let analyzer = SpeechAnalyzer(modules: [module])
        if !words.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = words
            try await analyzer.setContext(context)
        }
        let transcript = Transcript(onPartial: onPartial)
        let reader = Task {
            try await read { text, isFinal in await transcript.add(text, isFinal: isFinal) }
        }
        let (inputs, feed) = AsyncStream.makeStream(of: AnalyzerInput.self)
        try await analyzer.start(inputSequence: inputs)
        var converter: AVAudioConverter?
        for await chunk in audio {
            if converter?.inputFormat != chunk.buffer.format {
                converter = AVAudioConverter(from: chunk.buffer.format, to: format)
                converter?.primeMethod = .none
            }
            if let converted = converter.flatMap({ convert(chunk.buffer, with: $0) }) {
                feed.yield(AnalyzerInput(buffer: converted))
            }
        }
        feed.finish()
        do {
            try Task.checkCancellation()
            try await analyzer.finalizeAndFinishThroughEndOfInput()
            try await reader.value
        } catch {
            reader.cancel()
            await analyzer.cancelAndFinishNow()
            throw error
        }
        return await transcript.text
    }

    private static func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter) -> AVAudioPCMBuffer? {
        let ratio = converter.outputFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 16
        guard let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: capacity) else {
            return nil
        }
        nonisolated(unsafe) var pending: AVAudioPCMBuffer? = buffer
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            let next = pending
            pending = nil
            status.pointee = next == nil ? .noDataNow : .haveData
            return next
        }
        return error == nil && output.frameLength > 0 ? output : nil
    }
}

/// Microphone capture for one recording.
final class Recorder {
    private let engine = AVAudioEngine()

    func start(
        deviceID: String, into stream: AsyncStream<AudioChunk>.Continuation,
        level: @escaping @MainActor @Sendable (Float) -> Void
    ) throws {
        let input = engine.inputNode
        if !deviceID.isEmpty { Self.select(deviceID, on: input) }
        guard input.outputFormat(forBus: 0).sampleRate > 0 else { throw ChatError("No microphone was found.") }
        Self.tap(input, into: stream, level: level)
        engine.prepare()
        try engine.start()
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    /// Nonisolated so the tap block isn't tied to the main actor: it runs on the audio thread.
    private nonisolated static func tap(
        _ node: AVAudioInputNode, into stream: AsyncStream<AudioChunk>.Continuation,
        level: @escaping @MainActor @Sendable (Float) -> Void
    ) {
        node.installTap(onBus: 0, bufferSize: 2048, format: nil) { buffer, _ in
            stream.yield(AudioChunk(buffer: buffer))
            guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            var sum: Float = 0
            for index in 0..<Int(buffer.frameLength) { sum += samples[index] * samples[index] }
            let value = min(1, (sum / Float(buffer.frameLength)).squareRoot() * 8)
            Task { @MainActor in level(value) }
        }
    }

    private static func select(_ uid: String, on node: AVAudioInputNode) {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var name = uid as CFString
        let status = withUnsafeMutablePointer(to: &name) {
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject), &address,
                UInt32(MemoryLayout<CFString>.size), $0, &size, &device)
        }
        // An unplugged choice falls back to the system default microphone.
        guard status == noErr, device != 0, let unit = node.audioUnit else { return }
        AudioUnitSetProperty(
            unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
            &device, UInt32(MemoryLayout<AudioDeviceID>.size))
    }
}
