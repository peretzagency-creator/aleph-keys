import AppKit
import Carbon

/// One key the user pressed, remembered with the layout that was on at that moment.
struct Key {
    let code: UInt16
    var mods: UInt32
    var layoutID: String
    /// What we typed in place of this key (a comma or a dash we added): shown as is in every layout.
    var shown: String? = nil
    var isSpace: Bool { code == 49 && shown == nil }
}

/// Keeps the phrase typed since the last Enter, click or app switch,
/// and retypes its wrong-layout tail in another layout.
/// Nothing is stored on disk and nothing leaves the Mac.
final class Engine {
    private(set) var keys: [Key] = []
    private var layouts: [String: Layout] = [:]
    private var cycle: Cycle?
    var lastCyrillic = "uk"
    /// The last finished Cyrillic words, with the language only they belong to ("uk", "ru", "" for both or neither).
    var recent: [(word: String, lang: String, at: Date)] = []

    private struct Cycle {
        let start: Int          // first key of the retyped range
        var order: [String]     // layout ids to go through
        var position: Int
        let at: Date
        var autoWord: String? = nil   // set when the automatic fix made this change
    }

    /// Words the user put back after a fix (double Shift, or deleted and typed again): never fixed again, kept across restarts.
    private(set) var ignored = Set(UserDefaults.standard.stringArray(forKey: "ignored") ?? [])
    /// What each recent fix replaced (lowercased), with the time: the same word typed again soon after means "leave it".
    private var recentFixes: [String: Date] = [:]

    /// Once after 1.1.8: a brand or a term typed on the Cyrillic layout ("дупщ") was put here while the app did not know it.
    func forgetKnownNames() {
        guard !UserDefaults.standard.bool(forKey: "names118"), let en = Layouts.enabled().first(where: { $0.lang == "en" }) else { return }
        let junk = ignored.filter { w in
            guard Engine.cyrillic(w), !["ru", "uk"].contains(where: { Spell.isWord(w, lang: $0) }) else { return false }
            return Layouts.enabled().filter { $0.lang == "ru" || $0.lang == "uk" }.contains { l in
                let m = Engine.keyMap(l)
                return Names.has(w.map { m[$0].map { en.string(key: $0, mods: 0) } ?? "?" }.joined(), lang: "en")
            }
        }
        ignored.subtract(junk)
        UserDefaults.standard.set(Array(ignored.sorted()), forKey: "ignored")
        UserDefaults.standard.set(true, forKey: "names118")
    }

    func ignore(_ w: String) {
        let l = w.lowercased()
        guard !l.isEmpty, !ignored.contains(l) else { return }
        ignored.insert(l)
        if Typist.dry != nil { return } // typing test: the real settings stay untouched
        UserDefaults.standard.set(Array(ignored.sorted().suffix(2000)), forKey: "ignored")
    }
    /// Typing test: every phrase starts with nothing remembered.
    func forgetForTest() { recentFixes = [:]; ignored = []; lastTypo = nil; spaceLayout = nil; handSwitched = false; latinRun = 0 }
    func noteFixed(_ original: String) {
        let now = Date()
        recentFixes = recentFixes.filter { now.timeIntervalSince($0.value) < 180 }
        recentFixes[Engine.core(original).lowercased()] = now
    }
    /// True when the word must stay as typed: put back before, or fixed a moment ago and typed again by hand.
    func keep(_ w: String) -> Bool {
        let l = Engine.core(w).lowercased()
        if ignored.contains(l) || ignored.contains(w.lowercased()) { return true }
        if let at = recentFixes[l], Date().timeIntervalSince(at) < 180 {
            recentFixes[l] = nil
            ignore(l)
            Diag.log("typed again after a fix: kept as is")
            return true
        }
        return false
    }

    /// The last typo fix, so that double Shift right after it puts the word back.
    struct Typo { let original: String; let fixed: String; let at: Date; var punct = false }
    private(set) var lastTypo: Typo?

    // MARK: typing

    func reset() {
        keys.removeAll()
        cycle = nil
        ghost = nil; glued = nil; fragment = false; rejected = false; autoStart = nil
    }

    // MARK: the person's own hand (1.1.8: "упрямо названия брендов начинает менять")

    /// What our last fix left right before the cursor ("asks "), while nothing was typed after it.
    private var ghost: (text: String, fixed: String)? = nil
    /// The word being typed goes on from what is left of our fix: "as" + "us".
    private var glued: (head: String, fixed: String)? = nil
    /// The word being typed may go on from text we know nothing about (it was deleted into with Backspace).
    private var fragment = false
    /// The last fix was deleted by hand: the word typed instead of it is meant exactly so.
    private var rejected = false
    private var autoStart: (index: Int, at: Date)? = nil
    /// The layout at the last space: another one at the next letter means the person switched it.
    private var spaceLayout: (id: String, at: Date)? = nil
    private var handSwitched = false
    /// Latin words in a row, to tell a name inside a Russian or Ukrainian phrase from an English phrase.
    private var latinRun = 0

    func noteSpace(_ id: String) { spaceLayout = (id, Date()) }

    /// The finished word is the person's correction of our fix: leave it alone, and remember it for good.
    func leaveAlone() -> Bool {
        defer { glued = nil; rejected = false }
        guard let r = words().last else { return false }
        let w = text(r)
        if let g = glued {
            let whole = Engine.core(g.head + w)
            if !whole.isEmpty, whole.lowercased() != Engine.core(g.fixed).lowercased() { ignore(whole); Diag.log("corrected by hand: remembered") }
            return true
        }
        if rejected { _ = keep(w); return true }
        return false
    }

