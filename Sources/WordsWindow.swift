import AppKit

/// "My words": the user's own list (names, brands, slang) that is never corrected,
/// plus a read-only view of the built-in list. One field searches and adds.
final class WordsWindow: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    static let shared = WordsWindow()
    static let red = NSColor(srgbRed: 0.745, green: 0.180, blue: 0.141, alpha: 1)

    private var window: NSWindow?
    private let field = NSTextField()
    private let addButton = RedButton(title: L10n.t("words.add"), target: nil, action: nil)
    private let table = WordsTable()
    private let tabs = NSSegmentedControl(labels: [L10n.t("words.tab.mine"), L10n.t("words.tab.built")], trackingMode: .selectOne, target: nil, action: nil)
    private let countLabel = NSTextField(labelWithString: "")
    private let emptyLabel = NSTextField(wrappingLabelWithString: "")

    private var fieldToButton: NSLayoutConstraint!
    private var fieldToEdge: NSLayoutConstraint!
    private var fileButton: NSButton!
    private var mine: [String] = []                       // as typed, sorted
    private var builtIn: [(word: String, mark: String)] = []
    private var shown: [(word: String, mark: String?)] = []

    private var onMine: Bool { tabs.selectedSegment == 0 }
    private var query: String { field.stringValue.trimmingCharacters(in: .whitespaces) }

    // MARK: open

    /// The PERETZ wordmark from the site footer (PDF in Resources): dark ink in light mode, white in dark mode.
    static func peretzMark(height: CGFloat) -> NSImage? {
        guard let l = Bundle.main.image(forResource: "peretz-light"), let d = Bundle.main.image(forResource: "peretz-dark") else { return nil }
        let size = NSSize(width: (l.size.width / l.size.height * height).rounded(), height: height)
        return NSImage(size: size, flipped: false) { r in
            let dark = NSAppearance.current?.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            (dark ? d : l).draw(in: r)
            return true
        }
    }

    @objc func openSite() { if let u = URL(string: L10n.t("brand.url")) { NSWorkspace.shared.open(u) } }

    func show() {
        let first = window == nil
        if first { build() }
        load()
        refresh()
        NSApp.activate(ignoringOtherApps: true)
        if first { window?.center() }
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(field)
    }

    /// Draws the window content into a PNG (design check, no screen capture needed).
    func snapshot(to url: URL, tab: Int, query: String = "") {
        tabs.selectedSegment = tab
        field.stringValue = query
        refresh()
        guard let v = window?.contentView else { return }
        v.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        // always 2x, whatever the screen: the picture goes on a web page
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(v.bounds.width * 2), pixelsHigh: Int(v.bounds.height * 2),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = v.bounds.size
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    // MARK: layout

    private func build() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 580),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = L10n.t("words.title")
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        w.minSize = NSSize(width: 380, height: 440)
        w.isReleasedWhenClosed = false
        w.delegate = self

        let bg = NSVisualEffectView()
        bg.material = .windowBackground
        bg.blendingMode = .behindWindow
        bg.state = .active
        w.contentView = bg

        // header
        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        let title = NSTextField(labelWithString: L10n.t("words.title"))
        title.font = .systemFont(ofSize: 22, weight: .semibold)
        let sub = NSTextField(wrappingLabelWithString: L10n.t("words.sub"))
        sub.font = .systemFont(ofSize: 12.5)
        sub.textColor = .secondaryLabelColor

        tabs.target = self
        tabs.action = #selector(tabChanged)
        tabs.selectedSegment = 0
        tabs.segmentStyle = .rounded

        // field + add
        field.placeholderString = L10n.t("words.ph.mine")
        field.font = .systemFont(ofSize: 14)
        field.bezelStyle = .roundedBezel
        field.focusRingType = .default
        field.delegate = self
        addButton.target = self
        addButton.action = #selector(add)
        addButton.keyEquivalent = "\r"

        // list
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("w"))
        col.resizingMask = .autoresizingMask
        table.addTableColumn(col)
        table.headerView = nil
        table.rowHeight = 34
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .regular
        table.allowsMultipleSelection = true
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        if #available(macOS 11.0, *) { table.style = .inset }
        table.dataSource = self
        table.delegate = self
        table.onDelete = { [weak self] in self?.removeSelected() }
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.autohidesScrollers = true

        emptyLabel.alignment = .center
        emptyLabel.textColor = .tertiaryLabelColor
        emptyLabel.font = .systemFont(ofSize: 13)

        // footer
        countLabel.font = .systemFont(ofSize: 11.5)
        countLabel.textColor = .secondaryLabelColor
        let fileButton = NSButton(title: L10n.t("words.file"), target: self, action: #selector(openFile))
        self.fileButton = fileButton
        fileButton.isBordered = false
        fileButton.font = .systemFont(ofSize: 11.5)
        fileButton.contentTintColor = .secondaryLabelColor
        let line = NSBox()
        line.boxType = .separator
        // bottom right: "by" and the PERETZ wordmark (ink follows light or dark, the mark keeps its red); a link to the product page
        let by = NSButton(title: "", target: self, action: #selector(openSite))
        by.isBordered = false
        by.attributedTitle = NSAttributedString(string: "by", attributes: [.font: NSFont.systemFont(ofSize: 11.5), .foregroundColor: NSColor.secondaryLabelColor])
        by.image = WordsWindow.peretzMark(height: 11)
        by.imagePosition = .imageRight
        by.toolTip = L10n.t("brand.by")

        for v in [icon, title, sub, tabs, field, addButton, scroll, emptyLabel, line, countLabel, fileButton, by] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            bg.addSubview(v)
        }
        let m: CGFloat = 24
        NSLayoutConstraint.activate([
            icon.topAnchor.constraint(equalTo: bg.topAnchor, constant: 40),
            icon.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: m),
            icon.widthAnchor.constraint(equalToConstant: 46),
            icon.heightAnchor.constraint(equalToConstant: 46),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 12),
            title.topAnchor.constraint(equalTo: icon.topAnchor, constant: 1),
            title.trailingAnchor.constraint(lessThanOrEqualTo: bg.trailingAnchor, constant: -m),
            sub.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            sub.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 3),
            sub.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -m),

            tabs.topAnchor.constraint(equalTo: sub.bottomAnchor, constant: 18),
            tabs.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: m),

            field.topAnchor.constraint(equalTo: tabs.bottomAnchor, constant: 14),
            field.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: m),
            field.heightAnchor.constraint(equalToConstant: 30),
            addButton.centerYAnchor.constraint(equalTo: field.centerYAnchor),
            addButton.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -m),
            addButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 92),
            addButton.heightAnchor.constraint(equalToConstant: 30),

            scroll.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 12),
            scroll.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: m - 10),
            scroll.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -(m - 10)),
            scroll.bottomAnchor.constraint(equalTo: line.topAnchor, constant: -8),

            emptyLabel.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scroll.centerYAnchor, constant: -20),
            emptyLabel.widthAnchor.constraint(equalTo: scroll.widthAnchor, multiplier: 0.7),

            line.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: m),
            line.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -m),
            line.bottomAnchor.constraint(equalTo: countLabel.topAnchor, constant: -10),
            countLabel.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: m),
            countLabel.bottomAnchor.constraint(equalTo: bg.bottomAnchor, constant: -14),
            fileButton.centerYAnchor.constraint(equalTo: countLabel.centerYAnchor),
            fileButton.leadingAnchor.constraint(equalTo: countLabel.trailingAnchor, constant: 16),
            by.centerYAnchor.constraint(equalTo: countLabel.centerYAnchor),
            by.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -m),
            by.leadingAnchor.constraint(greaterThanOrEqualTo: fileButton.trailingAnchor, constant: 12),
        ])
        fieldToButton = addButton.leadingAnchor.constraint(equalTo: field.trailingAnchor, constant: 8)
        fieldToEdge = field.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -m)
        fieldToButton.isActive = true
        window = w
    }

    // MARK: data

    private func load() {
        let demo = ProcessInfo.processInfo.environment["ALEPH_DEMO_WORDS"]?.split(separator: ",").map(String.init)
        mine = (demo ?? Array(Slang.read(Slang.userFile, keepCase: true)))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let marks = ["uk": "UA", "ru": "RU", "en": "EN"]
        builtIn = ["uk", "ru", "en"].flatMap { lang in (Slang.words[lang] ?? []).union(Names.words[lang] ?? []).map { ($0, marks[lang]!) } }
            .sorted { $0.word.localizedStandardCompare($1.word) == .orderedAscending }
    }

    private func save() {
        guard ProcessInfo.processInfo.environment["ALEPH_DEMO_WORDS"] == nil else { return }
        let head = L10n.t("words.header")
        try? FileManager.default.createDirectory(at: Slang.userFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? (head + mine.joined(separator: "\n") + "\n").write(to: Slang.userFile, atomically: true, encoding: .utf8)
        Slang.reloadUser()
    }

    private func refresh() {
        let q = query.lowercased()
        if onMine {
            shown = mine.filter { q.isEmpty || $0.lowercased().contains(q) }.map { ($0, nil) }
        } else {
            shown = builtIn.filter { q.isEmpty || $0.word.contains(q) }.map { ($0.word, $0.mark) }
        }
        table.reloadData()

        let new = newWords()
        addButton.isEnabled = !new.isEmpty
        addButton.label = new.count > 1 ? L10n.f("words.addN", new.count) : L10n.t("words.add")
        field.placeholderString = onMine ? L10n.t("words.ph.mine") : L10n.t("words.ph.built")
        addButton.isHidden = !onMine
        fileButton.isHidden = !onMine
        fieldToButton.isActive = onMine
        fieldToEdge.isActive = !onMine

        if shown.isEmpty {
            emptyLabel.isHidden = false
            if onMine {
                emptyLabel.stringValue = mine.isEmpty
                    ? L10n.t("words.empty")
                    : (new.isEmpty ? L10n.t("words.none") : L10n.t("words.new"))
            } else {
                emptyLabel.stringValue = L10n.t("words.built.none")
            }
        } else {
            emptyLabel.isHidden = true
        }
        countLabel.stringValue = onMine
            ? L10n.f("words.count", L10n.words(mine.count), builtIn.count)
            : L10n.f("words.built.count", builtIn.count)
    }

    /// Words from the field that are not in the list yet (several may be given at once).
    private func newWords() -> [String] {
        let have = Set(mine.map { $0.lowercased() })
        var seen = Set<String>()
        return query.split(whereSeparator: { $0 == " " || $0 == "," || $0 == ";" }).map(String.init)
            .filter { $0.contains(where: { $0.isLetter }) && !have.contains($0.lowercased()) && seen.insert($0.lowercased()).inserted }
    }

    // MARK: actions

    @objc private func add() {
        let new = newWords()
        guard !new.isEmpty else { NSSound.beep(); return }
        if !onMine { tabs.selectedSegment = 0 }
        mine = (mine + new).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        save()
        field.stringValue = ""
        refresh()
        if let i = shown.firstIndex(where: { $0.word == new[0] }) {
            table.scrollRowToVisible(i)
            table.selectRowIndexes(IndexSet(integer: i), byExtendingSelection: false)
        }
    }

    @objc private func removeRow(_ sender: NSButton) {
        guard onMine, sender.tag < shown.count else { return }
        remove([shown[sender.tag].word])
    }

    private func removeSelected() {
        guard onMine else { return }
        remove(table.selectedRowIndexes.compactMap { $0 < shown.count ? shown[$0].word : nil })
    }

    private func remove(_ words: [String]) {
        guard !words.isEmpty else { return }
        let gone = Set(words)
        mine.removeAll { gone.contains($0) }
        save()
        refresh()
    }

    @objc private func tabChanged() { refresh() }

    @objc private func openFile() {
        if !FileManager.default.fileExists(atPath: Slang.userFile.path) { save() }
        NSWorkspace.shared.open(Slang.userFile)
    }

    func controlTextDidChange(_ obj: Notification) { refresh() }

    func windowDidBecomeKey(_ notification: Notification) { load(); refresh() } // the file may have been edited by hand

    // MARK: table

    func numberOfRows(in tableView: NSTableView) -> Int { shown.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier(onMine ? "mine" : "built")
        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? WordCell) ?? WordCell(mine: onMine, id: id)
        let item = shown[row]
        cell.label.stringValue = item.word
        cell.mark.stringValue = item.mark ?? ""
        cell.remove.tag = row
        cell.remove.target = self
        cell.remove.action = #selector(removeRow(_:))
        return cell
    }
}

