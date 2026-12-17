#!/usr/bin/env python3
"""Letter pair counts per language (Resources/bigrams_<lang>.txt), for words no dictionary knows.
Built from the word lists of the product page demo (the macOS lexicon, see tools/site_dict):
  python3 tools/bigrams.py <peretz.agency>/public/frontend/aleph/dict
Each line: two characters, a tab, how many words have them side by side. ^ marks the start of a word, $ its end."""
import json, glob, collections, re, sys, os
src = sys.argv[1]
out = os.path.join(os.path.dirname(__file__), '..', 'Resources')
for lang, folder in (('en', 'en'), ('ru', 'ru'), ('uk', 'ua')):
    words = set()
    for f in glob.glob(os.path.join(src, folder, '*.json')):
        d = json.load(open(f, encoding='utf-8'))
        words.update(d if isinstance(d, list) else d.get('w', []))
    c = collections.Counter()
    for w in words:
        w = w.lower()
        if not re.fullmatch(r"[^\W\d_]+", w): continue
        s = '^' + w + '$'
        for i in range(len(s) - 1): c[s[i:i + 2]] += 1
    with open(os.path.join(out, f'bigrams_{lang}.txt'), 'w', encoding='utf-8') as fh:
        for k, n in sorted(c.items()): fh.write(f'{k}\t{n}\n')
    print(lang, len(words), 'words', len(c), 'pairs')