    func refreshLayouts() {
        layouts = Dictionary(Layouts.enabled().map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    func layout(_ id: String) -> Layout? {
        if let l = layouts[id] { return l }
        refreshLayouts()
        return layouts[id]
    }

    /// Called for every real key press. Returns nothing; only updates the phrase.
    func keyDown(code: UInt16, flags: CGEventFlags) {
        cycle = nil
        lastTypo = nil
        if flags.contains(.maskCommand) || flags.contains(.maskControl) {
            reset(); return
        }
        switch code {
        case 51: // backspace
            if flags.contains(.maskAlternate) { reset(); return }
            if keys.isEmpty {
                if let g = ghost, !g.text.isEmpty {
                    ghost!.text.removeLast()
                    if ghost!.text.isEmpty { ghost = nil; rejected = true }
                } else if let g = glued, !g.head.isEmpty {
                    glued!.head.removeLast()
                    if glued!.head.isEmpty { glued = nil; rejected = true }
                } else { fragment = true }
                return
            }
            keys.removeLast()
            if let a = autoStart, keys.count <= a.index {
                if Date().timeIntervalSince(a.at) < 30 { rejected = true }
                autoStart = nil
            }
            return
        case 36, 48, 76, 53, 117, 115, 119, 116, 121, 123, 124, 125, 126:
            reset(); return // Enter, Tab, Esc, Delete, Home/End, Page keys, arrows
        default: break
        }
        guard let current = Layouts.current() else { reset(); return }
        if layouts[current.id] == nil { refreshLayouts() }
        let mods = Engine.mods(flags)
        let text = current.string(key: code, mods: mods)
        guard let scalar = text.unicodeScalars.first, scalar.value >= 0x20, scalar.value != 0x7F else {
            reset(); return // function keys and the like
        }
        if keys.isEmpty, let g = ghost {
            if let c = g.text.last, c != " ", text != " " { glued = (String(g.text.split(separator: " ").last ?? ""), g.fixed) }
            ghost = nil
        }
        if code == 49 { noteSpace(current.id); fragment = false; glued = nil; rejected = false }
        else if keys.isEmpty || keys.last!.isSpace {
            handSwitched = spaceLayout.map { $0.id != current.id && Date().timeIntervalSince($0.at) < 20 } ?? false
        }
        keys.append(Key(code: code, mods: mods, layoutID: current.id))
        if keys.count > 400 { keys.removeFirst(keys.count - 400) }
    }

    static func mods(_ flags: CGEventFlags) -> UInt32 {
        var m: UInt32 = 0
        if flags.contains(.maskShift) { m |= 2 }
        if flags.contains(.maskAlphaShift) { m |= 4 }
        if flags.contains(.maskAlternate) { m |= 8 }
        return m
    }

    // MARK: text helpers

    /// What the keys put on screen, each in its own layout, dead keys joined to the next key.
    func text(_ range: Range<Int>) -> String {
        var out = "", dead: UInt32 = 0, lastID = ""
        for k in keys[range] {
            if let s = k.shown { out += s; continue }
            if k.layoutID != lastID { dead = 0; lastID = k.layoutID }
            out += layout(k.layoutID)?.translate(key: k.code, mods: k.mods, dead: &dead) ?? ""
        }
        return out
    }

    /// What the same keys would have given on another layout.
    func text(_ range: Range<Int>, in l: Layout) -> String {
        var dead: UInt32 = 0
        return keys[range].map { $0.shown ?? l.translate(key: $0.code, mods: $0.mods, dead: &dead) }.joined()
    }

    /// Word ranges (no spaces) in the phrase.
    func words() -> [Range<Int>] {
        var out: [Range<Int>] = []
        var start: Int? = nil
        for (i, k) in keys.enumerated() {
            if k.isSpace { if let s = start { out.append(s..<i); start = nil } } else if start == nil { start = i }
        }
        if let s = start { out.append(s..<keys.count) }
        return out
    }

    // MARK: the fix

    struct Plan {
        let start: Int
        let target: Layout
        let before: String
        let after: String
    }

    /// Decide what to retype and into which layout, without touching anything.
    func plan() -> Plan? {
        let words = words()
        guard let last = words.last, let srcLayout = layout(keys[last.upperBound - 1].layoutID) else { return nil }
        let candidates = uniqueByLang(Layouts.enabled().filter { Layouts.languages.contains($0.lang) && $0.lang != srcLayout.lang })
        guard !candidates.isEmpty else { return nil }

        var best: (score: Int, start: Int, layout: Layout)? = nil
        for t in candidates {
            // the tail of words that are not words of the current language
            var startWord = words.count - 1
            var i = words.count - 1
            while i >= 0 {
                let w = words[i]
                let src = text(w)
                let dst = text(w, in: t)
                if src == dst || !Spell.hasLetters(src) { i -= 1; continue } // digits, signs: neutral
                // stop at a real word of the current language, unless it is also a word in the target
                // (",elm" is "elm" in English but "будь" in Ukrainian; "b" is a letter but "и" a word)
                if Spell.isWord(src, lang: srcLayout.lang) && !(Spell.hasLetters(dst) && Spell.isWord(dst, lang: t.lang)) { break }
                startWord = i
                i -= 1
            }
            var score = 0
            for w in words[startWord...] {
                let dst = text(w, in: t)
                if Spell.hasLetters(dst) && Spell.isWord(dst, lang: t.lang) { score += 2 + dst.count }
            }
            let prefer = (t.lang == lastCyrillic) ? 1 : 0
            let total = score * 2 + prefer
            if best == nil || total > best!.score {
                best = (total, words[startWord].lowerBound, t)
            }
        }
        guard let b = best else { return nil }
        let range = b.start..<keys.count
        return Plan(start: b.start, target: b.layout, before: text(range), after: text(range, in: b.layout))
    }

    /// Double Shift: retype the wrong-layout tail. Pressed again, goes to the next layout, then back.
    func fix() {
        if let t = lastTypo, Date().timeIntervalSince(t.at) < 8 { // put back a word the typo fix changed
            Typist.replace(deleting: t.fixed.count + 1, with: t.original + " ")
            if !t.punct { ignore(Engine.core(t.original)) } // a comma or a capital put back says nothing about the word
            lastTypo = nil
            reset()
            return
        }
        guard !keys.isEmpty else { NSSound.beep(); return }
        if var c = cycle, Date().timeIntervalSince(c.at) < 8, c.start < keys.count {
            if let w = c.autoWord { ignore(w) } // the automatic fix was wrong
            c.position = (c.position + 1) % c.order.count
            cycle = Cycle(start: c.start, order: c.order, position: c.position, at: Date())
            if let l = layout(c.order[c.position]) { retype(from: c.start, to: l) }
            return
        }
        guard let p = plan() else { NSSound.beep(); return }
        let original = keys[keys.count - 1].layoutID
        var order = [p.target.id]
        for l in uniqueByLang(Layouts.enabled().filter { Layouts.languages.contains($0.lang) }) where !order.contains(l.id) && l.id != original {
            order.append(l.id)
        }
        order.append(original)
        retype(from: p.start, to: p.target)
        cycle = Cycle(start: p.start, order: order, position: 0, at: Date())
    }

    private func retype(from start: Int, to target: Layout) {
        let range = start..<keys.count
        let old = text(range)
        let new = text(range, in: target)
        Typist.replace(deleting: old.count, with: new)
        for i in range { keys[i].layoutID = target.id }
        if ["uk", "ru"].contains(target.lang) { lastCyrillic = target.lang }
        Layouts.select(target)
    }


    // MARK: automatic fix (after a space or Enter)

    /// The last word was typed in the wrong layout: return where the retyping starts and the layout.
    /// Strict on purpose: the word must not be a word of the current language
    /// and must be a dictionary word in the other one.
    /// Fixed short phrases typed on the Latin layout: each word alone means nothing ("b", "nl"), so no word check
    /// catches them, even after English words ("asus benq b nl" -> "asus benq и тд"; 1.1.7).
    static let setPhrases: [String: Set<String>] = [
        "ru": ["и тд", "и т.д.", "и т.д", "и тп", "и т.п.", "и т.п", "и др", "и др.", "и пр", "и пр.", "и проч", "и проч.", "и тд.", "и тп."],
        "uk": ["і тд", "і т.д.", "і т.д", "і тп", "і т.п.", "і т.п", "та ін", "та ін.", "та інше", "і т.і.", "і тд.", "і тп."],
    ]
    func setPhrasePlan(_ words: [Range<Int>], _ src: Layout) -> (start: Int, target: Layout)? {
        guard src.lang == "en", words.count >= 2 else { return nil }
        let a = words[words.count - 2], b = words[words.count - 1]
        guard b.lowerBound == a.upperBound + 1, keys[a].allSatisfy({ $0.layoutID == src.id }),
              keys[b].allSatisfy({ $0.layoutID == src.id }) else { return nil }
        for t in uniqueByLang(Layouts.enabled().filter { $0.lang == "ru" || $0.lang == "uk" }) {
            let s = (text(a, in: t) + " " + text(b, in: t)).lowercased()
            if Engine.setPhrases[t.lang]?.contains(s) == true { return (a.lowerBound, t) }
        }
        return nil
    }

    /// "Ь.Ф", "Ь?Ф" -> "M&A", "И2И" -> "B2B": a term with a sign or a digit, exactly as the list has it.
    func termPlan(_ word: String, _ last: Range<Int>, _ src: Layout) -> (start: Int, target: Layout)? {
        guard src.lang != "en", word.count >= 2, word.count <= 8, !handSwitched, !keep(word),
              let en = uniqueByLang(Layouts.enabled()).first(where: { $0.lang == "en" }) else { return nil }
        let dst = text(last, in: en).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?/"))
        // "&" shares its key with a period on the Russian layout: "К.В" are initials, "Ь.Ф" are not
        if dst.contains("&"), word.dropLast().contains("."), !["m&a", "p&l", "q&a", "s&p", "h&m", "at&t"].contains(dst.lowercased()) { return nil }
        return Names.signed.contains(dst.lowercased()) ? (last.lowerBound, en) : nil
    }

    func autoPlan() -> (start: Int, target: Layout)? {
        guard let lastKey = keys.last, !lastKey.isSpace else { return nil }
        let words = words()
        guard let last = words.last, let src = layout(lastKey.layoutID), Layouts.languages.contains(src.lang) else { return nil }
        let word = text(last)
        if let p = setPhrasePlan(words, src) { return p }
        if let p = termPlan(word, last, src) { return p }
        let letters = word.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        guard letters >= 2, word.count <= 40 else { return nil }
        if word.rangeOfCharacter(from: CharacterSet.decimalDigits) != nil { return nil }
        if word.contains(where: { "@/\\_:#$%^&*=+<>|~".contains($0) }) && src.lang == "en" { return nil } // code, mail, links
        if keep(word) { return nil }
        // the layout was switched by hand for this very word: a short one is what the person wanted ("в kfc", "5 usd")
        if handSwitched, letters <= 4 { return nil }
        if Engine.meant(word, lang: src.lang) {
            // a word of both languages ("ще" / "it") follows the phrase's other language: "make ще" -> "make it"
            let ws = self.words()
            guard ws.count >= 2, let prevLayout = layout(keys[ws[ws.count - 2].upperBound - 1].layoutID),
                  prevLayout.lang != src.lang, Layouts.languages.contains(prevLayout.lang) else { return nil }
            let prev = text(ws[ws.count - 2])
            let dst = text(last, in: prevLayout)
            guard Spell.hasLetters(prev), Spell.isWord(prev, lang: prevLayout.lang),
                  // a brand or a term lives in any phrase: it says nothing about the next word ("asus ще")
                  !(prevLayout.lang == "en" && Names.has(Engine.core(prev).lowercased(), lang: "en")),
                  !Spell.isWord(text(ws[ws.count - 2], in: src), lang: src.lang),
                  dst != word, Spell.hasLetters(dst), Engine.plausible(source: word, target: dst, lang: prevLayout.lang),
                  Spell.isWord(dst, lang: prevLayout.lang), prevLayout.lang != "en" || KnownEnglish.has(dst),
                  !ignored.contains(dst.lowercased()) else { return nil }
            return (last.lowerBound, prevLayout)
        }

        // a word of the other Cyrillic language stays in Cyrillic ("твои" on the Ukrainian layout is Russian, not Arabic)
        if src.lang == "uk" || src.lang == "ru", Engine.meant(word, lang: src.lang == "uk" ? "ru" : "uk") { return nil }
        var best: (score: Int, layout: Layout)? = nil
        for t in uniqueByLang(Layouts.enabled().filter { Layouts.languages.contains($0.lang) && $0.lang != src.lang }) {
            let dst = text(last, in: t)
            guard dst != word, Spell.hasLetters(dst), Engine.plausible(source: word, target: dst, lang: t.lang),
                  Spell.isWord(dst, lang: t.lang), t.lang != "en" || KnownEnglish.has(dst) else { continue }
            if t.lang == "en", src.lang == "ru" || src.lang == "uk" {
                // two letters inside a Russian or Ukrainian phrase are a shortening ("20 шт" is not "20 in", "на ру" not "на he")
                if letters <= 2, inCyrillicPhrase { continue }
                // three that read as a syllable are one too ("сек" is not "ctr", "каз" not "rfp"); "дщш" is "loi"
                if letters == 3, Names.has(Engine.core(dst).lowercased(), lang: "en"), Ngram.wordlike(Engine.core(word).lowercased(), lang: src.lang) { continue }
            }
            // three Latin letters are an abbreviation more often than a rare word ("kfc" is not "лас", "ltd" not "дев")
            if src.lang == "en", letters == 3, !Common3.has(dst, lang: t.lang) { continue }
            // Hebrew, Greek, Arabic come from frequency lists with noise in the tail: frequent words only,
            // and never when the word is just a typo in its own language ("teh" stays English)
            if Lexicon.covers(t.lang) {
                guard dst.count >= 2, let r = Lexicon.rank(dst, lang: t.lang), r < (dst.count <= 3 ? 3000 : 15000) else { continue }
                if typoPlan() != nil { continue }
            }
            // a word the dictionary knows as it is beats one known only as another form or as jargon
            // ("cnfhst" is Russian "старые", not a form of Ukrainian "старі")
            let plain = Slang.has(dst, lang: t.lang) || Spell.plain(dst.trimmingCharacters(in: CharacterSet.letters.inverted), lang: t.lang)
            let score = dst.count * 4 + (plain ? 2 : 0) + (t.lang == lastCyrillic ? 1 : 0)
            if best == nil || score > best!.score { best = (score, t) }
        }
        guard let b = best ?? unknownWordTarget(word, from: src, range: last).map({ (score: 0, layout: $0) }) else { return nil }

        // short words just before it ("b ghbdtn" -> "и привет"), typed in the same wrong layout
        var start = last.lowerBound
        var i = words.count - 2
        while i >= 0 {
            let w = words[i]
            guard keys[w.upperBound - 1].layoutID == src.id else { break }
            let s = text(w), d = text(w, in: b.layout)
            let short = s.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count <= 2
            // a short word that is a real word where it was typed stays ("и peretz" keeps its "и"; "b ghbdtn" -> "и привет")
            if short && Engine.commonShort(s, lang: src.lang) { break }
            if s == d || (short && Spell.isWord(d, lang: b.layout.lang)) { start = w.lowerBound; i -= 1 } else { break }
        }
        return (start, b.layout)
    }

    /// A word typed in the wrong layout is fixed into a real word, never into signs or into an abbreviation by chance:
    /// letters were typed, letters come out (an apostrophe only inside: "don't"); two letters become only a common
    /// short word ("ша" -> "if", never "тф" -> "na"); a short word in capitals only a known abbreviation ("ЫУЩ" -> "SEO",
    /// never "ТЗ" -> "NP").
    static func plausible(source: String, target: String, lang: String) -> Bool {
        let srcLetters = source.filter { $0.isLetter }.count
        let core = target.trimmingCharacters(in: CharacterSet.letters.inverted)
        if srcLetters == source.count {
            // signs only after the word, as typed punctuation ("ьфвуб" -> "made,"), never before it (",s")
            let tail = target.dropFirst(core.count)
            guard target.hasPrefix(core), core.allSatisfy({ $0.isLetter || "'’ʼ".contains($0) }),
                  tail.allSatisfy({ ".,;:!?".contains($0) }) else { return false }
            if !tail.isEmpty && core.count < 3 { return false }
            if target.contains(where: { "'’ʼ".contains($0) }) && target.filter({ $0.isLetter }).count < 3 { return false }
        }
        let letters = core.filter { $0.isLetter }
        // two letters: a common short word, or an English abbreviation ("ьд" -> "ml"; 1.1.7)
        if letters.count <= 2 && !commonShort(String(letters), lang: lang)
            && !(lang == "en" && Engine.twoLetterEN.contains(String(letters).lowercased())) { return false }
        if letters.count <= 3 && source == source.uppercased() && source != source.lowercased() {
            return abbreviations[lang]?.contains(letters.lowercased()) == true
                || (lang == "en" && letters.count == 3 && Names.has(letters.lowercased(), lang: "en"))
        }
        return true
    }
    /// English abbreviations of two letters a word typed on a Cyrillic layout may become ("ьд" -> "ml"); "мк", "вд" stay
    static let twoLetterEN: Set<String> = ["ml", "ai", "ui", "ux", "js", "qa", "ok", "pr", "hr", "pm", "id"]
    static let abbreviations: [String: Set<String>] = [
        "en": ["seo", "crm", "erp", "api", "url", "ceo", "cto", "cfo", "coo", "php", "css", "js", "ui", "ux", "ai", "ok", "usa", "uk", "eu",
               "faq", "pdf", "pr", "hr", "it", "pm", "qa", "sql", "aws", "mvp", "kpi", "roi", "smm", "ppc", "cms", "llm", "ios", "mac", "vpn", "dns", "ssl",
               "ml", "dl", "ar", "vr", "gpu", "cpu", "ssd", "hdd", "usb", "hdmi", "nas", "saas", "b2b", "b2c",
               "spa", "sow", "soc", "gap", "arm", "sap", "sla", "nda", "dma", "act", "ace"],
        "ru": ["сша", "ооо", "смм", "сео", "ии", "тз", "пк", "ес", "рф", "оаэ", "смс", "вуз", "фио", "ип", "мфо", "жкх", "гибдд"],
        "uk": ["сша", "тов", "фоп", "смм", "сео", "ші", "тз", "пк", "єс", "оае", "смс", "зсу", "пдв", "єдрпоу"],
    ]

    /// The typed word is a word where it was typed. The checkers pass some strings no one types ("hrbb", "ище"),
    /// so short Cyrillic words and English words must also be on the lists of words macOS really offers.
    static func meant(_ word: String, lang: String) -> Bool {
        guard Spell.isWord(word, lang: lang) else { return false }
        let core = word.trimmingCharacters(in: CharacterSet.letters.union(CharacterSet(charactersIn: "'’ʼ")).inverted).lowercased()
        if Slang.has(core, lang: lang) || Jargon.has(core, lang: lang) || commonShort(core, lang: lang)
            || abbreviations[lang]?.contains(core) == true { return true }
        if lang == "en" { return KnownEnglish.has(core) || core.count >= 7 }
        if (lang == "ru" || lang == "uk"), core.count <= 4, let set = KnownShort.words[lang], !set.isEmpty {
            return set.contains(core.replacingOccurrences(of: "ʼ", with: "'").replacingOccurrences(of: "’", with: "'"))
        }
        return true
    }

    /// One- and two-letter words people really type in each language: never carried over to another layout.
    static let shortWords: [String: Set<String>] = [
        "en": ["a", "i", "am", "an", "as", "at", "be", "by", "do", "go", "he", "hi", "if", "in", "is", "it", "me", "my", "no", "of", "oh", "ok", "on", "or", "so", "to", "up", "us", "we"],
        "ru": ["а", "в", "и", "к", "о", "с", "у", "я", "бы", "во", "вы", "да", "до", "же", "за", "из", "им", "их", "ко", "ли", "мы", "на", "не", "ни", "но", "ну", "об", "он", "от", "по", "со", "то", "ты", "уж"],
        "uk": ["а", "в", "з", "і", "й", "о", "у", "я", "би", "во", "ви", "да", "до", "же", "за", "із", "їх", "ми", "на", "не", "ні", "ну", "об", "он", "по", "та", "те", "то", "ти", "чи", "що", "це", "як", "ще"],
    ]
    static func commonShort(_ w: String, lang: String) -> Bool {
        let l = w.lowercased().trimmingCharacters(in: CharacterSet.letters.inverted)
        return shortWords[lang]?.contains(l) ?? false
    }

    /// Retype the planned range in the target layout. The caller then types the space or Enter.
    func applyAuto(start: Int, target: Layout) {
        let original = keys[keys.count - 1].layoutID
        let word = text(words().last!)
        retype(from: start, to: target)
        var order = [target.id, original]
        for l in uniqueByLang(Layouts.enabled().filter { Layouts.languages.contains($0.lang) }) where !order.contains(l.id) {
            order.append(l.id)
        }
        cycle = Cycle(start: start, order: order, position: 0, at: Date(), autoWord: word)
        autoStart = (words().last!.lowerBound, Date())
        noteFixed(word)
    }

    /// Record a space that we type ourselves (after an automatic fix), keeping the cycle alive.
    func appendSpace(layoutID: String) {
        keys.append(Key(code: 49, mods: 0, layoutID: layoutID))
        noteSpace(layoutID)
    }


    // MARK: typos (after a space or Enter)

    /// Letters of a word without the punctuation around it.
    static func core(_ w: String) -> String {
        w.trimmingCharacters(in: CharacterSet.letters.union(CharacterSet(charactersIn: "'ʼ’")).inverted)
    }

    /// The last word is not a word of its language but is one letter (two in long words) away
    /// from the spell checker's correction: what to delete and what to type instead.
    func typoPlan() -> (delete: Int, original: String, fixed: String)? {
        guard let lastKey = keys.last, !lastKey.isSpace, let l = layout(lastKey.layoutID),
              Layouts.languages.contains(l.lang), let last = words().last,
              keys[last].allSatisfy({ $0.layoutID == lastKey.layoutID }) else { return nil }
        let word = text(last)
        let core = Engine.core(word)
        guard core.count >= 3, core.count <= 30, let r = word.range(of: core) else { return nil }
        let suffix = String(word[r.upperBound...])
        if suffix.contains(where: { $0.isLetter || $0.isNumber }) { return nil }
        if word[..<r.lowerBound].contains(where: { $0.isLetter || $0.isNumber }) { return nil }
        let lower = core.lowercased()
        if Spell.isWord(core, lang: l.lang) || keep(core) { return nil }
        // a capital letter means a name, a brand or an abbreviation (Боровой, iPhone, SEO): never touched
        if core != lower { return nil }
        if fragment { return nil }
        // a Latin word inside a Russian or Ukrainian phrase is a name or a term, whatever the dictionary says of it
        if l.lang == "en", inCyrillicPhrase { return nil }
        // a Russian word typed on the Ukrainian layout (and back) is not a typo
        // (only languages of the same script: the English checker passes any Cyrillic word)
        let same = Layouts.sameScript(core)
        let cyrillic = same.contains("uk")
        for other in same where other != l.lang {
            if Spell.isWord(core, lang: other) { return nil }
        }
        // the layout's language first; a Cyrillic word may be the other Cyrillic language
        // (Russian is often typed on the Ukrainian layout and back)
        var langs = cyrillic ? [l.lang] + ["uk", "ru"].filter { $0 != l.lang } : [l.lang]
        // a slip into the other Cyrillic language only inside a phrase in that language (Russian typed on the
        // Ukrainian layout); alone, only with the very same keys
        var otherLangPhrase = false
        if cyrillic { // the language of the rest of the phrase goes first
            var hits = ["uk": 0, "ru": 0]
            for w in words().dropLast() {
                let t = text(w)
                guard t.unicodeScalars.contains(where: { (0x400...0x4FF).contains($0.value) }) else { continue }
                let u = Spell.isWord(t, lang: "uk"), r = Spell.isWord(t, lang: "ru")
                if u && !r { hits["uk"]! += 1 } else if r && !u { hits["ru"]! += 1 }
            }
            if hits["uk"]! != hits["ru"]! { langs = hits["uk"]! > hits["ru"]! ? ["uk", "ru"] : ["ru", "uk"] }
            otherLangPhrase = langs.first != l.lang
        }
        // three letters: only two neighbours swapped ("тчо" -> "что", "teh" -> "the"), and only one way to read it
        if core.count == 3 {
            let a = Array(lower)
            var found = Set<String>()
            for i in 0..<(a.count - 1) where a[i] != a[i + 1] {
                var b = a
                b.swapAt(i, i + 1)
                let w = String(b)
                // English abbreviations are three letters too ("cta" is not "cat"): only the commonest words there
                if l.lang == "en" && !Common3.has(w, lang: "en") { continue }
                if langs.contains(where: { Spell.isWord(w, lang: $0) }) { found.insert(w) }
            }
            var pick = found.count == 1 ? found.first : nil
            if found.count > 1 { // several readings: the one the spell checker ranks first, if any
                for lang in langs { if let g = Engine.guesses(lower, lang: lang).first(where: { found.contains($0) }) { pick = g; break } }
            }
            guard let w = pick else { return nil }
            return (core.count + suffix.count, core + suffix, w + suffix)
        }

        // "коечто", "коекак", "будьщо": the particle in front, always with a hyphen
        for (head, tails) in ["кое": Engine.koeTails, "кой": ["что", "кто", "как"], "будь": Engine.budTails] where lower.hasPrefix(head) {
            let rest = String(lower.dropFirst(head.count))
            if tails.contains(rest) { return (core.count + suffix.count, core + suffix, head + "-" + rest + suffix) }
        }
        // "както", "гдето", "ктонибудь": a pronoun and its particle, always with a hyphen
        for tail in ["нибудь", "небудь", "либо", "то"] where lower.hasSuffix(tail) {
            let head = String(lower.dropLast(tail.count))
            let heads = tail == "то" ? Engine.toHeads.union(["як", "хто", "що", "де", "коли", "куди", "який", "яка", "яке", "які"]) : Engine.toHeads.union(["хто", "що", "де", "коли", "куди", "який", "як"])
            if heads.contains(head) || (tail != "то" && langs.contains(where: { Engine.meant(head, lang: $0) && Spell.plain(head, lang: $0) })) {
                return (core.count + suffix.count, core + suffix, head + "-" + tail + suffix)
            }
        }
        // the keys really pressed for the letters of the word (one key per letter)
        guard word.count == last.count else { return nil }
        let prefix = word.distance(from: word.startIndex, to: r.lowerBound)
        let typed = keys[(last.lowerBound + prefix)..<(last.lowerBound + prefix + core.count)].map { $0.code }

        // every guess of the checkers, priced as a typing slip: a missing, extra or swapped letter costs 1,
        // a wrong letter costs 1 only when its key is next to the right one (2 otherwise)
        let limit = lower.count >= 8 ? 2 : 1
        var best: (cost: Int, word: String)? = nil
        for lang in langs {
            guard let lay = Layouts.enabled().first(where: { $0.lang == lang }) else { continue }
            let map = Engine.keyMap(lay)
            for c in Engine.guesses(lower, lang: lang) {
                let codes = Lexicon.keyForm(c, lang: lang).map { map[$0] ?? 999 }
                let cost = Engine.slips(typed, codes)
                // the other Cyrillic language only with the very same keys ("чтобі" -> "чтобы"); a slip and another
                // language at once is a guess too far ("яндекс" never becomes "індекс")
                if lang != l.lang && cost > 0 && !otherLangPhrase { continue }
                var price = cost * 2
                // long words take three slips when each is a slip of the fingers: a key pressed twice or its neighbour
                // hit too, a neighbour key instead, a key missed, two keys swapped ("пониипавет" -> "понимает"),
                // and only when a key was pressed twice, the surest sign of hurried typing (unknown words stay untouched);
                // such a guess loses to any guess within the usual slips
                if cost == limit + 1, lower.count >= 9, Engine.doubles(typed) > Engine.doubles(codes),
                   Engine.fingerSlips(typed, codes) <= 3 { price = limit * 2 + 1 }
                if price <= limit * 2 + 1, best == nil || price < best!.cost { best = (price, c) } // ties: the checker's order
            }
        }
        // a word borrowed from English stays as typed ("таска" is not "тачка", "аппка" is not "папка"), unless the fix
        // is a common word ("ничео" -> "ничего"), the same English word in Russian ("категори" -> "категория"),
        // the same keys in the other Cyrillic language ("біть" -> "быть"), or two neighbouring letters swapped ("полсе")
        if cyrillic, let b = best, b.cost > 0, Anglicism.looks(lower), !Engine.swapped(lower, b.word), !Anglicism.looks(b.word),
           !langs.contains(where: { Engine.common(b.word, lang: $0) }) { return nil }
        // two words typed without a space ("неможет", "пишешьчто"): when nothing else fits, or when the only fix
        // would drop a short word glued on ("атам" -> "там" is "а там", "еслия" -> "если" is "если я")
        let shape: Int? = best == nil ? 0 : (Substring(best!.word) == lower.dropFirst() ? 1 : (Substring(best!.word) == lower.dropLast() ? -1 : nil))
        if let sh = shape, let s = splitPlan(word: word, core: core, suffix: suffix, langs: langs, shape: sh) { return (s.delete, s.original, s.fixed) }
        guard let c = best?.word else { return nil }
        return (core.count + suffix.count, core + suffix, c + suffix)
    }

    /// One of the twenty words macOS offers first for its first two letters: a word everyone types.
    private static var completionCache: [String: [String]] = [:]
    static func common(_ w: String, lang: String) -> Bool {
        let p = String(w.prefix(2)), key = lang + ":" + p
        if completionCache[key] == nil {
            completionCache[key] = NSSpellChecker.shared.completions(forPartialWordRange: NSRange(location: 0, length: (p as NSString).length),
                                                                     in: p, language: lang, inSpellDocumentWithTag: 0) ?? []
        }
        return completionCache[key]!.contains(w)
    }

    /// Two letters next to each other swapped, nothing else ("полсе" / "после").
    static func swapped(_ a: String, _ b: String) -> Bool {
        let x = Array(a), y = Array(b)
        guard x.count == y.count else { return false }
        let diff = (0..<x.count).filter { x[$0] != y[$0] }
        return diff.count == 2 && diff[1] == diff[0] + 1 && x[diff[0]] == y[diff[1]] && x[diff[1]] == y[diff[0]]
    }

    /// Short words people often run into the next one without a space: prepositions, conjunctions, pronouns,
    /// the commonest adverbs and verbs ("неможет", "унас", "потомучто", "оченьважный", "можетбыть").
    static let glueWords: [String: Set<String>] = [
        "ru": ["а", "в", "и", "к", "о", "с", "у", "я", "бы", "во", "вы", "да", "до", "же", "за", "из", "ко", "ли", "мы", "на", "не", "ни",
               "но", "ну", "об", "он", "от", "по", "со", "то", "ты", "что", "как", "так", "это", "этот", "эта", "эти", "все", "всё", "там",
               "тут", "уже", "еще", "ещё", "она", "они", "оно", "его", "ему", "её", "нет", "для", "при", "без", "под", "над", "про", "мне",
               "меня", "тебе", "тебя", "нам", "вам", "нас", "вас", "них", "мой", "твой", "наш", "ваш", "вот", "очень", "просто", "может",
               "можно", "нужно", "надо", "будет", "быть", "есть", "тоже", "также", "потом", "потому", "теперь", "сейчас", "только", "даже",
               "вообще", "давай", "пока", "если", "чтобы", "когда", "где", "куда", "тогда", "здесь", "перед", "после", "через", "между",
               "чем", "кто", "или", "был", "была", "были", "было", "раз", "весь", "вся", "сразу", "опять", "почему", "зачем", "сколько"],
        "uk": ["а", "в", "і", "з", "о", "у", "я", "би", "ви", "до", "же", "за", "із", "ми", "на", "не", "ні", "ну", "об", "по", "та",
               "те", "то", "ти", "чи", "що", "це", "як", "ще", "так", "все", "вже", "там", "тут", "вона", "вони", "воно", "його", "йому",
               "її", "мені", "мене", "тобі", "тебе", "нам", "вам", "нас", "вас", "них", "мій", "твій", "наш", "ваш", "для", "при", "без",
               "під", "над", "про", "ось", "від", "дуже", "просто", "може", "можна", "треба", "буде", "бути", "теж", "також", "потім",
               "тому", "тепер", "зараз", "тільки", "навіть", "взагалі", "давай", "поки", "якщо", "щоб", "коли", "де", "куди", "тоді",
               "перед", "після", "через", "між", "ніж", "хто", "або", "був", "була", "були", "було", "одразу", "знову", "чому", "навіщо"],
    ]
    static let rightGlue: Set<String> = ["я", "в", "и", "же", "бы", "би", "мне", "мені", "тебе", "тобі", "мы", "ми", "вы", "ви",
        "ты", "он", "она", "вона", "они", "вони", "что", "що", "это", "це", "не", "здесь", "тут", "тоже", "теж", "также", "також",
        "быть", "бути", "был", "была", "было", "были", "був", "була", "було", "були", "есть", "уже", "вже", "еще", "ещё", "ще", "все", "всё",
        "там", "так", "как", "як", "его", "його", "нас", "вас", "нам", "вам", "очень", "дуже", "просто", "сейчас", "зараз", "потом", "потім"]
    /// Prefixes that are also prepositions: before a verb they make one word ("переставить", "подложку" stays).
    static let prefixGlue: Set<String> = ["по", "на", "за", "под", "от", "до", "про", "при", "вы", "из", "об", "над", "раз", "с", "у",
                                           "о", "вз", "пере", "ви", "з", "від", "під", "роз", "со", "без"]
    static let verbEnds = ["ть", "ти", "ться", "тись", "л", "ла", "ли", "ло", "лся", "лась", "лось", "лись", "ешь", "ет", "ют", "ут",
                           "ит", "ат", "ят", "ем", "им", "ете", "ите", "ся", "сь", "в", "вши", "нный", "нная", "нное", "нные", "ный",
                           "ная", "ное", "ные", "ка", "ки", "ку", "кой", "ок", "ние", "ния", "нию", "нием"]
    static let adjEnds = ["ые", "ый", "ая", "ое", "ого", "ому", "ых", "ым", "ой", "ую", "ий", "ие", "яя", "ее", "ими", "ыми", "і", "а"]
    static let hyphenTails: Set<String> = ["нибудь", "либо", "небудь", "таки"]
    static let toHeads: Set<String> = ["как", "кто", "что", "где", "когда", "куда", "какой", "какая", "какие", "какое", "какого", "какую",
                                       "почему", "зачем", "чей", "чья", "сколько", "откуда", "чего", "кого", "чем", "кем"]

    /// Two words typed without a space between them: one of them a short common word, the other a real word.
    /// shape 1: only the first letter as a word ("атам"), -1: only the last one ("еслия"), 0: any place.
    func splitPlan(word: String, core: String, suffix: String, langs: [String], shape: Int = 0) -> (delete: Int, original: String, fixed: String)? {
        let lower = core.lowercased()
        let a = Array(lower)
        guard a.count >= 4, a.count <= 30, core == lower else { return nil }
        var best: (score: Int, left: String, right: String)? = nil
        for lang in langs {
            let glue = Engine.glueWords[lang] ?? []
            for i in 1..<a.count {
                if shape == 1 && i != 1 || shape == -1 && i != a.count - 1 { continue }
                let left = String(a[..<i]), right = String(a[i...])
                let lg = glue.contains(left)
                // on the right only words that often follow without a space ("если я", "думаю в", "хочется не");
                // never "с" (English plural: "драфтс"), "ли", "на", "но" ("френдли", "уебищно")
                var rg = Engine.rightGlue.contains(right)
                // a single letter on the right only when the checker itself drops it ("еслия" -> "если")
                if right.count == 1 { rg = rg && left.count >= 4 && shape == -1 }
                guard lg || rg || Engine.hyphenTails.contains(right) else { continue }
                func real(_ w: String) -> Bool { Engine.meant(w, lang: lang) && Spell.plain(w, lang: lang) && w.count >= 2 }
                if lg && !rg {
                    guard right.count >= 3, real(right) else { continue }
                    // a prefix before a verb or a noun made from one is one word ("переставить", "подложка")
                    if Engine.prefixGlue.contains(left) && Engine.verbEnds.contains(where: { right.hasSuffix($0) }) { continue }
                    // "не" and "ни" join adjectives ("недешевые"); "ни" only before a common word ("николь" stays)
                    if (left == "не" || left == "ни") && Engine.adjEnds.contains(where: { right.hasSuffix($0) }) && right.count >= 4 { continue }
                    if left == "ни" && !Engine.common(right, lang: lang) { continue }
                    // a long prefix before a noun is mostly one word ("подкатегории", "сооснователя"); a single letter
                    // goes off only before a common word or when the checker itself drops it ("атам" -> "а там")
                    if (Engine.prefixGlue.contains(left) && left.count >= 2 && !["по", "на", "за", "до", "не"].contains(left)
                        || left.count == 1 && shape == 0) && !Engine.common(right, lang: lang) { continue }
                } else if rg && !lg {
                    guard left.count >= 2, real(left) || Engine.hyphenTails.contains(right) else { continue }
                } else if !lg && !rg {
                    guard Engine.hyphenTails.contains(right), real(left) else { continue }
                }
                let score = min(left.count, right.count) + (lg && rg ? 5 : 0)
                if best == nil || score > best!.score { best = (score, left, right) }
            }
        }
        guard let b = best else { return nil }
        let hyphen = Engine.hyphenTails.contains(b.right) || (b.right == "то" && Engine.toHeads.contains(b.left))
        return (core.count + suffix.count, core + suffix, b.left + (hyphen ? "-" : " ") + b.right + suffix)
    }

    /// Wrong layout and a slip at once ("ghbdtm" -> "привет"): the word is nothing in its layout,
    /// and in another layout it is one slip (two in long words) away from a dictionary word.
    func comboPlan() -> (delete: Int, original: String, fixed: String, target: Layout)? {
        guard let lastKey = keys.last, !lastKey.isSpace, let src = layout(lastKey.layoutID),
              Layouts.languages.contains(src.lang), let last = words().last,
              keys[last].allSatisfy({ $0.layoutID == lastKey.layoutID }) else { return nil }
        let word = text(last)
        guard word.count == last.count, word.count >= 5, word.count <= 30,
              word.allSatisfy({ $0.isLetter }), !fragment,
              !Spell.isWord(word, lang: src.lang), !keep(word) else { return nil }
        // a word borrowed from English and typed in Cyrillic on purpose ("пушь", "аякс") is not a Latin word with a slip
        if (src.lang == "ru" || src.lang == "uk") && Anglicism.looks(word) { return nil }
        let typed = keys[last].map { $0.code }
        let limit = word.count >= 8 ? 2 : 1
        var best: (cost: Int, word: String, layout: Layout)? = nil
        for t in uniqueByLang(Layouts.enabled().filter { Layouts.languages.contains($0.lang) && $0.lang != src.lang }) {
            // across alphabets only: Russian and Ukrainian share most letters, a slip between them is a typo
            if Layouts.sameScript(word).contains(t.lang) { continue }
            let dst = text(last, in: t)
            guard dst.allSatisfy({ $0.isLetter }) else { continue }
            let lower = dst.lowercased()
            // keep a capital first letter; skip ALL CAPS and mixed case
            let capital: Bool
            if dst == lower { capital = false }
            else { continue } // a capital means a name ("Валерия", "Стас"): a layout slip plus a typo is too far a guess there
            if Spell.isWord(lower, lang: t.lang) { continue } // a plain layout fix, not this
            let map = Engine.keyMap(t)
            for c in Engine.guesses(lower, lang: t.lang) {
                let cost = Engine.slips(typed, Lexicon.keyForm(c, lang: t.lang).map { map[$0] ?? 999 })
                // a real word, and really another one: the checker sometimes hands back the very letters it was given
                guard cost > 0, c != lower, Spell.isWord(c, lang: t.lang), t.lang != "en" || KnownEnglish.has(c) else { continue }
                let fixed = capital ? String(c.prefix(1)).uppercased() + c.dropFirst() : c
                let better = best == nil || cost < best!.cost
                    || (cost == best!.cost && c.count == lower.count && best!.word.count != lower.count)
                if cost <= limit, better { best = (cost, fixed, t) }
            }
        }
        guard let b = best else { return nil }
        return (word.count, word, b.word, b.layout)
    }

    /// After a combined fix: switch the keyboard and remember it so double Shift can undo it.
    func noteCombo(original: String, fixed: String, target: Layout) {
        if ["uk", "ru"].contains(target.lang) { lastCyrillic = target.lang }
        Layouts.select(target)
        noteTypo(original: original, fixed: fixed)
    }

    /// Letter -> key code on a layout (plain and with Shift).
    private static var keyMaps: [String: [Character: UInt16]] = [:]
    static func keyMap(_ l: Layout) -> [Character: UInt16] {
        if let m = keyMaps[l.id] { return m }
        var m: [Character: UInt16] = [:]
        for mods: UInt32 in [2, 0] {
            for code: UInt16 in 0...50 {
                let s = l.string(key: code, mods: mods).lowercased()
                if s.count == 1, let ch = s.first { m[ch] = code }
            }
        }
        keyMaps[l.id] = m
        return m
    }

    /// Where each letter key sits on the keyboard (ANSI, rows staggered as on a Mac).
    static let keyPos: [UInt16: (x: Double, y: Double)] = {
        var p: [UInt16: (Double, Double)] = [:]
        let rows: [([UInt16], Double)] = [
            ([50, 18, 19, 20, 21, 23, 22, 26, 28, 25, 29, 27, 24], 0),
            ([12, 13, 14, 15, 17, 16, 32, 34, 31, 35, 33, 30, 42], 1.5),
            ([0, 1, 2, 3, 5, 4, 38, 40, 37, 41, 39], 1.75),
            ([6, 7, 8, 9, 11, 45, 46, 43, 47, 44], 2.25),
        ]
        for (y, (codes, x0)) in rows.enumerated() {
            for (i, c) in codes.enumerated() { p[c] = (x0 + Double(i), Double(y)) }
        }
        return p
    }()

    static func neighbours(_ a: UInt16, _ b: UInt16) -> Bool {
        guard let p = keyPos[a], let q = keyPos[b] else { return false }
        return abs(p.y - q.y) <= 1 && abs(p.x - q.x) <= 1.3
    }

    /// Edit distance over key presses, with a wrong key priced by how far it is from the right one.
    static func slips(_ a: [UInt16], _ b: [UInt16]) -> Int {
        if a.isEmpty || b.isEmpty { return max(a.count, b.count) }
        var d = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 0...a.count { d[i][0] = i }
        for j in 0...b.count { d[0][j] = j }
        for i in 1...a.count {
            for j in 1...b.count {
                let sub = a[i - 1] == b[j - 1] ? 0 : (neighbours(a[i - 1], b[j - 1]) ? 1 : 2)
                d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + sub)
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1) }
            }
        }
        return d[a.count][b.count]
    }

    static func doubles(_ a: [UInt16]) -> Int { a.count < 2 ? 0 : (1..<a.count).filter { a[$0] == a[$0 - 1] }.count }

    /// Edit distance that counts only slips of the fingers: an extra key equal or next to a key typed beside it,
    /// a missed key, a neighbour key instead of the right one, two keys swapped. Anything else costs 9.
    static func fingerSlips(_ a: [UInt16], _ b: [UInt16]) -> Int {
        if a.isEmpty || b.isEmpty { return 9 }
        var d = Array(repeating: Array(repeating: 99, count: b.count + 1), count: a.count + 1)
        d[0][0] = 0
        for i in 0...a.count {
            for j in 0...b.count {
                if i == 0 && j == 0 { continue }
                var v = 99
                if i > 0 { // a[i-1] typed but not meant
                    let prev = i > 1 ? a[i - 2] : nil, next = i < a.count ? a[i] : nil
                    let near = [prev, next].contains { $0 != nil && ($0 == a[i - 1] || neighbours($0!, a[i - 1])) }
                    v = min(v, d[i - 1][j] + (near ? 1 : 9))
                }
                if j > 0 { v = min(v, d[i][j - 1] + 1) } // a key missed
                if i > 0, j > 0 {
                    let sub = a[i - 1] == b[j - 1] ? 0 : (neighbours(a[i - 1], b[j - 1]) ? 1 : 9)
                    v = min(v, d[i - 1][j - 1] + sub)
                    if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { v = min(v, d[i - 2][j - 2] + 1) }
                }
                d[i][j] = v
            }
        }
        return min(d[a.count][b.count], 9)
    }

    /// The checker's guesses in order of likelihood: lower-case words only (no names, no case-only changes).
    static func guesses(_ w: String, lang: String) -> [String] {
        if Lexicon.covers(lang) { return Lexicon.near(w, lang: lang) }
        let sc = NSSpellChecker.shared
        let r = NSRange(location: 0, length: (w as NSString).length)
        var list = sc.guesses(forWordRange: r, in: w, language: lang, inSpellDocumentWithTag: 0) ?? []
        if let c = sc.correction(forWordRange: r, in: w, language: lang, inSpellDocumentWithTag: 0), !list.contains(c) { list.append(c) }
        // our own words (the dictionaries lack swearing) go first when they are as close
        let own = Slang.list(lang).filter { $0.first == w.first && distance(w, $0) <= 2 }.sorted { distance(w, $0) < distance(w, $1) }
        list = own + list.filter { !own.contains($0) }
        return list.filter { $0 != w && $0 == $0.lowercased() && $0.allSatisfy { $0.isLetter || "'ʼ’".contains($0) }
            && (own.contains($0) || Ngram.possible($0, lang: lang)) }
    }

    /// Remember a typo fix (the space after it was typed by us), so double Shift can undo it.
    func noteTypo(original: String, fixed: String) {
        reset()
        lastTypo = Typo(original: original, fixed: fixed, at: Date())
        ghost = (fixed + " ", fixed)
        if let id = Layouts.current()?.id { noteSpace(id) }
        noteFixed(original)
    }

    /// Edit distance with swapped neighbours counted as one edit.
    static func distance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty || y.isEmpty { return max(x.count, y.count) }
        var d = Array(repeating: Array(repeating: 0, count: y.count + 1), count: x.count + 1)
        for i in 0...x.count { d[i][0] = i }
        for j in 0...y.count { d[0][j] = j }
        for i in 1...x.count {
            for j in 1...y.count {
                let cost = x[i - 1] == y[j - 1] ? 0 : 1
                d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + cost)
                if i > 1, j > 1, x[i - 1] == y[j - 2], x[i - 2] == y[j - 1] { d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1) }
            }
        }
        return d[x.count][y.count]
    }

    private func uniqueByLang(_ list: [Layout]) -> [Layout] {
        var seen = Set<String>()
        return list.filter { seen.insert($0.lang).inserted }
    }

    // MARK: self test (no keyboard, no permissions)

    /// Builds the phrase as if `typed` had been typed on the layout `layoutID`.
    /// Self test: pretend all keys so far were pressed on another layout.
    func relabel(to layoutID: String) { for i in keys.indices { keys[i].layoutID = layoutID } }

    func simulate(_ typed: String, on layoutID: String, append: Bool = false) -> Bool {
        guard let l = layout(layoutID) else { return false }
        var map: [Character: (UInt16, UInt32)] = [:]
        for mods: UInt32 in [0, 2] {
            for code: UInt16 in 0..<128 {
                let s = l.string(key: code, mods: mods)
                if s.count == 1, let c = s.first, map[c] == nil { map[c] = (code, mods) }
            }
        }
        if !append { reset() }
        for c in typed {
            guard let (code, mods) = map[c] else { return false }
            keys.append(Key(code: code, mods: mods, layoutID: l.id))
        }
        return true
    }
}

