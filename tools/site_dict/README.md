# Demo dictionaries for peretz.agency/products/aleph-keys
swiftc -O enum.swift -o enum; python3 run4.py (about 10 min, writes ru4_*/uk4_*/en4_*.txt); put corpus-{en,ru,ua}.json (our texts by frequency) beside; python3 shards.py -> dict/<lang>/<hex>.json; upload dict/ to public/frontend/aleph/dict on the server.

## Checking the rules on real typing (2026-12-17)
"Aleph Keys" --batch words.txt [layoutID] prints, per word: auto layout fix, typo fix, layout+typo fix (or -).
Run it on the words of real messages that macOS does not know, before and after a rule change, and read the differences:
what stopped being fixed must be jargon, names or forms; what started must be real slips. "Aleph Keys" --guess <lang> <word> shows the checker's guesses.
