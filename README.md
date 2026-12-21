# Aleph Keys

A free macOS app that fixes words typed in the wrong keyboard layout, and typos, when you press space.
A Punto Switcher alternative for Mac, made by [PERETZ](https://peretz.agency).

**Download:** [peretz.agency/products/aleph-keys](https://peretz.agency/products/aleph-keys) (try the live demo there too).

- `ghbdtn` becomes `привет`, `ghbdsn` becomes `привіт`, `руддщ` becomes `hello`, and the layout switches for the next word.
- One-letter words wait for the next word: `Ш цфтеув` typed on the Russian layout becomes `I wanted`.
- One-slip typos: `teh` becomes `the`, `дякуюю` becomes `дякую`. Never in words with a capital letter.
- New words no dictionary has yet: `yjnfhbpfwbz` becomes `нотаризация`, judged by which letters go together in each language.
- English words written in Cyrillic are left as typed: `таска`, `фича`, `аппка`, `рилсы`, `засетапить`, `чекни` are never "corrected"
  into other words. The root is read the way Russian and Ukrainian spell English sounds and looked up in `Resources/loans_en.txt`.
- Brand names and business terms are never "fixed": `asus`, `chanel`, `kfc`, `capex`, `LOI`, `EBITDA` stay as typed
  (`Resources/names_en.txt`, `terms_en.txt`, about 1,900 of them), and typed on a Cyrillic layout they come back: `фыгы` becomes `asus`,
  `сфзуч` becomes `capex`, `И2И` becomes `B2B`; short English abbreviations too (`ьд` becomes `ml`).
- Hyphens in Russian and Ukrainian: `кое что` becomes `кое-что`, `кто нибудь` becomes `кто-нибудь`, `из за`, `во первых`, `будь який`,
  `по перше` the same way, and no comma is put inside them.
- A word you put right by hand after a fix is left alone from then on, and so is a short word typed after you switched the layout yourself.
- Fixed short phrases typed on the Latin layout are turned whole, even after English words: `asus benq b nl` becomes `asus benq и тд`,
  `s n/l/` becomes `і т.д.`.
- Words run together are split: `незнаю` becomes `не знаю`, `пишешьчто` becomes `пишешь что`, `както` becomes `как-то`.
  A long word typed in a hurry is still recognised: `пониипавет` becomes `понимает`.
- Russian and Ukrainian in one phrase: in a Ukrainian sentence a word typed the Russian way is put into Ukrainian letters
  (`як твои справі` becomes `як твої справи`, `а чого ті не выправляешь` becomes `а чого ти не виправляєш`), and back in a Russian one
  (`как дела, ти где` becomes `как дела, ты где`).
- Punctuation in Russian and Ukrainian text: the comma before `что`, `що`, `но`, `але`, `а`, `если`, `который`, `потому что`,
  the space after a comma, a dash for a lone hyphen, `приветю` becomes `привет.`; in any language a capital after a full stop and
  a question mark when the last sentence is a question and is sent with Return.
  One switch in the menu turns it off.
- Double Shift undoes a fix, or converts the last word or phrase by hand.
- Names, jargon, abbreviations and swearing are left alone; add your own words in My Words.
- English, Ukrainian, Russian, Hebrew, Greek, Arabic (the layouts enabled on your Mac).
- Apple silicon and Intel, macOS 10.15 Catalina and newer.

## Privacy

No network code at all. Only the phrase being typed is kept in memory and forgotten on Enter, a click or an app switch.
Password fields (Secure Input) are never read. The log records states, never text. No ads, no account, no tracking.

## Build

See [BUILD.md](BUILD.md). In short: `tools/build.sh` builds `build/Aleph Keys.app`, `tools/build.sh --dmg` makes the disk image.
Self test without a keyboard: `"build/Aleph Keys.app/Contents/MacOS/Aleph Keys" --selftest com.apple.keylayout.ABC "ghbdtn"`.
Typing test, through the same code as real keys (nothing is typed anywhere): `"build/Aleph Keys.app/Contents/MacOS/Aleph Keys" --type com.apple.keylayout.Russian "знаю что ты прав "`.

## Licence

MIT, see [LICENSE](LICENSE). The Hebrew, Greek and Arabic word lists come from FrequencyWords (CC BY-SA 4.0).