enum Spell {
    static func hasLetters(_ s: String) -> Bool { s.unicodeScalars.contains { CharacterSet.letters.contains($0) } }

    /// True if the system spell checker knows every word in `s` for this language.
    static func isWord(_ s: String, lang: String) -> Bool {
        let trimmed = s.trimmingCharacters(in: CharacterSet.letters.inverted)
        guard !trimmed.isEmpty else { return false }
        if Slang.has(trimmed, lang: lang) { return true }
        if Jargon.has(trimmed, lang: lang) { return true }
        if Engine.abbreviations[lang]?.contains(trimmed.lowercased()) == true { return true }
        if Lexicon.covers(lang) { return Lexicon.has(trimmed, lang: lang) } // the system checker passes anything there
        // checked in lower case: the checker takes any capitalised or all-caps letters as a name
        // or an abbreviation ("Щл", "ЩЛ" pass, "щл" does not)
        if plain(trimmed, lang: lang) { return true }
        // another ending of a known word ("логотипы" from "логотип"); remembered, the checker is slow
        let key = lang + ":" + trimmed.lowercased()
        if let m = morphCache[key] { return m }
        let m = Morph.has(trimmed, lang: lang) { plain($0, lang: lang) }
        if morphCache.count > 5000 { morphCache.removeAll() }
        morphCache[key] = m
        return m
    }
    private static var morphCache: [String: Bool] = [:]
    /// The system checker alone, in lower case.
    static func plain(_ s: String, lang: String) -> Bool {
        let r = NSSpellChecker.shared.checkSpelling(of: s.lowercased(), startingAt: 0, language: lang, wrap: false,
                                                    inSpellDocumentWithTag: 0, wordCount: nil)
        return r.location == NSNotFound
    }
}

