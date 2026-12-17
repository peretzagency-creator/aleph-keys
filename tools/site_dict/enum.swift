import AppKit
// Walks the macOS spell checker's completion lexicon breadth first: a prefix with a full page of 20 goes one letter deeper.
// Output: word<TAB>rank, rank = order of first discovery (shallow prefixes first, each page in the checker's frequency order).
let args = CommandLine.arguments
let lang = args[1], alphabet = Array(args[2]), maxDepth = Int(args[3]) ?? 4
let firsts = args.count > 4 ? Array(args[4]) : alphabet
let sc = NSSpellChecker.shared
sc.setLanguage(lang)
var seen = [String: Int](), calls = 0
var level = firsts.map { String($0) }
while !level.isEmpty {
  var next: [String] = []
  for p in level {
    calls += 1
    let c = sc.completions(forPartialWordRange: NSRange(location: 0, length: (p as NSString).length), in: p, language: lang, inSpellDocumentWithTag: 0) ?? []
    for w in c {
      let l = w.lowercased()
      if w.count > 1 && w == w.uppercased() { continue }   // abbreviations (ЕРУ, NASA) are not words to switch to
      if l.allSatisfy({ alphabet.contains($0) || $0 == "-" }) && seen[l] == nil { seen[l] = p.count * 10_000_000 + seen.count }
    }
    if c.count >= 20 && p.count < maxDepth { for ch in alphabet where ch != "'" && ch != "ʼ" { next.append(p + String(ch)) } }
  }
  FileHandle.standardError.write("\(lang) depth \(level[0].count) prefixes \(level.count) words \(seen.count)\n".data(using: .utf8)!)
  level = next
}
FileHandle.standardError.write("\(lang) calls \(calls) words \(seen.count) DONE\n".data(using: .utf8)!)
for (w, r) in seen.sorted(by: { $0.value < $1.value }) { print("\(w)\t\(r)") }
