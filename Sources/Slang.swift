import Foundation

/// Words people really type that the system dictionaries lack (mostly swearing), per language:
/// Resources/slang_<lang>.txt in the app, plus the user's own list in
/// ~/Library/Application Support/Aleph Keys/words.txt (valid in every language).
/// Treated as real words: fixed from the wrong layout, never "corrected" into polite ones.
enum Slang {
    static let userFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Aleph Keys/words.txt")

    /// The app was called Rozkladka before 1.1: its list moves to the new folder once.
    static func migrateFromRozkladka() {
        let fm = FileManager.default
        let old = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Rozkladka")
        let oldFile = old.appendingPathComponent("words.txt")
        guard !fm.fileExists(atPath: userFile.path), fm.fileExists(atPath: oldFile.path) else { return }
        try? fm.createDirectory(at: userFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        if (try? fm.moveItem(at: oldFile, to: userFile)) != nil {
            if (try? fm.contentsOfDirectory(atPath: old.path))?.isEmpty == true { try? fm.removeItem(at: old) }
        }
    }

    static let words: [String: Set<String>] = {
        var out: [String: Set<String>] = [:]
        for lang in ["ru", "uk", "en"] {
            if let url = Bundle.main.url(forResource: "slang_\(lang)", withExtension: "txt") { out[lang] = read(url) }
        }
        return out
    }()

    private static var user: Set<String> = []
    private static var userStamp: Date? = nil

    static func read(_ url: URL, keepCase: Bool = false) -> Set<String> {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        var set = Set<String>()
        for line in text.split(whereSeparator: \.isNewline) where !line.hasPrefix("#") {
            for w in line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "," }) { set.insert(keepCase ? String(w) : w.lowercased()) }
        }
        return set
    }

    /// After the words window saved the file (two saves can share one modification second).
    static func reloadUser() { userStamp = .distantPast }

    /// The user's list, re-read when the file changes.
    static func userWords() -> Set<String> {
        let stamp = (try? FileManager.default.attributesOfItem(atPath: userFile.path)[.modificationDate]) as? Date
        if stamp != userStamp { userStamp = stamp; user = stamp == nil ? [] : read(userFile) }
        return user
    }

    static func list(_ lang: String) -> Set<String> { (words[lang] ?? []).union(userWords()) }

    static func has(_ w: String, lang: String) -> Bool {
        let l = w.lowercased()
        return (words[lang]?.contains(l) ?? false) || Names.has(l, lang: lang) || userWords().contains(l) || Profanity.has(l, lang: lang)
    }
}

/// Brands, products and business terms (1.1.8: "chanel" became "channel", "capex" "apex", "kfc" typed in a Russian
/// phrase "лас"): real words, left as typed and turned back from the wrong layout, but never offered as the correction
/// of another word ("chanal" is "channel"). Resources/names_en.txt, terms_en.txt, names_ru.txt, names_uk.txt.
enum Names {
    static let words: [String: Set<String>] = {
        var out: [String: Set<String>] = [:]
        for (lang, files) in ["en": ["names_en", "terms_en"], "ru": ["names_ru"], "uk": ["names_uk"]] {
            for f in files {
                if let url = Bundle.main.url(forResource: f, withExtension: "txt") { out[lang, default: []].formUnion(Slang.read(url)) }
            }
        }
        return out
    }()
    static func has(_ lower: String, lang: String) -> Bool { words[lang]?.contains(lower) ?? false }
    /// Terms with a sign or a digit in them: "m&a", "p&l", "b2b", "ga4".
    static let signed: Set<String> = (words["en"] ?? []).filter { w in w.contains { !$0.isLetter } && w.contains { $0.isLetter } }
}

/// Word lists for the languages the macOS spell checker cannot check (it accepts any Hebrew, Greek
/// or Arabic letters as a word): Resources/lex_<lang>.txt, most frequent first
/// (FrequencyWords by Hermit Dave, OpenSubtitles 2018, CC BY-SA 4.0).
/// Compared without accents and vowel marks, so «καλημερα» matches «καλημέρα».
enum Lexicon {
    static let languages: Set<String> = ["he", "el", "ar"]