/// Three-letter words people really write (Resources/common3_<lang>.txt): the only ones a three-letter abbreviation may
/// be taken for.
enum Common3 {
    static let words: [String: Set<String>] = {
        var out: [String: Set<String>] = [:]
        for lang in ["en", "ru", "uk"] {
            if let url = Bundle.main.url(forResource: "common3_\(lang)", withExtension: "txt") { out[lang] = Slang.read(url) }
        }
        return out
    }()
    static func has(_ w: String, lang: String) -> Bool {
        let l = Engine.core(w).lowercased()
        guard l.count == 3, let set = words[lang] else { return true } // the other languages have their own rule
        return set.contains(l) || Slang.userWords().contains(l) || Slang.words[lang]?.contains(l) == true
    }
}

// MARK: words no dictionary knows (owner, 2026-12-17: "нотаризация" typed on the Latin layout stayed as "yjnfhbpfwbz")

/// How often two letters stand side by side in the words of a language (Resources/bigrams_<lang>.txt, built by
/// tools/bigrams.py from the macOS word lists; ^ is the start of a word, $ its end).
enum Ngram {
    private static var tables: [String: [String: Int]] = [:]
    static func table(_ lang: String) -> [String: Int] {
        if let t = tables[lang] { return t }
        var t: [String: Int] = [:]
        if let url = Bundle.main.url(forResource: "bigrams_\(lang)", withExtension: "txt"),
           let s = try? String(contentsOf: url, encoding: .utf8) {
            for line in s.split(separator: "\n") {
                let p = line.split(separator: "\t")
                if p.count == 2, let n = Int(p[1]) { t[String(p[0])] = n }
            }
        }
        tables[lang] = t
        return t
    }
    static let vowels: [String: Set<Character>] = ["en": Set("aeiouy"), "ru": Set("аеёиоуыэюя"), "uk": Set("аеиіїоуєюя")]

