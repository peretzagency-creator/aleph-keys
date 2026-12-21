import AppKit
import Carbon
import ServiceManagement

// MARK: self test: "Aleph Keys" --selftest com.apple.keylayout.ABC "ghbdtn rfr ltkf"

let args = CommandLine.arguments
// batch check (tuning the rules on real typos): "Aleph Keys" --batch words.txt -> word, then what auto / typo / combo would do
if args.count >= 3, args[1] == "--batch" {
    _ = NSApplication.shared
    let engine = Engine()
    engine.refreshLayouts()
    let words = (try? String(contentsOfFile: args[2], encoding: .utf8))?.split(separator: "\n").map(String.init) ?? []
    for w in words {
        let lay = args.count >= 4 ? args[3] : w.range(of: "[іїєґ']", options: .regularExpression) != nil ? "com.apple.keylayout.Ukrainian-PC"
            : (w.unicodeScalars.contains { (0x400...0x4FF).contains($0.value) } ? "com.apple.keylayout.Russian" : "com.apple.keylayout.ABC")
        engine.reset()
        guard engine.simulate(w, on: lay, append: false) else { print("\(w)\t-\t-\t-"); continue }
        var a = "-", t = "-", c = "-"
        if let p = engine.autoPlan() { a = "\(p.target.mark):" + engine.text(p.start..<engine.keys.count, in: p.target) }
        if let p = engine.typoPlan() { t = p.fixed }
        if a == "-", t == "-", let p = engine.comboPlan() { c = "\(p.target.mark):" + p.fixed }
        print("\(w)\t\(a)\t\(t)\t\(c)")
    }
    exit(0)
}
if args.count >= 2, args[1] == "--selftest" {
    _ = NSApplication.shared
    let engine = Engine()
    engine.refreshLayouts()
    print("layouts:", Layouts.enabled().map { "\($0.id) [\($0.lang)]" }.joined(separator: ", "))
    var i = 2
    while i + 1 < args.count {
        let layoutID = args[i]
        var typed = args[i + 1]
        i += 2
        let append = typed.hasPrefix("+") // "+ text": continue the phrase on another layout
        if append { typed.removeFirst() }
        // "com.apple.keylayout.Hebrew>com.apple.keylayout.ABC": the keys of a Hebrew word, pressed on ABC
        let parts = layoutID.split(separator: ">").map(String.init)
        if parts.count == 2 {
            guard engine.simulate(typed, on: parts[0], append: append) else { print("cannot type «\(typed)» on \(parts[0])"); continue }
            engine.relabel(to: parts[1])
            print("  («\(typed)» pressed on \(parts[1]): «\(engine.text(0..<engine.keys.count))»)")
        } else if !engine.simulate(typed, on: layoutID, append: append) {
            print("cannot type «\(typed)» on \(layoutID)"); continue
        }
        if let a = engine.autoPlan() {
            print("  auto after space: «\(engine.text(a.start..<engine.keys.count))» -> \(a.target.mark) «\(engine.text(a.start..<engine.keys.count, in: a.target))»")
        } else {
            print("  auto after space: leave as is")
        }
        if let t = engine.typoPlan() { print("  typo: «\(t.original)» -> «\(t.fixed)»") }
        else if engine.autoPlan() == nil, let c = engine.comboPlan() { print("  layout + typo: «\(c.original)» -> \(c.target.mark) «\(c.fixed)»") }
        if let p = engine.plan() {
            print("«\(typed)» -> \(p.target.mark): «\(p.after)» (retyped: «\(p.before)»)")
        } else {
            print("«\(typed)» -> no fix")
        }
    }
    exit(0)
}

// MARK: typing test without the keyboard: "Aleph Keys" --type com.apple.keylayout.ABC "yjnfhbpfwbz rfr " ["more" ...]
// The keys of the text are found on the given layout and "pressed" one by one through the same code as real typing;
// the screen is a string, the layout switches only inside the test. Each further argument is a new phrase.