    /// Words as written (with accents) and as compared, most frequent first.
    private static var ranked: [String: [(word: String, norm: String)]] = [:]
    private static var ranks: [String: [String: Int]] = [:]   // compared form -> rank

    static func covers(_ lang: String) -> Bool { languages.contains(lang) }

    static func list(_ lang: String) -> [(word: String, norm: String)] {
        if let l = ranked[lang] { return l }
        var out: [(String, String)] = []
        var rank: [String: Int] = [:]
        if let url = Bundle.main.url(forResource: "lex_\(lang)", withExtension: "txt"),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            for line in text.split(whereSeparator: \.isNewline) where !line.hasPrefix("#") {
                let w = String(line), n = normal(w, lang: lang)
                if !n.isEmpty, rank[n] == nil { rank[n] = out.count; out.append((w, n)) }
            }
        }
        ranked[lang] = out
        ranks[lang] = rank
        return out
    }

    /// Rank by frequency (0 = most frequent), nil when the word is not in the list.
    static func rank(_ w: String, lang: String) -> Int? {
        _ = list(lang)
        return ranks[lang]?[normal(w, lang: lang)]
    }

    static func has(_ w: String, lang: String) -> Bool { rank(w, lang: lang) != nil }

    /// Lower case, without accents and vowel marks; Greek final sigma, Hebrew final letters
    /// and Arabic alef forms as their plain letters.
    static func normal(_ w: String, lang: String) -> String {
        var s = w.lowercased()
        switch lang {
        case "el":
            s = s.decomposedStringWithCanonicalMapping.unicodeScalars
                .filter { !(0x300...0x36F).contains($0.value) }.map(String.init).joined()
            s = s.replacingOccurrences(of: "ς", with: "σ")
        case "ar":
            s = String(String.UnicodeScalarView(s.unicodeScalars.filter { !(0x64B...0x652).contains($0.value) && $0.value != 0x640 }))
            for a in ["أ", "إ", "آ", "ٱ"] { s = s.replacingOccurrences(of: a, with: "ا") }
            s = s.replacingOccurrences(of: "ى", with: "ي")
        case "he":
            s = String(String.UnicodeScalarView(s.unicodeScalars.filter { !(0x591...0x5C7).contains($0.value) }))
            for (f, p) in [("ך", "כ"), ("ם", "מ"), ("ן", "נ"), ("ף", "פ"), ("ץ", "צ")] { s = s.replacingOccurrences(of: f, with: p) }
        default: break
        }
        return s
    }

    /// The letters as keys type them: Arabic without vowel marks, Greek without accents.
    static func keyForm(_ w: String, lang: String) -> String {
        switch lang {
        case "el":
            return w.decomposedStringWithCanonicalMapping.unicodeScalars
                .filter { !(0x300...0x36F).contains($0.value) }.map(String.init).joined().precomposedStringWithCanonicalMapping
        case "ar":
            return String(String.UnicodeScalarView(w.unicodeScalars.filter { !(0x64B...0x652).contains($0.value) && $0.value != 0x640 }))
        case "he":
            return String(String.UnicodeScalarView(w.unicodeScalars.filter { !(0x591...0x5C7).contains($0.value) }))
        default: return w
        }
    }

    /// Words of the list close to `w`, as written: nearest first, then the same length, then the most frequent.
    static func near(_ w: String, lang: String, limit: Int = 2) -> [String] {
        let n = normal(w, lang: lang)
        var found: [(word: String, d: Int, len: Int, rank: Int)] = []
        for (i, e) in list(lang).enumerated() where abs(e.norm.count - n.count) <= limit && e.norm != n {
            let d = Engine.distance(n, e.norm)
            if d <= limit { found.append((e.word, d, abs(e.norm.count - n.count), i)) }
        }
        return found.sorted { ($0.d, $0.len, $0.rank) < ($1.d, $1.len, $1.rank) }.prefix(30)
            .map { lang == "el" ? $0.word : keyForm($0.word, lang: lang) }
    }
}

