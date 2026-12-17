import AppKit
import Carbon

/// Sends key presses. Every event carries our marker, so our own listener ignores it.
enum Typist {
    static let marker: Int64 = 0x524F_5A4B // "ROZK"

    private static let source: CGEventSource? = {
        let s = CGEventSource(stateID: .privateState)
        s?.userData = marker
        return s
    }()

    static func replace(deleting count: Int, with text: String) {
        for _ in 0..<count {
            post(key: 51, down: true)
            post(key: 51, down: false)
        }
        for ch in text {
            let units = Array(String(ch).utf16)
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { continue }
                e.flags = []
                units.withUnsafeBufferPointer { e.keyboardSetUnicodeString(stringLength: units.count, unicodeString: $0.baseAddress) }
                e.setIntegerValueField(.eventSourceUserData, value: marker)
                e.post(tap: .cghidEventTap)
            }
            usleep(1000)
        }
    }

    /// Sends a copy of a real key event (used for Enter after an automatic fix).
    static func repost(_ event: CGEvent) {
        for down in [true, false] {
            guard let e = event.copy() else { continue }
            e.type = down ? .keyDown : .keyUp
            e.setIntegerValueField(.eventSourceUserData, value: marker)
            e.post(tap: .cghidEventTap)
        }
    }

    private static func post(key: CGKeyCode, down: Bool) {
        guard let e = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down) else { return }
        e.flags = []
        e.setIntegerValueField(.eventSourceUserData, value: marker)
        e.post(tap: .cghidEventTap)
        usleep(1000)
    }
}
