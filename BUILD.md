# Building Aleph Keys

(Rozkladka until 1.0. The bundle id stays agency.peretz.rozkladka, so macOS permissions and settings carry over.)

Our own layout fixer for macOS, like Punto Switcher: EN / UA / RU / HE / EL / AR (the layouts enabled on the Mac).

- Double tap ⇧ Shift: the wrong-layout tail of what you just typed (one word or the whole phrase) is retyped in the right layout, and the keyboard switches to it.
- After a space or Enter, typos are fixed too when the spell checker's correction is one letter away (two in long words): «дякуб» -> «дякую». Words with a capital letter (names, brands) and words valid in the neighbouring language (ru/uk) are never touched. Double ⇧ right after it puts the word back.
- Double ⇧ again: the next layout, then back to the original.
- The language is told by the macOS spell checker (en, uk, ru) on the Mac itself, and by built-in word lists for he, el, ar.
- No network code at all. Keeps only the phrase typed since the last Enter, click or app switch, in memory. Password fields (Secure Input) are never read.

Build: `tools/build.sh --install` (puts "Aleph Keys.app" into ~/Applications), `tools/build.sh --dmg` (dist/AlephKeys-<version>.dmg with the app,
an Applications link and the install guide in EN, UA and RU: tools/INSTALL_{EN,UA,RU}.txt).
Signed with the local identity "Rozkladka Local Signing", so permissions survive rebuilds; ad-hoc when it is missing.
Never run the x86_64 slice on an Apple silicon Mac (Rosetta makes macOS warn about an "Intel app").

Interface in English, Ukrainian and Russian by the system's preferred language (Sources/L10n.swift); `ALEPH_LANG=en|uk|ru` forces one.
User words: ~/Library/Application Support/Aleph Keys/words.txt (moved from .../Rozkladka on the first launch of 1.1).
Log (states only, never typed text): ~/Library/Logs/Aleph Keys.log.
Launch at login is remembered in the defaults and re-registered at launch when the app was moved or renamed.

Product page pictures: `ALEPH_LANG=en ALEPH_DEMO_WORDS="PERETZ,Kyiv,Laravel" "build/Aleph Keys.app/Contents/MacOS/Aleph Keys" --snapshot-words out.png light|dark 0|1`
(2x PNG of the My Words window, sample words in memory only).

Self test without the keyboard:
`"build/Aleph Keys.app/Contents/MacOS/Aleph Keys" --selftest com.apple.keylayout.ABC "ghbdtn vbh"`

## Word lists

- Ukrainian, Russian, English: the macOS spell checker, plus Resources/slang_*.txt (our own lists of swearing and chat words).
- Hebrew, Greek, Arabic: the macOS checker accepts any letters of those scripts, so Resources/lex_{he,el,ar}.txt are used instead:
  the 30,000 most frequent words of [FrequencyWords](https://github.com/hermitdave/FrequencyWords) by Hermit Dave
  (OpenSubtitles 2018), CC BY-SA 4.0, cleaned to letters only and count >= 5. Compared without accents and vowel marks.
  Switching to these languages needs a frequent word (rank < 15,000, < 3,000 for 3 letters) and never happens when the word is a typo in its own language.

Self test with chosen layouts: `ROZKLADKA_LAYOUTS="ABC,Russian,Ukrainian-PC,Hebrew,Greek,Arabic" "build/Aleph Keys.app/Contents/MacOS/Aleph Keys" --selftest "com.apple.keylayout.Hebrew>com.apple.keylayout.ABC" "שלום"` (the keys of a Hebrew word pressed on ABC).