/// Working jargon (IT, design, marketing) the system dictionaries lack: Resources/jargon_<lang>.txt holds stems;
/// a stem alone or with a usual ending is a real word ("футер", "футера", "футере", "футером"), never a typo.
enum Jargon {
    static let stems: [String: Set<String>] = {
        var out: [String: Set<String>] = [:]
        for lang in ["ru", "uk"] {
            if let url = Bundle.main.url(forResource: "jargon_\(lang)", withExtension: "txt") { out[lang] = Slang.read(url) }
        }
        return out
    }()
    /// Usual endings of Russian and Ukrainian nouns, adjectives and verbs (short stems take only noun endings).
    static let endings: [String] = ["", "а", "я", "у", "ю", "е", "ы", "и", "і", "ї", "о", "ом", "ем", "ам", "ям", "ах", "ях", "ами", "ями",
        "ов", "ев", "ів", "ей", "ой", "ою", "ею", "ий", "ый", "ая", "ое", "ые", "ие", "ую", "ого", "ому", "ых", "их", "ым", "им", "ими",
        "ыми", "ь", "ьте", "ить", "ити", "ишь", "ит", "ят", "ать", "ати", "ал", "ала", "али", "ало", "ил", "ила", "или", "ило",
        "ну", "нул", "нула", "нули", "нуть", "нути", "ни", "ните", "ти", "ться", "тись", "ся", "сь", "ка", "ки", "ку", "ке", "кой", "ков",
        "ер", "еры", "ера", "ере", "ером", "ов", "ові", "ою", "ах", "ці", "ки", "ок", "ка", "ки"]
    static let nounEndings: Set<String> = ["", "а", "у", "е", "ы", "и", "і", "ом", "ов", "ів", "ам", "ах", "ами", "ой", "ою", "ові"]

    static func has(_ w: String, lang: String) -> Bool {
        guard let set = stems[lang == "en" ? "" : lang], !set.isEmpty else { return false }
        let l = w.lowercased().replacingOccurrences(of: "ʼ", with: "'").replacingOccurrences(of: "’", with: "'")
        for e in endings where l.count > e.count && l.hasSuffix(e) {
            let stem = String(l.dropLast(e.count))
            guard set.contains(stem) else { continue }
            if stem.count <= 3 && !nounEndings.contains(e) { continue }
            return true
        }
        return false
    }
}

/// Russian and Ukrainian forms the spell checker does not know though it knows the word: the same noun in
/// another case or number ("логотипы" from "логотип", "пагинации" from "пагинация"). Only real case pairs of one
/// declension, so a typo never passes as a form ("послое" is not "посл|е").
enum Morph {
    /// dictionary form ending -> endings of its other forms
    static let paradigms: [String: [(String, [String])]] = [
        "ru": [("", ["а", "у", "е", "ом", "ы", "и", "ов", "ам", "ами", "ах", "ей"]),
               ("а", ["ы", "и", "у", "е", "ой", "ою", "ам", "ами", "ах"]),
               ("я", ["и", "ю", "е", "ей", "ям", "ями", "ях"]),
               ("ия", ["ии", "ию", "ией", "ий", "иям", "иями", "иях"]),
               ("о", ["а", "у", "е", "ом", "ам", "ами", "ах"]),
               ("ь", ["и", "ю", "ем", "ей", "ям", "ями", "ях"])],
        "uk": [("", ["а", "у", "і", "ом", "и", "ів", "ам", "ами", "ах", "ові"]),
               ("а", ["и", "і", "у", "ою", "ам", "ами", "ах"]),
               ("я", ["і", "ю", "ею", "ям", "ями", "ях"]),
               ("ія", ["ії", "ію", "ією", "ій", "іям", "іями", "іях"]),
               ("о", ["а", "у", "і", "ом", "ам", "ами", "ах"]),
               ("ь", ["і", "ю", "ем", "ів", "ям", "ями", "ях", "я"])],
    ]
    static func has(_ w: String, lang: String, isWord: (String) -> Bool) -> Bool {
        guard let list = paradigms[lang] else { return false }
        let l = w.lowercased()
        guard l.count >= 5 else { return false }
        for (base, forms) in list {
            for e in forms where l.hasSuffix(e) {
                let stem = String(l.dropLast(e.count))
                guard stem.count >= 5 else { continue }
                // Russian spelling: "и" after г к х ж ш ч щ, "ы" after the other consonants ("дизайны", never "дизайни")
                if lang == "ru", base.isEmpty || base == "а", let last = stem.last {
                    let soft = "гкхжшчщ".contains(last)
                    if e.hasPrefix("ы") && soft { continue }
                    if e == "и" && !soft { continue }
                }
                // no ending at all only after a consonant ("логотип|ы"), else a doubled letter would pass ("дякую|ю")
                if base.isEmpty, let last = stem.last, "аеёиоуыэюяіїєьй'".contains(last) { continue }
                // the checker also passes stray stems ("котор", "прош"): a short dictionary form needs a second
                // form of the same word in the dictionary too ("логотип" is long enough; "сейчас|и" fails)
                guard isWord(stem + base) else { continue }
                if (stem + base).count >= 7 { return true }
                if forms.contains(where: { $0 != e && isWord(stem + $0) }) { return true }
            }
        }
        return false
    }
}