if args.count >= 4, args[1] == "--type" {
    _ = NSApplication.shared
    let app = App()
    app.engine.refreshLayouts()
    guard let start = Layouts.enabled().first(where: { $0.id == args[2] }) else { print("no layout \(args[2])"); exit(1) }
    func keysOf(_ l: Layout) -> [Character: (UInt16, UInt32)] {
        var map: [Character: (UInt16, UInt32)] = [:]
        for mods: UInt32 in [0, 2] {
            for code: UInt16 in 0..<128 {
                let s = l.string(key: code, mods: mods)
                if s.count == 1, let c = s.first, map[c] == nil { map[c] = (code, mods) }
            }
        }
        return map
    }
    // in a phrase: ① ② ③ = the person switches to English, Russian, Ukrainian by hand; ⌫ = Backspace
    let hand: [Character: String] = ["①": "en", "②": "ru", "③": "uk"]
    for phrase in args[3...] {
        var map = keysOf(start)
        Typist.dry = ""
        Layouts.forced = start
        app.engine.reset()
        app.engine.forgetForTest()
        app.engine.forgetPhrase()
        for ch in phrase {
            if let to = hand[ch], let l = Layouts.enabled().first(where: { $0.lang == to }) { Layouts.forced = l; map = keysOf(l); continue }
            if ch == "⌫" {
                let ev = CGEvent(keyboardEventSource: nil, virtualKey: 51, keyDown: true)!
                ev.flags = []
                if !app.handle(type: .keyDown, event: ev), !Typist.dry!.isEmpty { Typist.dry!.removeLast() }
                continue
            }
            let (code, mods): (UInt16, UInt32) = ch == " " ? (49, 0) : (ch == "\n" ? (36, 0) : (ch == "↵" ? (36, 2) : (map[ch] ?? (0xFFFF, 0))))
            if code == 0xFFFF { print("cannot type «\(ch)»"); continue }
            let ev = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)!
            ev.flags = mods & 2 != 0 ? .maskShift : []
            if !app.handle(type: .keyDown, event: ev) {
                // the key reaches the app: it shows what the current layout gives
                if code == 49 { Typist.dry! += " " } else if code == 36 { Typist.dry! += "\n"; } else {
                    Typist.dry! += Layouts.current()!.string(key: code, mods: mods)
                }
            }
        }
        print("«\(phrase.replacingOccurrences(of: "\n", with: "⏎"))» -> «\(Typist.dry!.replacingOccurrences(of: "\n", with: "⏎"))»")
    }
    exit(0)
}

// MARK: diagnostics: states only, never what was typed (~/Library/Logs/Aleph Keys.log)

enum Diag {
    static let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Aleph Keys.log")
    static var keys = 0
    static func log(_ s: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(s)\n"
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close() }
        else { try? line.data(using: .utf8)!.write(to: url) }
    }
}

// MARK: typo candidates of a word list: "Aleph Keys" --near he שלמו

if args.count >= 4, args[1] == "--guess" {
    _ = NSApplication.shared
    print(Engine.guesses(args[3], lang: args[2]).joined(separator: " | "))
    exit(0)
}
// which words read as English: "Aleph Keys" --angl таска фейл превет
if args.count >= 3, args[1] == "--angl" {
    _ = NSApplication.shared
    for w in args[2...] { print(w, Anglicism.looks(w) ? "english " + Anglicism.lastMatch : "-", Spell.isWord(w, lang: "ru") ? "ru-word" : "-", Spell.plain(w, lang: "ru") ? "plain" : "-", Engine.meant(w, lang: "ru") ? "meant" : "-") }
    exit(0)
}
if args.count >= 4, args[1] == "--rank" {
    _ = NSApplication.shared
    for w in args[3...] {
        let p = String(w.prefix(2))
        let list = NSSpellChecker.shared.completions(forPartialWordRange: NSRange(location: 0, length: (p as NSString).length), in: p, language: args[2], inSpellDocumentWithTag: 0) ?? []
        print(w, list.firstIndex(of: w).map(String.init) ?? "-", list.count)
    }
    exit(0)
}
if args.count >= 3, args[1] == "--ngram" {
    _ = NSApplication.shared
    for w in args[2...] { print(w, String(format: "%.2f", Ngram.score(w, lang: "ru")), Ngram.rare(w, lang: "ru", atMost: 5), Ngram.wordlike(w, lang: "ru")) }
    exit(0)
}
if args.count >= 4, args[1] == "--near" {
    _ = NSApplication.shared
    print(Lexicon.near(args[3], lang: args[2]).prefix(10).joined(separator: " "))
    exit(0)
}

