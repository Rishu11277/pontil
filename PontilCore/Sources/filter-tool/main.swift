import Foundation
import PontilFilters

// Compiles lists on any computer and writes the result, so it can be inspected and tried in a WebKit without a Mac.
// Usage: filter-tool <output folder> <list>... where a list that starts with `+` is trusted.
let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
var sources: [FilterSource] = []
for argument in CommandLine.arguments.dropFirst(2) {
    let isTrusted = argument.hasPrefix("+")
    sources.append(FilterSource(text: try String(contentsOfFile: isTrusted ? String(argument.dropFirst()) : argument, encoding: .utf8), isTrusted: isTrusted))
}
let start = Date()
let output = FilterCompiler.compile(sources, keepsSkippedLines: true)
print("compiled in \(String(format: "%.2f", -start.timeIntervalSinceNow)) s: \(output.used) used, \(output.skipped) skipped, \(output.siteRules.count) site rules")
for document in output.documents {
    print("  \(document.name): \(document.rules) rules, \(document.json.utf8.count / 1024) KB")
    try document.json.write(to: folder.appendingPathComponent("\(document.name).json"), atomically: true, encoding: .utf8)
}
try output.skippedLines.joined(separator: "\n").write(to: folder.appendingPathComponent("skipped.txt"), atomically: true, encoding: .utf8)
let rows = output.siteRules.map { ["\($0.kind.rawValue)", $0.text, $0.hosts.joined(separator: ","), $0.excluded.joined(separator: ",")] }
try JSONEncoder().encode(rows).write(to: folder.appendingPathComponent("sites.json"))