/// English words macOS itself offers as completions (Resources/known_en.txt). The English checker passes some
/// strings no one would type ("dfubyftbtq"): whatever the app turns a word INTO must also be on this list.
/// Never used to decide that a typed English word is wrong.
enum KnownEnglish {
    static let words: Set<String> = {
        guard let url = Bundle.main.url(forResource: "known_en", withExtension: "txt") else { return [] }
        return Slang.read(url)
    }()
    static func has(_ w: String) -> Bool {
        let l = w.lowercased().trimmingCharacters(in: CharacterSet.letters.union(CharacterSet(charactersIn: "'’")).inverted)
            .replacingOccurrences(of: "’", with: "'")
        if words.isEmpty || words.contains(l) || Slang.has(l, lang: "en") || Engine.abbreviations["en"]?.contains(l) == true { return true }
        // long words are often missing from the list ("intentionally"); they still begin like a known word
        return l.count >= 7 && prefixes.contains(String(l.prefix(5)))
    }
    static let prefixes: Set<String> = Set(words.filter { $0.count >= 5 }.map { String($0.prefix(5)) })
}

/// Russian and Ukrainian words of up to four letters macOS offers as completions (Resources/short_<lang>.txt).
/// The checker passes many short letter strings ("ище", "рун"): a short typed word counts as meant only if it is here.
enum KnownShort {
    static let words: [String: Set<String>] = {
        var out: [String: Set<String>] = [:]
        for lang in ["ru", "uk"] {
            if let url = Bundle.main.url(forResource: "short_\(lang)", withExtension: "txt") { out[lang] = Slang.read(url) }
        }
        return out
    }()
}

