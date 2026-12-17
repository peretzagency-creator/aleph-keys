import AppKit
import Carbon

/// One key the user pressed, remembered with the layout that was on at that moment.
struct Key {
    let code: UInt16
    let mods: UInt32
    var layoutID: String
    var isSpace: Bool { code == 49 }
}

/// Keeps the phrase typed since the last Enter, click or app switch,
/// and retypes its wrong-layout tail in another layout.
/// Nothing is stored on disk and nothing leaves the Mac.
final class Engine {
    private(set) var keys: [Key] = []
    private var layouts: [String: Layout] = [:]
    private var cycle: Cycle?
    var lastCyrillic = "uk"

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

    func ignore(_ w: String) {
        let l = w.lowercased()
        guard !l.isEmpty, !ignored.contains(l) else { return }
        ignored.insert(l)
        UserDefaults.standard.set(Array(ignored.sorted().suffix(2000)), forKey: "ignored")
    }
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
    struct Typo { let original: String; let fixed: String; let at: Date }
    private(set) var lastTypo: Typo?

    // MARK: typing

    func reset() {
        keys.removeAll()
        cycle = nil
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
            if flags.contains(.maskAlternate) { reset() } else if !keys.isEmpty { keys.removeLast() }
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
            if k.layoutID != lastID { dead = 0; lastID = k.layoutID }
            out += layout(k.layoutID)?.translate(key: k.code, mods: k.mods, dead: &dead) ?? ""
        }
        return out
    }

    /// What the same keys would have given on another layout.
    func text(_ range: Range<Int>, in l: Layout) -> String {
        var dead: UInt32 = 0
        return keys[range].map { l.translate(key: $0.code, mods: $0.mods, dead: &dead) }.joined()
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
            ignore(Engine.core(t.original))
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
    func autoPlan() -> (start: Int, target: Layout)? {
        guard let lastKey = keys.last, !lastKey.isSpace else { return nil }
        let words = words()
        guard let last = words.last, let src = layout(lastKey.layoutID), Layouts.languages.contains(src.lang) else { return nil }
        let word = text(last)
        let letters = word.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        guard letters >= 2, word.count <= 40 else { return nil }
        if word.rangeOfCharacter(from: CharacterSet.decimalDigits) != nil { return nil }
        if word.contains(where: { "@/\\_:#$%^&*=+<>|~".contains($0) }) && src.lang == "en" { return nil } // code, mail, links
        if keep(word) { return nil }
        if Engine.meant(word, lang: src.lang) {
            // a word of both languages ("ще" / "it") follows the phrase's other language: "make ще" -> "make it"
            let ws = self.words()
            guard ws.count >= 2, let prevLayout = layout(keys[ws[ws.count - 2].upperBound - 1].layoutID),
                  prevLayout.lang != src.lang, Layouts.languages.contains(prevLayout.lang) else { return nil }
            let prev = text(ws[ws.count - 2])
            let dst = text(last, in: prevLayout)
            guard Spell.hasLetters(prev), Spell.isWord(prev, lang: prevLayout.lang),
                  !Spell.isWord(text(ws[ws.count - 2], in: src), lang: src.lang),
                  dst != word, Spell.hasLetters(dst), Engine.plausible(source: word, target: dst, lang: prevLayout.lang),
                  Spell.isWord(dst, lang: prevLayout.lang), prevLayout.lang != "en" || KnownEnglish.has(dst),
                  !ignored.contains(dst.lowercased()) else { return nil }
            return (last.lowerBound, prevLayout)
        }

        var best: (score: Int, layout: Layout)? = nil
        for t in uniqueByLang(Layouts.enabled().filter { Layouts.languages.contains($0.lang) && $0.lang != src.lang }) {
            let dst = text(last, in: t)
            guard dst != word, Spell.hasLetters(dst), Engine.plausible(source: word, target: dst, lang: t.lang),
                  Spell.isWord(dst, lang: t.lang), t.lang != "en" || KnownEnglish.has(dst) else { continue }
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
        guard let b = best else { return nil }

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
        if letters.count <= 2 && !commonShort(String(letters), lang: lang) { return false }
        if letters.count <= 3 && source == source.uppercased() && source != source.lowercased() {
            return abbreviations[lang]?.contains(letters.lowercased()) ?? false
        }
        return true
    }
    static let abbreviations: [String: Set<String>] = [
        "en": ["seo", "crm", "erp", "api", "url", "ceo", "cto", "cfo", "coo", "php", "css", "js", "ui", "ux", "ai", "ok", "usa", "uk", "eu",
               "faq", "pdf", "pr", "hr", "it", "pm", "qa", "sql", "aws", "mvp", "kpi", "roi", "smm", "ppc", "cms", "llm", "ios", "mac", "vpn", "dns", "ssl"],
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
        noteFixed(word)
    }

    /// Record a space that we type ourselves (after an automatic fix), keeping the cycle alive.
    func appendSpace(layoutID: String) {
        keys.append(Key(code: 49, mods: 0, layoutID: layoutID))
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
                if langs.contains(where: { Spell.isWord(w, lang: $0) }) { found.insert(w) }
            }
            var pick = found.count == 1 ? found.first : nil
            if found.count > 1 { // several readings: the one the spell checker ranks first, if any
                for lang in langs { if let g = Engine.guesses(lower, lang: lang).first(where: { found.contains($0) }) { pick = g; break } }
            }
            guard let w = pick else { return nil }
            return (core.count + suffix.count, core + suffix, w + suffix)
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
                if cost <= limit, best == nil || cost < best!.cost { best = (cost, c) } // ties: the checker's order
            }
        }
        guard let c = best?.word else { return nil }
        return (core.count + suffix.count, core + suffix, c + suffix)
    }

    /// Wrong layout and a slip at once ("ghbdtm" -> "привет"): the word is nothing in its layout,
    /// and in another layout it is one slip (two in long words) away from a dictionary word.
    func comboPlan() -> (delete: Int, original: String, fixed: String, target: Layout)? {
        guard let lastKey = keys.last, !lastKey.isSpace, let src = layout(lastKey.layoutID),
              Layouts.languages.contains(src.lang), let last = words().last,
              keys[last].allSatisfy({ $0.layoutID == lastKey.layoutID }) else { return nil }
        let word = text(last)
        guard word.count == last.count, word.count >= 4, word.count <= 30,
              word.allSatisfy({ $0.isLetter }),
              !Spell.isWord(word, lang: src.lang), !keep(word) else { return nil }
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
        return list.filter { $0 != w && $0 == $0.lowercased() && $0.allSatisfy { $0.isLetter || "'ʼ’".contains($0) } }
    }

    /// Remember a typo fix (the space after it was typed by us), so double Shift can undo it.
    func noteTypo(original: String, fixed: String) {
        reset()
        lastTypo = Typo(original: original, fixed: fixed, at: Date())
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
