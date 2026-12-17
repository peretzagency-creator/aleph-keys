# Demo dictionaries for /products/aleph-keys: the macOS spell checker's completion lexicon (enum.swift, ranked by discovery),
# our own texts (corpus-*.json, by frequency), the app's slang lists; cut by first letter into dict/<lang>/<hex>.json.
import json, glob, os, re, sys
here = os.path.dirname(os.path.abspath(__file__))
SLANG = os.path.expanduser('~/Projects/rozkladka/Resources')
ALPHA = {'en': "abcdefghijklmnopqrstuvwxyz'", 'ru': 'абвгдежзийклмнопрстуфхцчшщъыьэюяё', 'ua': "абвгґдеєжзиіїйклмнопрстуфхцчшщьюя'"}
for lang, mac, sl in (('en', 'en', 'en'), ('ru', 'ru', 'ru'), ('ua', 'uk', 'uk')):
    alpha = set(ALPHA[lang])
    norm = lambda w: w.lower().replace('ʼ', "'").replace('’', "'").strip("'")
    ok = lambda w: len(w) >= 1 and set(w) <= alpha and w[0] != "'"
    macw = []
    for f in glob.glob(os.path.join(here, f'{mac}4_*.txt')):
        for line in open(f):
            w, _, r = line.rstrip('\n').partition('\t')
            if r: macw.append((int(r), norm(w)))
    macw = [w for r, w in sorted(macw)]
    corpus = [norm(w) for w in json.load(open(os.path.join(here, f'corpus-{lang}.json')))]
    slang = []
    for line in open(os.path.join(SLANG, f'slang_{sl}.txt')):
        if not line.startswith('#'): slang += [norm(w) for w in line.split()]
    order, seen = [], set()
    def add(ws):
        for w in ws:
            if ok(w) and w not in seen: seen.add(w); order.append(w)
            if lang == 'ru' and 'ё' in w:            # people type е for ё
                e = w.replace('ё', 'е')
                if e not in seen: seen.add(e); order.append(e)
    add(corpus[:3000]); add(macw); add(slang); add(corpus[3000:])
    out = os.path.join(here, 'dict', lang); os.makedirs(out, exist_ok=True)
    for f in glob.glob(os.path.join(out, '*.json')): os.remove(f)
    parts = {}
    for w in order: parts.setdefault(w[0], []).append(w)
    for ch, ws in parts.items():
        json.dump(ws, open(os.path.join(out, '%x.json' % ord(ch)), 'w'), ensure_ascii=False, separators=(',', ':'))
    print(lang, 'mac', len(macw), 'corpus', len(corpus), 'slang', len(slang), 'total', len(order), 'parts', len(parts))