/// A row: the word, a small language mark (built-in) or a remove button (mine).
final class WordCell: NSTableCellView {
    let label = NSTextField(labelWithString: "")
    let mark = NSTextField(labelWithString: "")
    let remove = NSButton()

    init(mine: Bool, id: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        identifier = id
        label.font = .systemFont(ofSize: 14)
        label.lineBreakMode = .byTruncatingTail
        mark.font = .monospacedSystemFont(ofSize: 10, weight: .semibold)
        mark.textColor = .secondaryLabelColor
        mark.alignment = .center
        mark.wantsLayer = true
        mark.layer?.cornerRadius = 4
        mark.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.06).cgColor
        if #available(macOS 11.0, *), let img = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: L10n.t("words.remove")) {
            remove.image = img
            remove.imagePosition = .imageOnly
        } else {
            remove.title = "×"
        }
        remove.isBordered = false
        remove.contentTintColor = .tertiaryLabelColor
        remove.toolTip = L10n.t("words.remove")
        for v in [label, mark, remove] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        textField = label
        mark.isHidden = mine
        remove.isHidden = !mine
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: (mine ? remove.leadingAnchor : mark.leadingAnchor), constant: -8),
            mark.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            mark.centerYAnchor.constraint(equalTo: centerYAnchor),
            mark.widthAnchor.constraint(equalToConstant: 28),
            remove.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            remove.centerYAnchor.constraint(equalTo: centerYAnchor),
            remove.widthAnchor.constraint(equalToConstant: 20),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// The list: Delete or Backspace removes the selected words.
final class WordsTable: NSTableView {
    var onDelete: (() -> Void)?
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 51 || event.keyCode == 117 { onDelete?() } else { super.keyDown(with: event) }
    }
}

/// The brand button: PERETZ red with white text, the same in light and dark, active window or not.
final class RedButton: NSButton {
    var label = "" { didSet { update() } }
    override var isEnabled: Bool { didSet { update() } }

    convenience init(title: String, target: AnyObject?, action: Selector?) {
        self.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 8
        self.target = target
        self.action = action
        label = title
    }

    private func update() {
        layer?.backgroundColor = WordsWindow.red.withAlphaComponent(isEnabled ? 1 : 0.35).cgColor
        let p = NSMutableParagraphStyle()
        p.alignment = .center
        attributedTitle = NSAttributedString(string: label, attributes: [
            .foregroundColor: NSColor.white.withAlphaComponent(isEnabled ? 1 : 0.85),
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
            .paragraphStyle: p,
        ])
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}