    /// Every pair of letters occurs in some real word of the language. The macOS checker accepts and even suggests
    /// letter soup now and then (Russian "бьувзкуыыщ" for "medpresso" typed on the Russian layout); a word of its
    /// own dictionary always passes, since the tables are built from those words. Apostrophes split the word.
    static func possible(_ w: String, lang: String) -> Bool {
        let t = table(lang)
        guard !t.isEmpty else { return true }
        for part in w.lowercased().split(whereSeparator: { "'ʼ’".contains($0) }) {
            let a = Array(part)
            for i in 0..<max(0, a.count - 1) where t[String(a[i]) + String(a[i + 1])] == nil { return false }
        }
        return true
    }

    /// Pairs of letters that (almost) never meet in this language.
    static func rare(_ w: String, lang: String, atMost: Int) -> Int {
        let t = table(lang)
        guard !t.isEmpty else { return 0 }
        let a = Array("^" + w.lowercased() + "$")
        return (0..<(a.count - 1)).filter { (t[String(a[$0]) + String(a[$0 + 1])] ?? 0) <= atMost }.count
    }
    /// How natural the letters read in this language: the mean of log counts of its pairs.
    static func score(_ w: String, lang: String) -> Double {
        let t = table(lang)
        let a = Array("^" + w.lowercased() + "$")
        guard a.count > 1 else { return 0 }
        return (0..<(a.count - 1)).map { log(Double((t[String(a[$0]) + String(a[$0 + 1])] ?? 0) + 1)) }.reduce(0, +) / Double(a.count - 1)
    }
    static func vowelShare(_ w: String, lang: String) -> Double {
        guard let v = vowels[lang], !w.isEmpty else { return 0 }
        return Double(w.lowercased().filter { v.contains($0) }.count) / Double(w.count)
    }
    /// Not a word of this language as letters go: two impossible pairs, or almost no vowels.
    static func foreign(_ w: String, lang: String) -> Bool {
        let r = rare(w, lang: lang, atMost: 3)
        return r >= 2 || (r >= 1 && vowelShare(w, lang: lang) < 0.15)
    }
    /// Reads like a word of this language: every pair of letters is common there, vowels in a normal share.
    static func wordlike(_ w: String, lang: String) -> Bool {
        let v = vowelShare(w, lang: lang)
        return rare(w, lang: lang, atMost: 5) == 0 && v >= 0.25 && v <= 0.7
    }
}