/// Swearing is word-building: any prefix and ending on a few roots ("заебал", "распиздяй", "нихуя", "охуенно",
/// "motherfucking"). Patterns by root, anchored so ordinary words never match ("себе", "небо", "мудрый",
/// "мандарин", "хулиган"). A match is a real word: fixed from the wrong layout, never "corrected" into a polite one.
enum Profanity {
    static let cyr = "(?:а|за|на|вы|по|при|раз|рас|от|об|обо|у|до|пере|недо|под|подъ|съ|с|из|изъ|въ|вз|о|про|разъ|объ|ни|не|ох|о|в|долбо|нах|пох|дох)?"
    static let patterns: [String] = [
        "^\\(cyr)ху[йеёяюиі][а-яёіїєґ'ʼ]*$",
        "^[а-яёіїєґ]*пи[зс]д[а-яёіїєґ'ʼ]*$",
        "^[а-яёіїєґ]*пизж[а-яёіїєґ]*$",
        "^\\(cyr)ъ?(?:е|ё|йо|ї|є)б(?:а|у|ну|нут|ош|ок|ук|уч|ись|ёт|ет|ут|ыв|ів|ля|ло|ли|ан|ен|ал|лан|ист|ырь|ец|ці|ти|еш|ешь|ёш|ёшь|ня|ни|ник)[а-яёіїєґ'ʼ]*$",
        "^(?:долбо|у|за|до|на|вы|съ|раз|по|отъ|подъ|изъ)ъ?(?:е|ё|ї)б$",
        "^бля[а-яёіїєґ]*$",
        "^муд(?:ак|ил|оз|ач|ень|о[хбд]|е[нх]|ня|ят)[а-яёіїєґ]*$",
        "^[а-яёіїєґ]*залуп[а-яёіїєґ]*$",
        "^манд(?:а|у|ой|е|ы|ав|ят|ец|юк|ус)[а-яёіїєґ]*$",
        "^шлюх[а-яёіїєґ]*$", "^шалав[а-яёіїєґ]*$", "^гандон[а-яёіїєґ]*$", "^гондон[а-яёіїєґ]*$",
        "^пид(?:о|а|е)?р(?:а|ас|ок|ил|ар|ор|ск|ю|у|ы|е|и)?[а-яёіїєґ]*$",
        "^(?:за|по|на|об|вы|от)?сра(?:ть|л|ла|ли|ний|на|не|ка|ки|ку|кой|ці|нь|чк)[а-яёіїєґ]*$",
        "^(?:за|об|у)?срал[а-яёіїєґ]*$", "^засран[а-яёіїєґ]*$", "^усер[а-яёіїєґ]*$",
        "^(?:за|по|от|на|вы)?дроч[а-яёіїєґ]*$", "^хуйл[а-яёіїєґ]*$", "^курв[а-яёіїєґ]*$", "^сучар[а-яёіїєґ]*$", "^сучк[а-яёіїєґ]*$",
        "^(?:на|по|ни|до|за)?хер[а-яё]*$", "^говн[а-яёіїєґ]*$", "^гівн[а-яёіїєґ]*$", "^жоп[а-яёіїєґ]*$", "^дуп[аиуоіею]$",
        "^(?:mother|motha|clus|cluster)?f[u*]ck[a-z']*$", "^[a-z]*shit[a-z']*$", "^bitch[a-z']*$", "^cunt[a-z']*$",
        "^(?:dumb|smart|jack)?ass(?:hole|holes|hat|wipe)?$", "^dick(?:head|heads|s)?$", "^cock(?:sucker|suckers)?$",
        "^bastard[s]?$", "^wtf$", "^stfu$", "^bullshit[a-z]*$", "^piss(?:ed|ing)?(?: off)?$", "^twat[s]?$", "^wank[a-z]*$", "^bollocks$",
    ]
    static let regexes: [NSRegularExpression] = patterns.compactMap {
        try? NSRegularExpression(pattern: $0.replacingOccurrences(of: "\\(cyr)", with: cyr), options: [.caseInsensitive])
    }
    static func has(_ w: String, lang: String) -> Bool {
        let l = w.lowercased()
        guard l.count >= 3 else { return false }
        // the letters only one of the two languages has decide which one it is ("охуенный" is Russian)
        if lang == "ru" && l.range(of: "[іїєґ]", options: .regularExpression) != nil { return false }
        if lang == "uk" && l.range(of: "[ыэъё]", options: .regularExpression) != nil { return false }
        if lang == "en" && l.range(of: "[a-z]", options: .regularExpression) == nil { return false }
        let r = NSRange(location: 0, length: (l as NSString).length)
        return regexes.contains { $0.firstMatch(in: l, range: r) != nil }
    }
}

