import AppKit
import Carbon

/// One keyboard layout installed on this Mac (ABC, Ukrainian, Russian...).
final class Layout {
    let source: TISInputSource
    let id: String
    let name: String
    /// "en", "uk", "ru" or another language code.
    let lang: String
    private let data: Data?

    init(_ source: TISInputSource) {
        self.source = source
        id = Layout.prop(source, kTISPropertyInputSourceID) as? String ?? "?"
        name = Layout.prop(source, kTISPropertyLocalizedName) as? String ?? id
        let langs = Layout.prop(source, kTISPropertyInputSourceLanguages) as? [String] ?? []
        lang = langs.first ?? "?"
        if let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) {
            data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        } else {
            data = nil
        }
    }

    /// Short mark for the menu bar.
    var mark: String {
        switch lang {
        case "en": return "EN"
        case "uk": return "UA"
        case "ru": return "RU"
        case "he": return "HE"
        case "el": return "EL"
        case "ar": return "AR"
        default: return lang.uppercased()
        }
    }

    /// The character this layout gives for a key with the given modifiers
    /// (Carbon modifier state shifted right by 8: shift 2, caps 4, option 8).
    func string(key: UInt16, mods: UInt32) -> String {
        guard let data else { return "" }
        var dead: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 8)
        var length = 0
        let status = data.withUnsafeBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return OSStatus(paramErr) }
            let layout = base.assumingMemoryBound(to: UCKeyboardLayout.self)
            return UCKeyTranslate(layout, key, UInt16(kUCKeyActionDown), mods,
                                  UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                                  &dead, chars.count, &length, &chars)
        }
        guard status == noErr else { return "" }
        return String(utf16CodeUnits: chars, count: length)
    }

    /// Like string(key:mods:), but a dead key (the Greek accent, for one) waits in `dead`
    /// and joins the next key, as on screen: ";" then "α" gives "ά".
    func translate(key: UInt16, mods: UInt32, dead: inout UInt32) -> String {
        guard let data else { return "" }
        var chars = [UniChar](repeating: 0, count: 8)
        var length = 0
        var state = dead
        let status = data.withUnsafeBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return OSStatus(paramErr) }
            let layout = base.assumingMemoryBound(to: UCKeyboardLayout.self)
            return UCKeyTranslate(layout, key, UInt16(kUCKeyActionDown), mods,
                                  UInt32(LMGetKbdType()), 0, &state, chars.count, &length, &chars)
        }
        dead = state
        guard status == noErr else { return "" }
        return String(utf16CodeUnits: chars, count: length)
    }

    private static func prop(_ s: TISInputSource, _ key: CFString) -> AnyObject? {
        guard let raw = TISGetInputSourceProperty(s, key) else { return nil }
        return Unmanaged<AnyObject>.fromOpaque(raw).takeUnretainedValue()
    }
}

enum Layouts {
    static let languages = ["en", "uk", "ru", "he", "el", "ar"]

    /// Languages written with the same letters: only they can be each other's typo or each other's words.
    static func sameScript(_ word: String) -> [String] {
        for u in word.unicodeScalars {
            switch u.value {
            case 0x400...0x4FF: return ["uk", "ru"]
            case 0x590...0x5FF: return ["he"]
            case 0x370...0x3FF, 0x1F00...0x1FFF: return ["el"]
            case 0x600...0x6FF, 0x750...0x77F, 0xFB50...0xFDFF, 0xFE70...0xFEFF: return ["ar"]
            case 0x41...0x5A, 0x61...0x7A: return ["en"]
            default: continue
            }
        }
        return []
    }

    /// Keyboard layouts the user can switch to, in the order of the input menu.
    static func enabled() -> [Layout] {
        let props: [CFString: Any] = [
            kTISPropertyInputSourceCategory: kTISCategoryKeyboardInputSource as Any,
            kTISPropertyInputSourceIsSelectCapable: true,
        ]
        // the self test may pick installed layouts instead of the enabled ones:
        // ROZKLADKA_LAYOUTS="ABC,Russian,Ukrainian-PC,Hebrew,Greek,Arabic" (com.apple.keylayout.<name>)
        let pick = ProcessInfo.processInfo.environment["ROZKLADKA_LAYOUTS"]?.split(separator: ",").map { "com.apple.keylayout.\($0)" }
        guard let list = TISCreateInputSourceList(props as CFDictionary, pick != nil)?.takeRetainedValue() as? [TISInputSource] else {
            return []
        }
        let all = list.map(Layout.init).filter { $0.string(key: 0, mods: 0) != "" }
        guard let pick else { return all }
        return pick.compactMap { id in all.first { $0.id == id } }
    }

    /// Tests: the layout that counts as switched on (no real switching).
    static var forced: Layout? = nil

    static func current() -> Layout? {
        if let f = forced { return f }
        guard let s = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue() else { return nil }
        return Layout(s)
    }

    static func byID(_ id: String) -> Layout? {
        enabled().first { $0.id == id }
    }

    static func select(_ layout: Layout) {
        if Typist.dry != nil { forced = layout; return }
        TISSelectInputSource(layout.source)
    }
}