extension Engine {
    /// A word no dictionary has, typed on the Latin layout: its letters are impossible in English and read as
    /// a word in Cyrillic ("yjnfhbpfwbz" -> "нотаризация"). Latin to Cyrillic only: unknown English words typed
    /// on the Cyrillic layout are too rare and the guess too loose. Tested on the owner's own messages: no English or
    /// technical word (nginx, struct, https, mkdir) is touched.
    func unknownWordTarget(_ word: String, from src: Layout, range: Range<Int>) -> Layout? {
        guard src.lang == "en", word.count >= 5, word.count == range.count, word.allSatisfy({ $0.isLetter }),
              word.dropFirst().allSatisfy({ $0.isLowercase }), Ngram.foreign(word, lang: "en"),
              // a known word with one slip on the other layout is the better guess ("ajnjuhfaabb" -> "фотографии")
              comboPlan() == nil, typoPlan() == nil else { return nil }
        var found: [(layout: Layout, score: Double)] = []
        var seen = Set<String>()
        for t in Layouts.enabled() where (t.lang == "uk" || t.lang == "ru") && seen.insert(t.lang).inserted {
            let dst = text(range, in: t)
            if dst.allSatisfy({ $0.isLetter }), Ngram.wordlike(dst, lang: t.lang), !ignored.contains(dst.lowercased()) {
                found.append((t, Ngram.score(dst, lang: t.lang)))
            }
        }
        // Russian or Ukrainian: the one whose letters read more naturally (Russian "одинаковые", not a Ukrainian
        // spelling with і); nearly even, the language of the phrase (the last one fixed into)
        guard var best = found.first else { return nil }
        for f in found.dropFirst() {
            let margin = f.layout.lang == lastCyrillic ? -0.15 : (best.layout.lang == lastCyrillic ? 0.15 : 0)
            if f.score > best.score + margin { best = f }
        }
        return best.layout
    }
}

// MARK: punctuation (owner, 2026-12-17: "запятые и точки поможем, и тире, двоеточия ставить, вопрос знак")
// Commas before the conjunctions that always take one, a space after a comma typed without it, no space before
// a comma, a dash for a hyphen standing alone, a period or a comma typed on the Cyrillic letter of its Latin key,
// a capital after the end of a sentence and a question mark on questions sent with Return. Cyrillic text only where
// Latin is too often code. Double Shift right after puts it back.

extension Engine {
    static func cyrillic(_ s: String) -> Bool { s.unicodeScalars.contains { (0x400...0x4FF).contains($0.value) } }

    // MARK: Russian and Ukrainian in one phrase (2026-12-17: "як твои справі", "а чого ті не выправляешь")

    func remember(_ text: String) {
        let w = Engine.core(text).lowercased()
        if !w.isEmpty { latinRun = Engine.cyrillic(w) ? 0 : latinRun + 1 }
        guard !w.isEmpty, Engine.cyrillic(w), w.allSatisfy({ $0.isLetter || "'ʼ’".contains($0) }) else { return }
        recent.append((w, Engine.cyrLang(w), Date()))
        if recent.count > 8 { recent.removeFirst(recent.count - 8) }
    }
    /// A message sent (plain Return) or a test phrase: the next words start a new phrase.
    func forgetPhrase() { recent.removeAll(); latinRun = 0 }
    /// Russian or Ukrainian words in the phrase so far, and not a long run of English after them.
    var inCyrillicPhrase: Bool { !fresh.isEmpty && latinRun < 4 }
    private var fresh: [(word: String, lang: String, at: Date)] { recent.filter { Date().timeIntervalSince($0.at) < 300 } }
    /// The language the phrase is clearly in so far: words only it has (a word with its own letters counts twice,
    /// "привіт"), at least two, and not one only the other language has. One word is not enough: "Цена від 10".
    func phraseLang() -> String? {
        var n = ["uk": 0, "ru": 0]
        for w in fresh where !w.lang.isEmpty {
            let own = w.lang == "uk" ? "іїєґ" : "ыэъё"
            n[w.lang]! += w.word.contains(where: { own.contains($0) }) ? 2 : 1
        }
        if n["uk"]! >= 2 && n["ru"]! == 0 { return "uk" }
        if n["ru"]! >= 2 && n["uk"]! == 0 { return "ru" }
        return nil
    }
    /// The same keys on the other Cyrillic layout: "мі" is Russian "мы" typed on the Ukrainian layout.
    static let keyTwinRu: [Character: Character] = ["і": "ы", "є": "э", "ї": "ъ", "'": "ё"]
    static let keyTwinUk: [Character: Character] = ["ы": "і", "э": "є", "ъ": "ї", "ё": "'"]
    static func keyTwin(_ w: String, to lang: String) -> String {
        let m = lang == "ru" ? keyTwinRu : keyTwinUk
        return String(w.map { m[$0] ?? $0 })
    }
    /// The language only this word belongs to: "uk", "ru", or "" for both, neither, or a word that is the other
    /// language's word typed on this layout ("мі", "єто" are Russian "мы", "это": they say nothing).
    static func cyrLang(_ w: String) -> String {
        let u = Engine.meant(w, lang: "uk"), r = Engine.meant(w, lang: "ru")
        guard u != r else { return "" }
        let other = u ? "ru" : "uk"
        let twin = keyTwin(w, to: other)
        if twin != w, Engine.meant(twin, lang: other) { return "" }
        return u ? "uk" : "ru"
    }

    /// The same sounds in the other language's letters: Ukrainian "и" is Russian "ы", Russian "и" is Ukrainian "і"...
    /// (and the same key on the other layout: "і" is where "ы" is)
    static let soundsUk: [Character: [String]] = ["ы": ["и", "і"], "и": ["и", "і", "ї"], "е": ["е", "є"], "э": ["е", "є"],
                                                  "ё": ["ьо", "йо", "'"], "ъ": ["'", "ї"]]
    static let soundsRu: [Character: [String]] = ["и": ["и", "ы"], "і": ["и", "ы"], "ї": ["и", "ъ"], "є": ["е", "э"], "е": ["е", "э"],
                                                  "'": ["ъ", "ь", "ё"], "ʼ": ["ъ", "ь"], "’": ["ъ", "ь"], "ґ": ["г"]]
    /// A word written the way the other language spells it, put into that language's letters: "твои" -> "твої",
    /// "выправляешь" -> "виправляєш", "ты" -> "ти"; "ти" -> "ты", "і" -> "и". The spelling with the fewest letters
    /// changed, and only when there is one such spelling.
    static func respell(_ w: String, to lang: String) -> String? {
        let map = lang == "uk" ? soundsUk : soundsRu
        var stem = Array(w), tail = "", base = 0
        if lang == "uk", w.hasSuffix("шь") { stem.removeLast(); base = 1 }          // "робишь" -> "робиш"
        else if lang == "uk", w.hasSuffix("тся") { stem.removeLast(3); tail = "ться"; base = 1 }
        var opts: [[(String, Int)]] = stem.map { c in
            if let m = map[c] { return m.map { ($0, $0 == String(c) ? 0 : 1) } }
            return [(String(c), 0)]
        }
        if lang == "ru", w.count >= 4, w.hasSuffix("ш"), !opts.isEmpty { opts[opts.count - 1] = [("ш", 0), ("шь", 1)] } // "робиш" -> "робишь"
        guard opts.reduce(1, { $0 * $1.count }) <= 512 else { return nil }
        var found: [(String, Int)] = []
        func walk(_ i: Int, _ s: String, _ cost: Int) {
            if i == opts.count {
                let v = s + tail
                guard cost + base > 0, v != w else { return }
                if Spell.plain(v, lang: lang), v.count > 4 || meant(v, lang: lang) { found.append((v, cost + base)) }
                return
            }
            for (o, c) in opts[i] { walk(i + 1, s + o, cost + c) }
        }
        walk(0, "", 0)
        guard let m = found.map({ $0.1 }).min() else { return nil }
        let best = Set(found.filter { $0.1 == m }.map { $0.0 })
        return best.count == 1 ? best.first : nil
    }
    /// Words after which a Ukrainian noun is plural: "твої справі" is "твої справи".
    static let pluralBefore: Set<String> = ["мої", "твої", "свої", "наші", "ваші", "їхні", "ці", "оці", "всі", "усі", "деякі", "інші"]
    /// A Ukrainian verb of "ти": "виправляєш", "робиш", "можеш".
    static func verbOfTy(_ w: String) -> Bool {
        w.count >= 4 && ["єш", "иш", "їш", "еш"].contains(where: { w.hasSuffix($0) }) && Spell.isWord(w, lang: "uk")
    }

    /// Ukrainian typed with Russian spelling inside a Ukrainian phrase (and Russian with Ukrainian in a Russian one):
    /// "як твои справі" -> "як твої справи", "а чого ті не выправляешь" -> "а чого ти не виправляєш", "а ти где" -> "а ты где".
    func mixPlan() -> (delete: Int, original: String, fixed: String, lang: String)? {
        guard let lastKey = keys.last, !lastKey.isSpace else { return nil }
        let ws = words()
        guard let last = ws.last else { return nil }
        let word = text(last)
        let core = Engine.core(word)
        // "еслі" is Russian "если" typed on the Ukrainian layout, whatever stands around it (no Ukrainian word)
        let clear = phraseLang()
        guard let p = clear ?? (core.lowercased() == "еслі" ? "ru" : nil) else { return nil }
        guard word.count == last.count, !core.isEmpty, core.count <= 25, Engine.cyrillic(core),
              let r = word.range(of: core), word[..<r.lowerBound].isEmpty, !keep(core) else { return nil }
        let suffix = String(word[r.upperBound...])
        guard suffix.allSatisfy({ ".,;:!?".contains($0) }) else { return nil }
        let lower = core.lowercased()
        let capital = core != lower
        guard !capital || (core.first!.isUppercase && core.dropFirst() == lower.dropFirst()) else { return nil } // no ALL CAPS
        if capital && !(sentenceStart() || (ws.count == 1 && fresh.isEmpty)) { return nil }
        var fixed = lower
        if !Engine.meant(lower, lang: p) {
            // the same keys on the other layout are the layout fix's job ("єто" -> "это" switches the keyboard and takes
            // the short words before it along): here only spellings by sound ("твои" -> "твої")
            let twin = Engine.keyTwin(lower, to: p)
            if twin != lower, Engine.meant(twin, lang: p) { return nil }
            // only a real word of the other language ("твои", "ты", "ти"); a word of neither is the typo fix's ("иони" -> "они")
            // or a Russian one with a Ukrainian letter Russian does not have ("еслі", "спісок" -> "если", "список")
            guard Engine.meant(lower, lang: p == "uk" ? "ru" : "uk") || (p == "ru" && lower.contains(where: { "іїє".contains($0) })) else { return nil }
            if let v = Engine.respell(lower, to: p) { fixed = v }
        } else if p == "uk", lower.count >= 4, lower.hasSuffix("і"), let prev = fresh.last?.word, Engine.pluralBefore.contains(prev) {
            let v = String(lower.dropLast()) + "и"
            if Spell.plain(v, lang: "uk") { fixed = v }
        }
        // "ті" or "ты" before a verb of "ти" is "ти": "ті не виправляєш" -> "ти не виправляєш"
        var start = last.lowerBound, head = ""
        if p == "uk", Engine.verbOfTy(fixed), ws.count >= 2 {
            var i = ws.count - 2
            if text(ws[i]).lowercased() == "не", i >= 1 { i -= 1 }
            let t = text(ws[i])
            let between = text(ws[i].upperBound..<last.lowerBound)
            if ["ті", "ты"].contains(t.lowercased()), between.count == last.lowerBound - ws[i].upperBound,
               between.allSatisfy({ $0 == " " || "не".contains($0) }) {
                start = ws[i].lowerBound
                head = (t.first!.isUppercase ? "Ти" : "ти") + between
            }
        }
        let out = head + (capital ? fixed.prefix(1).uppercased() + fixed.dropFirst() : fixed) + suffix
        let original = text(start..<keys.count)
        guard out != original else { return nil }
        return (original.count, original, out, p)
    }

