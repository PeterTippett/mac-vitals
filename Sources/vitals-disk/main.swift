import Foundation
import VitalsCore

// Scans for space to free. Deletes only with "clean --yes".
//   vitals-disk scan  [--days N] [--only builds,xcode] [--all]
//   vitals-disk clean --only builds,xcode,caches [--days N] [--listed FILE] [--yes]
// --listed keeps to the items in the saved output of an earlier "scan --all".
setvbuf(stdout, nil, _IOLBF, 0)
var args = Array(CommandLine.arguments.dropFirst())
let command = args.first ?? "scan"
func value(_ flag: String) -> String? {
    args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
}
func fail(_ text: String) -> Never { FileHandle.standardError.write(Data((text + "\n").utf8)); exit(2) }
guard ["scan", "clean"].contains(command) else { fail("Use scan or clean.") }
guard let days = Int(value("--days") ?? "3"), days >= 0 else { fail("--days needs a whole number.") }
var wanted = Set(CleanupCategory.allCases)
if let only = value("--only") {
    wanted = Set(only.split(separator: ",").map { name in
        guard let c = CleanupCategory(rawValue: String(name)) else { fail("Unknown kind: \(name)") }
        return c
    })
} else if command == "clean" { fail("clean needs --only, so it is clear what goes.") }

func gb(_ b: UInt64) -> String { String(format: "%7.2f GB", Double(b) / 1e9) }
let cleaner = DiskCleaner()
let found = cleaner.scan { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }.filter { wanted.contains($0.category) }
var ready = found.filter { $0.blocked == nil && $0.isIdle(days: days) }
if let file = value("--listed") {
    guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { fail("Cannot read \(file)") }
    var kind = "", listed = Set<String>()
    for line in text.split(separator: "\n") {
        guard let cut = line.range(of: " GB  ") else { continue }
        let rest = String(line[cut.upperBound...])
        if line.hasPrefix("    ") && !kind.isEmpty && !CleanupCategory.allCases.contains(where: { rest.hasPrefix($0.rawValue + ": ") }) {
            listed.insert(kind + "/" + rest)
        } else { kind = String(rest.prefix { $0 != ":" }) }
    }
    ready = ready.filter { listed.contains($0.category.rawValue + "/" + $0.name) }
}

for c in CleanupCategory.allCases where wanted.contains(c) {
    let all = found.filter { $0.category == c }, ok = ready.filter { $0.category == c }
    print("\(gb(ok.reduce(0) { $0 + $1.bytes }))  \(c.rawValue): \(ok.count) ready, \(all.count - ok.count) in use or recent")
    for i in ok.prefix(args.contains("--all") ? .max : 8) { print("    \(gb(i.bytes))  \(i.name)") }
}
print("\(gb(ready.reduce(0) { $0 + $1.bytes }))  in total, at least. Free now: \(gb(DiskSpace.read().free))")

if command == "clean" {
    guard args.contains("--yes") else { print("Nothing deleted. Add --yes to delete these for good."); exit(0) }
    let r = cleaner.clean(ready, idleDays: days)
    for s in r.skipped { print("Left alone: \(s.item.path) (\(s.reason))") }
    print("Cleaned \(r.cleaned.count) of \(ready.count). Freed \(gb(r.freed)). Free now: \(gb(DiskSpace.read().free))")
}