/// Words people borrow from English and write in Cyrillic ("таска", "фейл", "засетапить", "рилсы", "ишью"): the dictionaries
/// lack most of them, and one slip away there is often a real word ("тачка", "файл", "заступить", "рисы"), so the typo fix
/// used to "correct" them (owner, 2026-12-19: "исправляет часто англицизмы"). A word whose root, read the ways Russian and
/// Ukrainian spell English sounds, is a known English word is left as typed.
enum Anglicism {
    /// Cyrillic letters (and letter pairs) -> English spellings, each with a price: the plain reading costs 0.
    static let table: [String: [(String, Int)]] = [
        "дж": [("j", 0), ("g", 0), ("dg", 1)],
        "ай": [("i", 0), ("y", 1), ("igh", 0), ("ai", 1), ("ie", 1)],
        "ей": [("a", 0), ("ai", 0), ("ay", 0), ("ei", 1), ("ey", 1)],
        "эй": [("a", 0), ("ai", 1), ("ay", 0)],
        "ой": [("oy", 0), ("oi", 0)],
        "оу": [("o", 0), ("ow", 0), ("ou", 1), ("oa", 1)],
        "ау": [("ow", 0), ("ou", 0), ("au", 1)],
        "кс": [("x", 0), ("ks", 0), ("cks", 1), ("cs", 1)],
        "кв": [("qu", 0)],
        "ью": [("ue", 0), ("ew", 0), ("u", 1)],
        "а": [("a", 0), ("u", 1), ("o", 1), ("e", 1)],
        "б": [("b", 0), ("bb", 1)],
        "в": [("v", 0), ("w", 0)],
        "г": [("g", 0), ("h", 1), ("gg", 1)],
        "ґ": [("g", 0)],
        "д": [("d", 0), ("dd", 1)],
        "е": [("e", 0), ("a", 1), ("i", 1), ("ea", 1)],
        "ё": [("o", 0), ("yo", 1)],
        "є": [("ye", 0), ("e", 1)],
        "ж": [("g", 1), ("j", 1), ("s", 1), ("zh", 1)],
        "з": [("z", 0), ("s", 1)],
        "и": [("i", 0), ("ee", 1), ("ea", 1), ("e", 1), ("y", 1)],
        "і": [("i", 0), ("ee", 1), ("ea", 1), ("e", 1), ("y", 1)],
        "ї": [("yi", 0)],
        "й": [("y", 0), ("i", 1)],
        "к": [("k", 0), ("c", 0), ("ck", 0), ("q", 1)],
        "л": [("l", 0), ("ll", 0)],
        "м": [("m", 0), ("mm", 1)],
        "н": [("n", 0), ("nn", 1)],
        "о": [("o", 0), ("a", 1), ("au", 1), ("aw", 1), ("oo", 1)],
        "п": [("p", 0), ("pp", 1)],
        "р": [("r", 0), ("rr", 1)],
        "с": [("s", 0), ("c", 0), ("ss", 0), ("th", 1), ("ce", 1)],
        "т": [("t", 0), ("tt", 1), ("th", 1)],
        "у": [("u", 0), ("oo", 1), ("ou", 1), ("o", 1)],
        "ф": [("f", 0), ("ph", 1), ("ff", 1)],
        "х": [("h", 0), ("kh", 1)],
        "ц": [("ts", 0), ("c", 1), ("z", 1)],
        "ч": [("ch", 0), ("tch", 1)],
        "ш": [("sh", 0), ("ss", 1)],
        "щ": [("sch", 1)],
        "ъ": [("", 0)], "ь": [("", 0)], "'": [("", 0)],
        "э": [("e", 0), ("a", 0)],
        "ю": [("u", 0), ("yu", 0), ("ew", 1), ("ue", 1)],
        "я": [("ya", 0), ("a", 1)],
    ]
    static let budget = 2

    /// The English list sorted, for prefix lookups while a reading is built.
    /// English words Russian and Ukrainian speakers really borrow (Resources/loans_en.txt). The whole English list
    /// read too much into typos ("соброать" as "cobra", "оуенка" as "oink").
    static let sorted: [String] = {
        guard let url = Bundle.main.url(forResource: "loans_en", withExtension: "txt") else { return [] }
        return Slang.read(url).filter { $0.count >= 3 }.sorted()
    }()
    static func hasPrefix(_ p: String) -> Bool {
        var lo = 0, hi = sorted.count
        while lo < hi { let mid = (lo + hi) / 2; if sorted[mid] < p { lo = mid + 1 } else { hi = mid } }
        return lo < sorted.count && sorted[lo].hasPrefix(p)
    }
    static let words = Set(sorted)
    static var lastMatch = ""