    /// Conjunctions that take a comma before them, and words after which they do not ("для того щоб", "і що").
    static let commaBefore: [String: Set<String>] = [
        "uk": ["але", "проте", "однак", "зате", "щоб", "що", "бо", "а", "якщо", "котрий", "котра", "котре", "котрі", "котрого",
               "котрої", "котрому", "котрій", "котрим", "котрих", "котру"],
        "ru": ["но", "однако", "зато", "чтобы", "что", "а", "если", "который", "которая", "которое", "которые", "которого",
               "которой", "которому", "которым", "которых", "которую", "котором"],
    ]
    static let noCommaAfter: [String: Set<String>] = [
        "uk": ["і", "й", "та", "а", "але", "або", "чи", "ні", "не", "тому", "через", "так", "лише", "тільки", "навіть", "саме",
               "аж", "хоч", "хоча", "ну", "для", "того", "тим", "від", "до", "на", "за", "в", "у", "з", "із", "зі", "по", "про",
               "при", "о", "об", "що", "щоб", "бо", "ніж", "як", "ось", "от", "ото", "якщо", "коли", "буква", "літера", "де",
               "перед", "над", "під", "між", "без", "після", "замість", "крім", "серед", "біля", "коло", "щодо"],
        "ru": ["и", "а", "но", "или", "либо", "ни", "не", "потому", "оттого", "так", "лишь", "только", "даже", "именно", "хоть",
               "хотя", "ну", "для", "того", "тем", "в", "во", "на", "за", "с", "со", "к", "ко", "о", "об", "от", "до", "по", "про",
               "при", "из", "что", "чтобы", "чем", "ли", "же", "вот", "как", "если", "когда", "буква", "где",
               "перед", "над", "под", "между", "без", "после", "вместо", "кроме", "среди", "около", "ради", "у",
               "через", "насчет", "насчёт"],
    ]
    /// Words that never take a comma between them and "что", "если" ("пока что", "ты что", "это что", "особенно если").
    static let noCommaAsk: [String: Set<String>] = [
        "ru": ["я", "ты", "он", "она", "оно", "мы", "вы", "они", "это", "ещё", "еще", "пока", "разве", "почти", "особенно", "будто",
               "словно", "тоже", "уже", "кое", "кой", "кто", "чуть", "едва", "просто", "сначала", "теперь", "сейчас", "тогда", "есть"],
        "uk": ["я", "ти", "він", "вона", "воно", "ми", "ви", "вони", "це", "ще", "поки", "хіба", "майже", "особливо", "наче", "ніби",
               "мов", "теж", "вже", "будь", "хтозна", "казна", "бозна", "невідь", "кое", "хто", "ледь", "просто", "спочатку", "тепер",
               "зараз", "тоді", "є", "абищо"],
    ]
    static let asking: Set<String> = ["что", "если", "що", "якщо"]

    // MARK: hyphens between words typed apart (1.1.8: "кое что" became "кое, что")

    static let koeTails: Set<String> = ["что", "чего", "чему", "чем", "кто", "кого", "кому", "кем", "как", "где", "куда", "когда", "откуда",
        "какой", "какая", "какое", "какие", "какого", "какую", "каких", "каким", "какому", "какими", "чей", "чья", "чьё", "чьи"]
    static let budTails: Set<String> = ["що", "чого", "чому", "чим", "хто", "кого", "кому", "ким", "де", "куди", "коли", "звідки",
        "який", "яка", "яке", "які", "якого", "якої", "якому", "якій", "яким", "якою", "яких", "якими", "яку", "чий", "чия", "чиє", "чиї"]
    /// First word -> what follows it through a hyphen.
    static let hyphenHeads: [String: [String: Set<String>]] = [
        "ru": ["кое": koeTails, "кой": ["что", "кто", "как"], "из": ["за", "под"], "все": ["таки"], "всё": ["таки"], "опять": ["таки"],
               "довольно": ["таки"], "прямо": ["таки"], "во": ["первых", "вторых"], "в": ["третьих", "четвертых", "четвёртых", "пятых"]],
        "uk": ["будь": budTails, "казна": budTails.union(["як"]), "хтозна": budTails.union(["як"]), "бозна": budTails.union(["як"]),
               "все": ["таки"], "усе": ["таки"], "з": ["за", "під", "над", "поміж"], "із": ["за", "під"], "по": ["перше", "друге", "третє", "четверте", "п'яте"]],
    ]
    /// The particle after a pronoun or an adverb: "кто нибудь", "где то". Not "чем то": "лучше, чем то".
    static let toAfter: Set<String> = Set(["как", "кто", "кого", "кому", "кем", "что", "чего", "чему", "где", "когда", "куда", "откуда",
        "почему", "зачем", "отчего", "сколько", "чей", "чья", "чьё", "чьи"]).union(koeTails.filter { $0.hasPrefix("как") })
    static let anyAfter: Set<String> = toAfter.union(koeTails)
    static let anyAfterUk: Set<String> = budTails.union(["як", "скільки"])
    /// After these words "что то" is a conjunction and a pronoun: "думаю, что то решение".
    static let sayVerbs: Set<String> = ["думаю", "думаешь", "думает", "знаю", "знаешь", "знает", "кажется", "понимаю", "понял", "поняла",
        "считаю", "считаешь", "вижу", "видно", "уверен", "уверена", "говорят", "говорит", "говорил", "сказал", "сказала", "сказали",
        "значит", "понятно", "потому", "так", "пишет", "пишут", "написал", "заметил", "помню", "верно", "ясно", "жаль", "рад", "то", "тем", "того", "том", "тому"]

    /// The last two words belong together with a hyphen: "кое что" -> "кое-что", "кто нибудь" -> "кто-нибудь".
    private func hyphenJoin() -> Bool {
        let ws = words()
        guard ws.count >= 2, let l = lang(of: ws[ws.count - 1]), l == "ru" || l == "uk" else { return false }
        let lastR = ws[ws.count - 1], prevR = ws[ws.count - 2]
        guard lastR.lowerBound == prevR.upperBound + 1 else { return false }
        let rawPrev = text(prevR), rawLast = text(lastR)
        let last = Engine.core(rawLast).lowercased()
        guard rawLast.lowercased().hasPrefix(last), rawLast.count == lastR.count, !last.isEmpty else { return false }
        let prev = rawPrev.lowercased()
        guard prev.allSatisfy({ $0.isLetter }) else { return false }
        var yes = Engine.hyphenHeads[l]?[prev]?.contains(last) ?? false
        if !yes, l == "ru", ["нибудь", "либо"].contains(last) { yes = Engine.anyAfter.contains(prev) }
        if !yes, l == "uk", last == "небудь" { yes = Engine.anyAfterUk.contains(prev) }
        // "по русски", "по українськи"
        if !yes, prev == "по", last.count >= 6, l == "ru" ? (last.hasSuffix("ски") || last.hasSuffix("цки")) : (last.hasSuffix("ськи") || last.hasSuffix("цьки")) { yes = true }
        // "что" may already have our comma before it: "сделай, что нибудь" -> "сделай что-нибудь"
        let ours = prevR.lowerBound >= 2 && keys[prevR.lowerBound - 1].isSpace && keys[prevR.lowerBound - 2].shown == ","
        if !yes, l == "ru", last == "то", rawLast.count == 2, Engine.toAfter.contains(prev) {
            yes = true
            if prev == "что" || prev == "как" {
                // the phrase may have been cut by a fix: then the word before is the last but two we remember
                let past = fresh.dropLast(2).last?.word ?? ""
                let before = ws.count >= 3 ? Engine.core(text(ws[ws.count - 3])).lowercased() : past
                let typedComma = ws.count >= 3 && !ours && text(ws[ws.count - 3]).hasSuffix(",")
                yes = !Engine.sayVerbs.contains(before) && !typedComma
            }
        }
        guard yes else { return false }
        let from = ours && (prev == "что" || prev == "що" || prev == "чего") ? prevR.lowerBound - 2 : prevR.upperBound
        let old = text(from..<keys.count)
        if from < prevR.upperBound { keys.remove(at: prevR.lowerBound - 2) }
        let gap = from < prevR.upperBound ? prevR.upperBound - 1 : prevR.upperBound
        keys[gap] = signKey("-", layoutID: keys[gap - 1].layoutID)
        Typist.replace(deleting: old.count, with: text(from..<keys.count))
        return true
    }

    /// Shortenings that end in a period inside a sentence.
    static let shortenings: Set<String> = ["напр", "англ", "укр", "рус", "тыс", "тис", "млн", "млрд", "грн", "руб", "долл", "стр",
                                           "рис", "табл", "див", "ул", "вул", "просп", "обл", "проф", "акад", "доц", "ред", "изд",
                                           "вид", "мин", "хв", "сек", "етc", "etc", "approx", "incl", "dept", "corp"]
    /// Questions by their first words.
    static let questionHeads: [String: Set<String>] = [
        "uk": ["чи", "чому", "навіщо", "хіба", "невже", "нащо", "або", "скільки", "де", "куди", "звідки", "можеш", "можете",
               "зможеш", "зможете"],
        "ru": ["почему", "зачем", "разве", "неужели", "отчего", "или", "сколько", "где", "куда", "откуда", "можешь", "можете",
               "сможешь", "сможете"],
        "en": ["why"],
    ]
    static let questionPairs: Set<String> = ["can you", "could you", "would you", "will you", "do you", "did you", "are you",
                                             "have you", "is it", "is there", "are there", "should we", "can we", "could we",
                                             "do we", "shall we", "is this", "was it", "does it", "do they", "any idea",
                                             "any chance", "what is", "what's", "what are", "what do", "what does", "what did",
                                             "what about", "how do", "how does", "how did", "how can", "how much", "how many",
                                             "how long", "how about", "where is", "where are", "where do", "who is", "who are",
                                             "which one",
                                             "ты можешь", "вы можете", "ты сможешь", "вы сможете", "что думаешь", "что скажешь",
                                             "что еще", "что ещё", "что дальше", "что сам", "что у", "что там", "как думаешь",
                                             "как считаешь", "как дела", "как тебе", "как вам", "а если", "а что", "а как",
                                             "а где", "а может", "а ты", "а вы",
                                             "ти можеш", "ви можете", "ти зможеш", "ви зможете", "що думаєш", "що скажеш",
                                             "що ще", "що далі", "що там", "як думаєш", "як вважаєш", "як справи", "а що",
                                             "а як", "а де", "а якщо", "а може", "а ти", "а ви"]
    /// Questions by their last words: "...что думаешь", "...верно", "...или нет".
    static let questionEnds: Set<String> = ["думаешь", "считаешь", "скажешь", "думаете", "считаете", "скажете",
                                            "думаєш", "вважаєш", "скажеш", "думаєте", "вважаєте", "скажете"]
    static let questionTags: Set<String> = ["верно", "правильно"]
    /// "все верно", "це правильно" are answers, not questions.
    static let notTagAfter: Set<String> = ["все", "всё", "это", "не", "абсолютно", "совершенно", "вполне", "тоже", "очень",
                                           "так", "усе", "це", "цілком", "теж", "дуже", "було", "было", "сделал", "зробив",
                                           "понял", "зрозумів", "написано", "сделано", "зроблено"]
    static let questionTails: Set<String> = ["или нет", "чи ні", "не так", "or not"]

