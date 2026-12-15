import AppKit
import OpenVoiceCore

nonisolated enum TriggerKey: String, Codable, CaseIterable {
    case command, fn, rightCommand, rightOption, rightControl, middleMouse, mouse4, mouse5

    var title: String {
        switch self {
        case .command: "⌘ Command"
        case .fn: "fn / 🌐"
        case .rightCommand: "Right ⌘"
        case .rightOption: "Right ⌥"
        case .rightControl: "Right ⌃"
        case .middleMouse: "Middle click"
        case .mouse4: "Mouse button 4"
        case .mouse5: "Mouse button 5"
        }
    }

    var keyCodes: [Int64] {
        switch self {
        case .command: [55, 54]
        case .fn: [63]
        case .rightCommand: [54]
        case .rightOption: [61]
        case .rightControl: [62]
        case .middleMouse, .mouse4, .mouse5: []
        }
    }

    /// Modifiers people also use in shortcuts: the panel waits a moment before showing.
    var isShortcutModifier: Bool { mouseButton == nil && self != .fn }

    var mouseButton: Int64? {
        switch self {
        case .middleMouse: 2
        case .mouse4: 3
        case .mouse5: 4
        default: nil
        }
    }

    func conflicts(with other: TriggerKey) -> Bool {
        self == other || !Set(keyCodes).isDisjoint(with: other.keyCodes)
    }

    var flag: CGEventFlags {
        switch self {
        case .fn: .maskSecondaryFn
        case .command, .rightCommand: .maskCommand
        case .rightOption: .maskAlternate
        case .rightControl: .maskControl
        case .middleMouse, .mouse4, .mouse5: []
        }
    }
}

/// A global keyboard tap. It only swallows Escape while recording; every other key passes through.
final class Hotkeys {
    var keys: () -> (dictation: TriggerKey, agent: TriggerKey) = { (.fn, .rightOption) }
    var isRecording: () -> Bool = { false }
    var onInput: (HotkeyMachine.Input) -> Void = { _ in }
    /// Option-Tab was pressed; return true to take the key.
    var onSwitch: () -> Bool = { false }
    var onSwitchEnd: () -> Void = {}
    private var tap: CFMachPort?

    var isRunning: Bool { tap != nil }

    /// Fails (returns false) until the user grants Accessibility access.
    @discardableResult
    func start() -> Bool {
        if tap != nil { return true }
        guard AXIsProcessTrusted() else { return false }
        let types: [CGEventType] = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .otherMouseUp]
        let mask = types.reduce(0) { $0 | (1 << $1.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let hotkeys = Unmanaged<Hotkeys>.fromOpaque(context).takeUnretainedValue()
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            let flags = event.flags
            let button = event.getIntegerValueField(.mouseEventButtonNumber)
            // The tap's run loop source is on the main run loop.
            let swallow = MainActor.assumeIsolated { hotkeys.handle(type, keyCode: keyCode, flags: flags, button: button) }
            return swallow ? nil : Unmanaged.passUnretained(event)
        }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: CGEventMask(mask), callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return false }
        tap = port
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        return true
    }

    private func handle(_ type: CGEventType, keyCode: Int64, flags: CGEventFlags, button: Int64) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .otherMouseDown, .otherMouseUp:
            let keys = keys()
            for (key, mode) in [(keys.dictation, VoiceMode.dictation), (keys.agent, .agent)]
            where key.mouseButton == button {
                onInput(type == .otherMouseDown ? .down(mode) : .up(mode))
                return true
            }
        case .flagsChanged:
            if !flags.contains(.maskAlternate) { onSwitchEnd() }
            let keys = keys()
            for (key, mode) in [(keys.dictation, VoiceMode.dictation), (keys.agent, .agent)]
            where key.keyCodes.contains(keyCode) {
                onInput(flags.contains(key.flag) ? .down(mode) : .up(mode))
            }
        case .keyDown:
            if keyCode == 48, flags.contains(.maskAlternate), onSwitch() { return true }
            if keyCode == 53, isRecording() {
                onInput(.escape)
                return true
            }
            if isRecording() { onInput(.otherKey) }
        case .leftMouseDown, .rightMouseDown:
            // ⌘-click is a shortcut, not the start of a request.
            if isRecording(), flags.contains(.maskCommand) { onInput(.otherKey) }
        default:
            break
        }
        return false
    }
}