// MARK: launch at login from the command line: "Aleph Keys" --login on|off|status

if args.count >= 2, args[1] == "--login" {
    do {
        switch args.count > 2 ? args[2] : "status" {
        case "on": try LoginItem.set(true)
        case "off": try LoginItem.set(false)
        default: break
        }
    } catch { print("error: \(error.localizedDescription)") }
    print("login item:", LoginItem.isOn ? "on" : "off")
    exit(0)
}

// MARK: picture of the words window (design check, product page): "Aleph Keys" --snapshot-words out.png [light|dark] [tab] [query]
// ALEPH_LANG=en forces the interface language, ALEPH_DEMO_WORDS="a,b,c" shows sample words instead of the real list.

if args.count >= 3, args[1] == "--snapshot-words" {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    if args.count > 3, args[3] == "dark" { app.appearance = NSAppearance(named: .darkAqua) }
    else { app.appearance = NSAppearance(named: .aqua) }
    WordsWindow.shared.show()
    WordsWindow.shared.snapshot(to: URL(fileURLWithPath: args[2]), tab: args.count > 4 ? Int(args[4]) ?? 0 : 0,
                                query: args.count > 5 ? args[5] : "")
    exit(0)
}

// MARK: app

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let engine = Engine()
    var item: NSStatusItem!
    var tap: CFMachPort?
    var paused = false
    var lastShiftUp: TimeInterval = 0
    var shiftClean = false
    var permissionTimer: Timer?
    let permItem = NSMenuItem(title: "", action: #selector(openPermissions), keyEquivalent: "")
    let pauseItem = NSMenuItem(title: L10n.t("menu.pause"), action: #selector(togglePause), keyEquivalent: "")
    let loginItem = NSMenuItem(title: L10n.t("menu.login"), action: #selector(toggleLogin), keyEquivalent: "")
    let autoItem = NSMenuItem(title: L10n.t("menu.auto"), action: #selector(toggleAuto), keyEquivalent: "")
    let typoItem = NSMenuItem(title: L10n.t("menu.typos"), action: #selector(toggleTypos), keyEquivalent: "")
    let punctItem = NSMenuItem(title: L10n.t("menu.punct"), action: #selector(togglePunct), keyEquivalent: "")
    var punct: Bool {
        get { ProcessInfo.processInfo.environment["ALEPH_PUNCT"] == "0" ? false : defaults.object(forKey: "punct") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "punct") }
    }
    var typos: Bool {
        get { defaults.object(forKey: "typos") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "typos") }
    }
    let appItem = NSMenuItem(title: "", action: #selector(toggleApp), keyEquivalent: "")
    let defaults = UserDefaults.standard
    var frontApp: (id: String, name: String)? = nil
    var auto: Bool {
        get { defaults.object(forKey: "auto") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "auto") }
    }
    /// Apps where the automatic fix is off (bundle ids). Terminals by default: commands are not words.
    var excluded: Set<String> {
        get { Set(defaults.stringArray(forKey: "excluded") ?? ["com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable"]) }
        set { defaults.set(Array(newValue).sorted(), forKey: "excluded") }
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        Slang.migrateFromRozkladka()
        engine.forgetKnownNames()
        LoginItem.refresh()
        engine.refreshLayouts()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold)
        buildMenu()
        updateTitle()

        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(layoutChanged),
            name: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(layoutsListChanged),
            name: NSNotification.Name(kTISNotifyEnabledKeyboardInputSourcesChanged as String), object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appSwitched(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)

        if let a = NSWorkspace.shared.frontmostApplication, let id = a.bundleIdentifier { frontApp = (id, a.localizedName ?? id) }
        startTap(askIfMissing: true)
    }

    // MARK: menu

    func buildMenu() {
        let m = NSMenu()
        m.delegate = self
        autoItem.target = self
        m.addItem(autoItem)
        typoItem.target = self
        m.addItem(typoItem)
        punctItem.target = self
        m.addItem(punctItem)
        appItem.target = self
        m.addItem(appItem)
        let wordsItem = NSMenuItem(title: L10n.t("menu.words"), action: #selector(openWords), keyEquivalent: "")
        wordsItem.target = self
        m.addItem(wordsItem)
        m.addItem(.separator())
        let fix = NSMenuItem(title: L10n.t("menu.fix"), action: nil, keyEquivalent: "")
        fix.isEnabled = false
        m.addItem(fix)
        let hint = NSMenuItem(title: L10n.t("menu.undo"), action: nil, keyEquivalent: "")
        hint.isEnabled = false
        m.addItem(hint)
        m.addItem(.separator())
        permItem.target = self
        m.addItem(permItem)
        pauseItem.target = self
        m.addItem(pauseItem)
        loginItem.target = self
        m.addItem(loginItem)
        m.addItem(.separator())
        let about = NSMenuItem(title: L10n.t("menu.privacy"), action: nil, keyEquivalent: "")
        about.isEnabled = false
        m.addItem(about)
        let quit = NSMenuItem(title: L10n.t("menu.quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        m.addItem(quit)
        item.menu = m
    }

    func menuWillOpen(_ menu: NSMenu) {
        let ok = tap != nil
        permItem.title = ok ? L10n.t("perm.ok") : L10n.t("perm.need")
        permItem.isEnabled = !ok
        pauseItem.state = paused ? .on : .off
        autoItem.state = auto ? .on : .off
        typoItem.state = typos ? .on : .off
        typoItem.isEnabled = auto
        punctItem.state = punct ? .on : .off
        punctItem.isEnabled = auto
        if let f = frontApp {
            appItem.title = L10n.f("menu.app", f.name)
            appItem.state = excluded.contains(f.id) ? .off : .on
            appItem.isHidden = false
            appItem.isEnabled = auto
        } else {
            appItem.isHidden = true
        }
        loginItem.state = LoginItem.isOn ? .on : .off
    }

    @objc func togglePause() {
        paused.toggle()
        engine.reset()
        updateTitle()
    }

    @objc func toggleAuto() { auto.toggle() }

    /// The user's own words (names, slang, brands): never corrected, reachable from the wrong layout.
    @objc func openWords() { WordsWindow.shared.show() }
    @objc func openSite() { if let u = URL(string: L10n.t("brand.url")) { NSWorkspace.shared.open(u) } }
    @objc func toggleTypos() { typos.toggle() }
    @objc func togglePunct() { punct.toggle() }

    @objc func toggleApp() {
        guard let f = frontApp else { return }
        var e = excluded
        if e.contains(f.id) { e.remove(f.id) } else { e.insert(f.id) }
        excluded = e
    }

    @objc func toggleLogin() {
        do {
            try LoginItem.set(!LoginItem.isOn)
        } catch {
            NSSound.beep()
        }
    }

    @objc func openPermissions() {
        if !CGPreflightListenEventAccess() {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!)
        } else {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
        }
    }

    func updateTitle() {
        let mark = Layouts.current()?.mark ?? "?"
        item.button?.title = paused ? "\(mark)·" : (tap == nil ? "\(mark)!" : mark)
        item.button?.toolTip = L10n.t("tooltip")
    }

    @objc func layoutChanged() { DispatchQueue.main.async { self.updateTitle() } }
    @objc func layoutsListChanged() { engine.refreshLayouts() }
    @objc func appSwitched(_ n: Notification) {
        engine.reset()
        if let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
           a.bundleIdentifier != Bundle.main.bundleIdentifier, let id = a.bundleIdentifier {
            frontApp = (id, a.localizedName ?? id)
        }
    }

    // MARK: listening

    func startTap(askIfMissing: Bool) {
        guard tap == nil else { return }
        if createTap() {
            permissionTimer?.invalidate()
            permissionTimer = nil
            updateTitle()
            return
        }
        let listen = CGPreflightListenEventAccess(), post = CGPreflightPostEventAccess()
        if askIfMissing {
            Diag.log("permissions: listen=\(listen) post=\(post) ax=\(AXIsProcessTrusted())")
            if !listen { CGRequestListenEventAccess() }
            if !post { CGRequestPostEventAccess() }
        } else if AXIsProcessTrusted() {
            // granted while running: macOS often lets the tap work only after a restart, so restart once
            let last = defaults.double(forKey: "relaunchAt")
            if Date().timeIntervalSince1970 - last > 60 {
                defaults.set(Date().timeIntervalSince1970, forKey: "relaunchAt")
                Diag.log("permissions granted while running: relaunching")
                let cfg = NSWorkspace.OpenConfiguration()
                cfg.createsNewApplicationInstance = true
                NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: cfg) { _, _ in
                    DispatchQueue.main.async { NSApp.terminate(nil) }
                }
                return
            }
        }
        if permissionTimer == nil {
            permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                self?.startTap(askIfMissing: false)
            }
        }
        updateTitle()
    }

    /// Tries to start listening; fails without the permissions.
    func createTap() -> Bool {
        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.flagsChanged.rawValue)
            | (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.rightMouseDown.rawValue)
            | (1 << CGEventType.otherMouseDown.rawValue)
        let me = Unmanaged.passUnretained(self).toOpaque()
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                eventsOfInterest: mask, callback: { _, type, event, info in
            let app = Unmanaged<App>.fromOpaque(info!).takeUnretainedValue()
            if app.handle(type: type, event: event) { return nil } // swallowed: we typed it ourselves
            return Unmanaged.passUnretained(event)
        }, userInfo: me)
        guard let tap else { return false }
        Diag.log("tap: created")
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    /// Space or Return after a word: fix its layout or its typo, then the punctuation around it. When anything
    /// changed we type the space ourselves (or send Return again) and swallow the real one.
    func finishWord(code: UInt16, event: CGEvent) -> Bool {
        let isSpace = code == 49
        let mark = punct ? engine.punctMark() : nil
        var touched = false, fixedWord = false
        // the person has just corrected our fix by hand: this word stays exactly as typed
        let hands = engine.leaveAlone()
        if punct, !hands {
            if engine.spaceFix() { touched = true; Diag.log("punct: space after a sign") }
            // a one-slip typo of the whole word wins ("поставб" -> "поставь", "Мнею" -> "Меню")
            if engine.typoPlan() == nil, engine.comboPlan() == nil, engine.endKeyFix(space: isSpace) { touched = true; Diag.log("punct: sign from its Latin key") }
        }
        // decided before the typo fix forgets the phrase
        let ask = !isSpace && punct && event.flags.intersection([.maskShift]).isEmpty && engine.questionNeeded()
        var target: Layout? = nil
        // a plain Return sends the message: the next words start a new phrase
        let ends = !isSpace && event.flags.intersection([.maskShift]).isEmpty
        // Ukrainian spelt the Russian way in a Ukrainian phrase (and back): into the phrase's language
        func mixFix() -> (delete: Int, original: String, fixed: String, target: Layout?)? {
            guard typos, let m = engine.mixPlan() else { return nil }
            return (m.delete, m.original, m.fixed, nil) // the spelling only: the keyboard stays as the person set it
        }
        var fix: (delete: Int, original: String, fixed: String, target: Layout?)? = nil
        if hands {
            // nothing to fix
        } else if let m = mixFix() {
            fix = m; Diag.log("phrase language fix")
        } else if let p = engine.autoPlan() {
            Diag.log("auto fix -> \(p.target.mark)")
            engine.applyAuto(start: p.start, target: p.target)
            target = p.target
            touched = true; fixedWord = true
            if let m = mixFix() { fix = m; Diag.log("phrase language fix after layout fix") }
        } else if typos {
            if let t = engine.typoPlan() { fix = (t.delete, t.original, t.fixed, nil) }
            else if let c = engine.comboPlan() { fix = (c.delete, c.original, c.fixed, c.target) }
        }
        do {
            if var t = fix {
                Diag.log(t.target == nil ? "typo fix" : "layout + typo fix -> \(t.target!.mark)")
                if punct, engine.sentenceStart(), let f = t.fixed.first, f.isLowercase {
                    t.fixed = String(f).uppercased() + t.fixed.dropFirst()
                }
                Typist.replace(deleting: t.delete, with: t.fixed)
                if ask { Typist.replace(deleting: 0, with: "?") }
                engine.remember(String(t.fixed.split(separator: " ").last ?? ""))
                if ends { engine.forgetPhrase() }
                if isSpace {
                    Typist.replace(deleting: 0, with: " ")
                    if let l = t.target { engine.noteCombo(original: t.original, fixed: t.fixed, target: l) }
                    else { engine.noteTypo(original: t.original, fixed: t.fixed) }
                } else {
                    if let l = t.target { Layouts.select(l) }
                    engine.reset()
                    Typist.repost(event) // the Return itself, with its own modifiers
                }
                return true
            }
        }
        if let w = engine.words().last { engine.remember(engine.text(w)) }
        if ends { engine.forgetPhrase() }
        if punct, engine.postFixes(space: isSpace) { touched = true; Diag.log("punct: dash, comma or capital") }
        if ask { Typist.replace(deleting: 0, with: "?"); touched = true; Diag.log("punct: question mark") }
        guard touched else { return false }
        if isSpace {
            Typist.replace(deleting: 0, with: " ")
            engine.appendSpace(layoutID: target?.id ?? engine.keys.last?.layoutID ?? Layouts.current()?.id ?? "")
            if !fixedWord, let m = mark { engine.notePunct(m) }
        } else {
            engine.reset()
            Typist.repost(event)
        }
        return true
    }

    /// Returns true when the event must not reach the app (we typed its replacement).
    func handle(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            Diag.log("tap: disabled by system (\(type.rawValue)), re-enabling")
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        if event.getIntegerValueField(.eventSourceUserData) == Typist.marker { return false }
        if paused { return false }
        if NSApp.isActive { engine.reset(); return false } // typing in our own window
        if IsSecureEventInputEnabled() { engine.reset(); if type == .keyDown { Diag.keys += 1; if Diag.keys % 20 == 1 { Diag.log("secure input on: keys ignored") } }; return false } // password fields
        if type == .keyDown { Diag.keys += 1; if Diag.keys == 1 || Diag.keys % 50 == 0 { Diag.log("keys seen: \(Diag.keys), app: \(frontApp?.id ?? "?"), layout: \(Layouts.current()?.mark ?? "?")") } }

        switch type {
        case .keyDown:
            shiftClean = false
            lastShiftUp = 0
            let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 && code != 51 {
                engine.reset(); return false
            }
            // a word ends with a space or Return: layout, typos, punctuation
            let plain = event.flags.intersection([.maskCommand, .maskControl, .maskAlternate]).isEmpty
            let here = !(frontApp.map { excluded.contains($0.id) } ?? false)
            if auto, plain, here, code == 49 || code == 36 || code == 76, finishWord(code: code, event: event) { return true }
            if auto, punct, plain, here, engine.spaceBeforeMark(code: code, flags: event.flags) { return true }
            engine.keyDown(code: code, flags: event.flags)
        case .flagsChanged:
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            let others: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate]
            guard code == 56 || code == 60, event.flags.intersection(others).isEmpty else {
                shiftClean = false; lastShiftUp = 0; return false
            }
            if event.flags.contains(.maskShift) {
                shiftClean = true
            } else if shiftClean {
                shiftClean = false
                let now = ProcessInfo.processInfo.systemUptime
                if now - lastShiftUp < 0.4 {
                    lastShiftUp = 0
                    DispatchQueue.main.async { self.engine.fix() }
                } else {
                    lastShiftUp = now
                }
            }
        default: // a click moves the cursor: forget the phrase
            engine.reset()
            shiftClean = false
            lastShiftUp = 0
        }
        return false
    }
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
