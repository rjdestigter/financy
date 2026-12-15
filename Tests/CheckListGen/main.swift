import Foundation

// Writes EngineChecks' list of checks types, from the `extension X: CheckList {` line at the end of each file, so a
// new checks file needs no line anywhere else. Arguments: the file to write, then the target's Swift files.
let arguments = Array(CommandLine.arguments.dropFirst())
guard let output = arguments.first else {
    FileHandle.standardError.write(Data("usage: CheckListGen <output> <file.swift>…\n".utf8))
    exit(1)
}
var names: [String] = [], unread: [String] = []
for path in arguments.dropFirst() {
    let text = try String(contentsOfFile: path, encoding: .utf8)
    for line in text.split(separator: "\n") {
        if let m = line.firstMatch(of: /^extension (\w+): CheckList \{$/) {
            names.append(String(m.1))
        } else if line.contains(/^\s*(?:\w+\s+)*(?:struct|class|enum|actor|extension)\s+\w+\s*:[^{]*\bCheckList\b/) {
            unread.append("\(path): \(line)")
        }
    }
}
// A conformance written another way would be left out of the list without a word, so it stops the build instead.
guard unread.isEmpty else {
    let lines = unread.map { "  \($0)\n" }.joined()
    FileHandle.standardError.write(Data("error: write a checks type's list as `extension X: CheckList {` on a line of its own:\n\(lines)".utf8))
    exit(1)
}
let list = names.sorted().map { "    \($0).self,\n" }.joined()
let swift = """
    // Written by CheckListGen from each file's `extension X: CheckList {` line. Not to be edited.
    var checkLists: [any CheckList.Type] { [
    \(list)] }

    """
let url = URL(fileURLWithPath: output)
if (try? String(contentsOf: url, encoding: .utf8)) != swift { try swift.write(to: url, atomically: true, encoding: .utf8) }