    /// The language of a word by where it was typed.
    private func lang(of w: Range<Int>) -> String? { layout(keys[w.upperBound - 1].layoutID)?.lang }

    /// The key that types `mark` on a layout, to remember a sign we add.
    private func signKey(_ mark: String, layoutID: String) -> Key { Key(code: 0, mods: 0, layoutID: layoutID, shown: mark) }

    /// What the last words look like now, to put them back with double Shift.
    func punctMark() -> (start: Int, text: String)? {
        let ws = words()
        guard let last = ws.last else { return nil }
        let start = ws.count >= 2 ? ws[ws.count - 2].lowerBound : last.lowerBound
        return (start, text(start..<keys.count))
    }
    /// After our own space: double Shift puts the words back as they were typed.
    func notePunct(_ m: (start: Int, text: String)) {
        guard m.start <= keys.count else { return }
        let now = text(m.start..<keys.count)
        guard now.hasSuffix(" "), String(now.dropLast()) != m.text else { return }
        lastTypo = Typo(original: m.text, fixed: String(now.dropLast()), at: Date(), punct: true)
    }

    /// "привіт,як" -> "привіт, як": a space after a sign typed between two real Cyrillic words.
    func spaceFix() -> Bool {
        guard let last = words().last else { return false }
        let w = text(last)
        let a = Array(w)
        guard a.count == last.count, let i = a.lastIndex(where: { ",;:!?.".contains($0) }), i >= 2, i < a.count - 1 else { return false }
        let before = String(a[..<i]), after = String(a[(i + 1)...])
        guard before.allSatisfy({ $0.isLetter }), after.allSatisfy({ $0.isLetter }),
              Engine.cyrillic(before), Engine.cyrillic(after), let l = lang(of: last), l == "uk" || l == "ru", !keep(w),
              Spell.isWord(before, lang: l), Engine.meant(after, lang: l) || Engine.commonShort(after, lang: l) else { return false }
        Typist.replace(deleting: after.count, with: " " + after)
        keys.insert(Key(code: 49, mods: 0, layoutID: keys[last.lowerBound + i].layoutID), at: last.lowerBound + i + 1)
        return true
    }

    /// "приветю" -> "привет.": the Latin key of a period, a comma, a colon typed on the Cyrillic layout at the end of a word.
    func endKeyFix(space: Bool) -> Bool {
        guard let last = words().last, last.count >= 3 else { return false }
        let k = keys[last.upperBound - 1]
        guard k.shown == nil, let l = layout(k.layoutID), l.lang == "uk" || l.lang == "ru",
              let lat = Layouts.enabled().first(where: { $0.lang == "en" }) else { return false }
        let w = text(last)
        guard w.count == last.count, let ch = w.last, ch.isLetter else { return false }
        let sign = lat.string(key: k.code, mods: k.mods)
        // before Return only an end of sentence makes sense ("Согласисьб⏎" is not "Согласись,⏎")
        guard space ? [".", ",", ":", "?"].contains(sign) : [".", "?"].contains(sign) else { return false }
        let stem = String(w.dropLast())
        guard stem.allSatisfy({ $0.isLetter }), stem.dropFirst().allSatisfy({ $0.isLowercase }),
              !Spell.isWord(w, lang: l.lang), !Spell.isWord(w, lang: l.lang == "uk" ? "ru" : "uk"), !keep(w),
              stem.count >= 4, Spell.isWord(stem, lang: l.lang) else { return false } // "Мнею" is not "Мне."
        Typist.replace(deleting: 1, with: sign)
        keys[last.upperBound - 1].shown = sign
        return true
    }

    /// The last word begins a sentence: the word before it ends with . ! or ? (not a shortening, not "...").
    func sentenceStart() -> Bool {
        let ws = words()
        guard ws.count >= 2 else { return false }
        let prev = text(ws[ws.count - 2])
        guard let end = prev.last, ".!?".contains(end), !prev.hasSuffix(".."), !prev.contains("://"),
              prev.dropLast().last?.isLetter == true else { return false }
        let core = Engine.core(prev).lowercased()
        if end == "." && (core.count < 4 || Engine.shortenings.contains(core) || core.contains(".")) { return false }
        return prev.unicodeScalars.contains { CharacterSet.letters.contains($0) }
    }

    /// Dash, comma before a conjunction, capital after a sentence: the last word is done (Space or Return).
    func postFixes(space: Bool) -> Bool {
        var changed = false
        var ws = words()
        guard var last = ws.last else { return false }
        // a hyphen standing alone between words is a dash: "так - і є" -> "так — і є"
        let t = text(last)
        if space, t == "-" || t == "--", ws.count >= 2 {
            let prev = text(ws[ws.count - 2])
            if let pc = prev.last, pc.isLetter || "»\")".contains(pc), Engine.cyrillic(prev) {
                Typist.replace(deleting: t.count, with: "—")
                keys.replaceSubrange(last, with: [signKey("—", layoutID: keys[last.lowerBound].layoutID)])
                return true
            }
        }
        if hyphenJoin() { return true }
        // a comma before "що", "але", "чтобы"...: "знаю що" -> "знаю, що"
        if ws.count >= 2, let l = lang(of: last), let set = Engine.commaBefore[l] {
            let w = text(last), prevR = ws[ws.count - 2], prev = text(prevR)
            if set.contains(w), let pc = prev.last, pc.isLetter, Engine.cyrillic(prev), Engine.cyrillic(w),
               !(Engine.noCommaAfter[l]?.contains(prev.lowercased()) ?? true),
               !(Engine.asking.contains(w) && Engine.noCommaAsk[l]?.contains(prev.lowercased()) == true),
               text(prevR.upperBound..<last.upperBound).count == last.upperBound - prevR.upperBound {
                let tail = text(prevR.upperBound..<keys.count)
                Typist.replace(deleting: tail.count, with: "," + tail)
                keys.insert(signKey(",", layoutID: keys[prevR.upperBound - 1].layoutID), at: prevR.upperBound)
                changed = true
                ws = words(); last = ws.last!
            }
        }
        // "потому что", "тому що": the comma goes before "потому": "пишу потому что" -> "пишу, потому что"
        if ws.count >= 3, let l = lang(of: last) {
            let w = text(last).lowercased(), prevR = ws[ws.count - 2], prev = text(prevR).lowercased()
            let ppR = ws[ws.count - 3], pp = text(ppR)
            if (l == "ru" && w == "что" && prev == "потому") || (l == "uk" && w == "що" && prev == "тому"),
               let pc = pp.last, pc.isLetter, Engine.cyrillic(pp),
               !(Engine.noCommaAfter[l]?.contains(pp.lowercased()) ?? true), !["и", "і", "й", "а", "но", "але", "не"].contains(pp.lowercased()),
               text(ppR.upperBound..<prevR.lowerBound) == " " {
                let tail = text(ppR.upperBound..<keys.count)
                Typist.replace(deleting: tail.count, with: "," + tail)
                keys.insert(signKey(",", layoutID: keys[ppR.upperBound - 1].layoutID), at: ppR.upperBound)
                changed = true
                ws = words(); last = ws.last!
            }
        }
        // a capital after the end of a sentence: "дякую. завтра" -> "дякую. Завтра"
        if sentenceStart() {
            let w = text(last)
            if let f = w.first, f.isLowercase, w.count == last.count, keys[last.lowerBound].shown == nil,
               w.contains(where: { $0.isLetter }), !w.contains("@"), !w.contains("/") {
                keys[last.lowerBound].mods |= 2
                let up = text(last)
                if up.first?.isUppercase == true {
                    Typist.replace(deleting: w.count, with: up)
                    changed = true
                } else { keys[last.lowerBound].mods &= ~2 }
            }
        }
        return changed
    }

    /// A question sent with Return gets its question mark: "Чи готово" -> "Чи готово?".
    func questionNeeded() -> Bool {
        let all = text(0..<keys.count)
        guard let end = all.last, end.isLetter else { return false }
        return Engine.isQuestion(all)
    }
    /// The last sentence of `all` reads as a question (its words, not its tone): first words, last words, a tag.
    static func isQuestion(_ all: String) -> Bool {
        // the last sentence only: "Готово. Или ещё нет" asks about "Или ещё нет"
        var start = all.startIndex
        var i = all.startIndex
        while i < all.endIndex {
            let c = all[i]
            let n = all.index(after: i)
            if ".!?…\n".contains(c), n < all.endIndex, all[n].isWhitespace { start = n }
            if c == "\n" { start = n }
            i = n
        }
        let sent = String(all[start...])
        if sent.contains("?") { return false }
        let ws = sent.split(whereSeparator: { !($0.isLetter || $0 == "-" || $0 == "'" || $0 == "’") }).map(String.init)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "-")) }
            .filter { $0.contains(where: { $0.isLetter }) }
        guard ws.count >= 2 else { return false }
        let first = ws[0], head = first.lowercased(), second = ws[1].lowercased()
        let low = ws.map { $0.lowercased() }
        // by the last words, wherever the sentence started
        let lastW = low[low.count - 1], prevW = low[low.count - 2]
        if Engine.questionEnds.contains(lastW) { return true }
        if Engine.questionTags.contains(lastW), !Engine.notTagAfter.contains(prevW) { return true }
        if Engine.questionTails.contains(prevW + " " + lastW) { return true }
        let trimmed = sent.trimmingCharacters(in: .whitespaces).lowercased()
        for tag in [", да", ", так", ", нет", ", правда", ", right", ", так ведь", ", чи не так"] where trimmed.hasSuffix(tag) { return true }
        // by the first words, only with a capital: the text we hold may start anywhere (after a click, a fix, an arrow),
        // and "где", "или" in the middle of a sentence ask nothing ("не понимаю где искать")
        guard let f = first.first, f.isLetter, f.isUppercase else { return false }
        if ["то", "-то", "нибудь", "-нибудь", "небудь"].contains(second) { return false } // "Почему то ..." is "почему-то"
        for (_, set) in Engine.questionHeads where set.contains(head) { return true }
        if Engine.cyrillic(head), second == "ли" { return true }
        return Engine.questionPairs.contains(head + " " + second)
    }

    /// "привет ," -> "привет,": a comma, ! or ? typed after a space that follows a word. Returns true when we typed it.
    func spaceBeforeMark(code: UInt16, flags: CGEventFlags) -> Bool {
        guard keys.count >= 2, keys[keys.count - 1].isSpace, let cur = Layouts.current() else { return false }
        let mark = cur.string(key: code, mods: Engine.mods(flags))
        guard [",", "!", "?"].contains(mark) else { return false }
        let before = text((keys.count - 2)..<(keys.count - 1))
        guard let c = before.last, c.isLetter else { return false }
        Typist.replace(deleting: 1, with: mark)
        keys.removeLast()
        keys.append(Key(code: code, mods: Engine.mods(flags), layoutID: cur.id))
        cycle = nil
        lastTypo = nil
        return true
    }
}
