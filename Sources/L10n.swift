import Foundation

/// Interface texts in English, Ukrainian and Russian, by the system's preferred language
/// (uk -> Ukrainian, ru -> Russian, anything else -> English). ALEPH_LANG=en|uk|ru forces one (snapshots, tests).
enum L10n {
    static let lang: String = {
        if let forced = ProcessInfo.processInfo.environment["ALEPH_LANG"], ["en", "uk", "ru"].contains(forced) { return forced }
        for p in Locale.preferredLanguages {
            let code = String(p.prefix(2))
            if code == "uk" { return "uk" }
            if code == "ru" { return "ru" }
            if code == "en" { return "en" }
        }
        return "en"
    }()

    private static let table: [String: [String]] = [
        // key: [en, uk, ru]
        "menu.auto": ["Fix automatically after Space", "Виправляти автоматично після пробілу", "Исправлять автоматически после пробела"],
        "menu.typos": ["Fix typos", "Виправляти опечатки", "Исправлять опечатки"],
        "menu.punct": ["Help with punctuation", "Допомагати з розділовими знаками", "Помогать со знаками препинания"],
        "menu.app": ["Automatically in “%@”", "Автоматично в «%@»", "Автоматически в «%@»"],
        "menu.words": ["My Words…", "Мої слова…", "Мои слова…"],
        "menu.fix": ["Fix by hand: press ⇧ Shift twice", "Виправити вручну: двічі ⇧ Shift", "Исправить вручную: дважды ⇧ Shift"],
        "menu.undo": ["Right after a fix, ⇧⇧ puts it back", "Одразу після виправлення ⇧⇧ поверне як було", "Сразу после исправления ⇧⇧ вернёт как было"],
        "perm.ok": ["Permissions granted", "Дозволи надано", "Разрешения выданы"],
        "perm.need": ["⚠︎ Needs permissions: open Settings", "⚠︎ Потрібні дозволи: відкрити налаштування", "⚠︎ Нужны разрешения: открыть настройки"],
        "menu.pause": ["Pause", "Пауза", "Пауза"],
        "menu.login": ["Open at Login", "Запускати при вході", "Запускать при входе"],
        "menu.privacy": ["Offline: stores nothing, sends nothing", "Без мережі: нічого не зберігає й не надсилає", "Без сети: ничего не хранит и не отправляет"],
        "brand.by": ["Aleph Keys by PERETZ", "Aleph Keys by PERETZ", "Aleph Keys by PERETZ"],
        "brand.url": ["https://peretz.agency/products/aleph-keys", "https://peretz.agency/ua/products/aleph-keys", "https://peretz.agency/ru/products/aleph-keys"],
        "menu.quit": ["Quit Aleph Keys", "Вийти з Aleph Keys", "Выйти из Aleph Keys"],
        "tooltip": ["Aleph Keys: press ⇧ Shift twice to fix text typed in the wrong layout",
                    "Aleph Keys: двічі ⇧ Shift виправляє текст, набраний не в тій розкладці",
                    "Aleph Keys: дважды ⇧ Shift исправляет текст, набранный не в той раскладке"],

        "words.title": ["My Words", "Мої слова", "Мои слова"],
        "words.sub": ["Aleph Keys never corrects these words, and when one comes out in the wrong layout, it switches to it. Names, brands, your own slang.",
                      "Aleph Keys не виправляє ці слова, а набрані не в тій розкладці перемикає на них. Імена, назви, свої слівця.",
                      "Aleph Keys не исправляет эти слова, а набранные не в той раскладке переключает на них. Имена, названия, свои словечки."],
        "words.tab.mine": ["My Words", "Мої слова", "Мои слова"],
        "words.tab.built": ["Built-in", "Вбудовані", "Встроенные"],
        "words.add": ["Add", "Додати", "Добавить"],
        "words.addN": ["Add %d", "Додати %d", "Добавить %d"],
        "words.ph.mine": ["Find or add a word…", "Знайти або додати слово…", "Найти или добавить слово…"],
        "words.ph.built": ["Search the built-in list…", "Знайти у вбудованому словнику…", "Найти во встроенном словаре…"],
        "words.empty": ["Nothing here yet.\nAdd a name, a brand or a word of your own.",
                        "Поки порожньо.\nДодайте ім'я, назву чи своє слівце.",
                        "Пока пусто.\nДобавьте имя, название или своё словечко."],
        "words.none": ["Nothing found.", "Нічого не знайдено.", "Ничего не найдено."],
        "words.new": ["Not on the list yet.\nPress Return to add it.", "Такого слова ще немає.\nНатисніть Return, щоб додати.", "Такого слова ещё нет.\nНажмите Return, чтобы добавить."],
        "words.built.none": ["Not in the built-in list.", "У вбудованому словнику такого немає.", "Во встроенном словаре такого нет."],
        "words.count": ["%@  ·  %d built-in", "%@  ·  вбудованих %d", "%@  ·  встроенных %d"],
        "words.built.count": ["Built-in list: %d · read only", "Вбудований словник: %d · лише перегляд", "Встроенный словарь: %d · только просмотр"],
        "words.file": ["Open as Text", "Відкрити як текст", "Открыть как текст"],
        "words.remove": ["Remove", "Видалити", "Удалить"],
        "words.header": ["# Your words: Aleph Keys treats them as real words in every language\n# (never corrects them, switches to them from the wrong layout). Separate with spaces or new lines.\n\n",
                         "# Ваші слова: Aleph Keys вважає їх справжніми в будь-якій мові\n# (не виправляє, а з чужої розкладки перемикає на них). Слова через пробіл або з нового рядка.\n\n",
                         "# Ваши слова: Aleph Keys считает их настоящими в любом языке\n# (не исправляет, а из чужой раскладки переключает на них). Слова через пробел или с новой строки.\n\n"],
    ]

    static func t(_ key: String) -> String {
        guard let row = table[key] else { return key }
        switch lang {
        case "uk": return row[1]
        case "ru": return row[2]
        default: return row[0]
        }
    }

    static func f(_ key: String, _ args: CVarArg...) -> String { String(format: t(key), arguments: args) }

    /// "1 word", "3 слова", "5 слів".
    static func words(_ n: Int) -> String {
        switch lang {
        case "uk": return "\(n) " + slavic(n, "слово", "слова", "слів")
        case "ru": return "\(n) " + slavic(n, "слово", "слова", "слов")
        default: return n == 1 ? "1 word" : "\(n) words"
        }
    }

    private static func slavic(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let a = n % 100, b = n % 10
        return (11...14).contains(a) ? many : (b == 1 ? one : ((2...4).contains(b) ? few : many))
    }
}
