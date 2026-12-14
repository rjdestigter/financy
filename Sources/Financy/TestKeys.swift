import AppKit
import Foundation

/// Keys typed into a test copy by itself, to try the keyboard without anything else driving the Mac:
/// FINANCES_KEYS="down shift+down c type:groc return" with FINANCES_DATA. Each key goes to the main window as if pressed.
@MainActor
enum TestKeys {
    /// How long after the window is up the first key is pressed, and the gap between keys.
    static let startSeconds: TimeInterval = 1.5
    static let gapSeconds: TimeInterval = 0.4

    static var asked: [String] {
        guard Store.testFile != nil, let keys = ProcessInfo.processInfo.environment["FINANCES_KEYS"] else { return [] }
        return keys.split(separator: " ").map(String.init)
    }

    /// How long typing them all takes, so a picture waits for the last one.
    static var seconds: TimeInterval {
        let keys = asked
        return keys.isEmpty ? 0 : startSeconds + gapSeconds * Double(presses(keys).count)
    }

    /// Starts typing once the window is up; does nothing when no keys were asked for.
    static func startIfAsked() {
        let keys = presses(asked)
        guard !keys.isEmpty else { return }
        waitForWindow(keys, waited: 0)
    }

    private static func waitForWindow(_ keys: [String], waited: TimeInterval) {
        if mainWindow != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + startSeconds) { press(keys) }
        } else if waited < Snapshot.giveUpSeconds {
            let poll = Snapshot.pollSeconds
            DispatchQueue.main.asyncAfter(deadline: .now() + poll) { waitForWindow(keys, waited: waited + poll) }
        }
    }

    private static var mainWindow: NSWindow? { NSApp.windows.first { $0.isVisible && $0.contentView != nil && !($0 is NSPanel) } }

    private static func press(_ keys: [String]) {
        guard let key = keys.first else { return }
        if let window = mainWindow { send(key, to: window) }
        DispatchQueue.main.asyncAfter(deadline: .now() + gapSeconds) { press(Array(keys.dropFirst())) }
    }

    /// "type:abc" is three presses.
    private static func presses(_ tokens: [String]) -> [String] {
        tokens.flatMap { t in t.hasPrefix("type:") ? t.dropFirst(5).map { String($0) } : [t] }
    }

    private static let named: [String: (code: UInt16, chars: String, function: Bool)] = [
        "down": (125, "\u{F701}", true), "up": (126, "\u{F700}", true), "return": (36, "\r", false),
        "escape": (53, "\u{1B}", false), "tab": (48, "\t", false), "space": (49, " ", false),
    ]
    private static let letterCodes: [Character: UInt16] = ["a": 0, "c": 8, "r": 15, "z": 6]

    /// The way the window gets a real key: its own shortcuts first, then what has its focus. The menu bar's aren't tried.
    private static func send(_ token: String, to window: NSWindow) {
        // One character is that key, "+" included; otherwise modifiers come before the last "+".
        var parts = token.count == 1 ? [token] : token.split(separator: "+").map(String.init)
        guard let name = parts.popLast(), !name.isEmpty else { return }
        var flags: NSEvent.ModifierFlags = []
        if parts.contains("cmd") { flags.insert(.command) }
        if parts.contains("shift") { flags.insert(.shift) }
        let key = named[name] ?? (letterCodes[name.lowercased().first ?? " "] ?? 0, name, false)
        if key.function { flags.formUnion([.function, .numericPad]) }
        func event(_ type: NSEvent.EventType) -> NSEvent? {
            NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                             windowNumber: window.windowNumber, context: nil, characters: key.chars,
                             charactersIgnoringModifiers: key.chars, isARepeat: false, keyCode: key.code)
        }
        guard let down = event(.keyDown), let up = event(.keyUp) else { return }
        if window.performKeyEquivalent(with: down) { return }
        window.sendEvent(down)
        window.sendEvent(up)
    }
}