    /// Some reading of the Cyrillic root is an English word of four letters or more (a silent "e" or a plural "s" allowed).
    static func english(_ root: String) -> Bool {
        let a = Array(root)
        var found = false
        // four letters take one step off the plain reading ("рилс" -> "reels"), longer roots two
        let budget = a.count >= 5 ? Anglicism.budget : 1
        func walk(_ i: Int, _ s: String, _ cost: Int) {
            if found { return }
            if i == a.count {
                // a silent "e" costs one ("вайб" -> "vibe", "скоуп" -> "scope")
                if s.count >= 4 && words.contains(s) { found = true; lastMatch = root + "=" + s; return }
                if cost < budget && s.count >= 3 && !"aeiouy".contains(s.last!) && words.contains(s + "e") { found = true; lastMatch = root + "=" + s + "e"; return }
                return
            }
            var keys: [String] = []
            if i + 1 < a.count { keys.append(String(a[i...i + 1])) }
            keys.append(String(a[i]))
            for k in keys {
                // a soft sign reads only at the end of the root ("тоько", "бьыть" are typos, not English)
                if k == "ь" || k == "ъ" || k == "'", i != a.count - 1 || i == 0 || "аеёиоуыэюяіїє".contains(a[i - 1]) { continue }
                guard let opts = table[k] else { continue }
                for (o, c) in opts where cost + c <= budget {
                    let n = s + o
                    if !n.isEmpty && !hasPrefix(n) { continue }
                    walk(i + k.count, n, cost + c)
                    if found { return }
                }
            }
        }
        walk(0, "", 0)
        return found
    }

    static let prefixes = ["", "за", "по", "про", "пере", "рас", "раз", "роз", "на", "вы", "ви", "от", "від", "при",
                           "под", "під", "до", "об", "из", "недо", "вз"]
    static let endings: [String] = Array(Set(Jargon.endings + ["нуть", "нул", "нула", "нули", "нуло", "нешь", "нет", "нем", "нете", "нут",
        "ни", "ните", "нути", "нув", "ить", "ил", "ила", "или", "ило", "ишь", "ит", "им", "ите", "ят", "ать", "ал", "ала", "али", "ало",
        "аю", "ает", "ают", "аешь", "ем", "ешь", "ет", "ете", "ют", "ут", "ться", "тся", "ировать", "ировал", "ировала", "ирую",
        "ирует", "ишка", "чик", "щик", "ер", "ати", "ити", "ують", "ує", "ую", "ять", "ний", "ная", "ное", "ные", "ный", "ова",
        "овать", "ую", "ну", "ов", "ів", "ові", "ы", "і", "с", "сы", "си", "ов", "ах", "ити", "ила", "ять"])).sorted { $0.count > $1.count }

    private static var cache: [String: Bool] = [:]
    /// A Cyrillic word whose root reads as an English word.
    static func looks(_ w: String) -> Bool {
        let l = w.lowercased().replacingOccurrences(of: "ʼ", with: "'").replacingOccurrences(of: "’", with: "'")
        guard l.count >= 3, l.unicodeScalars.allSatisfy({ (0x400...0x4FF).contains($0.value) || $0 == "'" }) else { return false }
        if let c = cache[l] { return c }
        var hit = false
        outer: for p in prefixes where l.hasPrefix(p) {
            let rest = String(l.dropFirst(p.count))
            // a prefix comes off only together with an ending ("засетапить"), never alone ("сейас" is not "s" + "ayes")
            for e in endings where rest.count - e.count >= 4 && rest.hasSuffix(e) && (p.isEmpty || !e.isEmpty) {
                var root = String(rest.dropLast(e.count))
                if english(root) { hit = true; break outer }
                // a doubled last letter before the ending ("пулл", "аппка" -> "апп")
                if root.count >= 5, let last = root.last, root.dropLast().last == last {
                    root.removeLast()
                    if english(root) { hit = true; break outer }
                }
            }
        }
        if cache.count > 3000 { cache.removeAll() }
        cache[l] = hit
        return hit
    }
}
