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
    var inComment = false, inString = false
    for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
        let code = code(of: line, inComment: &inComment, inString: &inString)
        if let m = code.firstMatch(of: /^extension (\w+): CheckList \{$/) {
            names.append(String(m.1))
        } else if code.contains(/(?:^|[:,])\s*CheckList\s*(?:\{|,|where\b|$)/) {
            // As a conformance, or the end of one split over lines: anything but the one form would be missed.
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

/// The part of `line` that's code, leaving out comments and string literals; `inComment` and `inString` carry a
/// block comment or multi-line string from one line to the next.
func code(of line: Substring, inComment: inout Bool, inString: inout Bool) -> String {
    var out = "", i = line.startIndex
    func at(_ s: String) -> Bool { line[i...].hasPrefix(s) }
    func skip(_ n: Int) { i = line.index(i, offsetBy: n, limitedBy: line.endIndex) ?? line.endIndex }
    while i < line.endIndex {
        if inComment {
            if at("*/") { inComment = false; skip(2) } else { skip(1) }
        } else if inString {
            if at("\\") { skip(2) } else if at("\"\"\"") { inString = false; skip(3) } else { skip(1) }
        } else if at("//") {
            break
        } else if at("/*") {
            inComment = true; skip(2)
        } else if at("\"\"\"") {
            inString = true; skip(3)
        } else if at("\"") {
            // A one-line string, to its closing quote, past any escaped ones.
            skip(1)
            while i < line.endIndex, !at("\"") { skip(at("\\") ? 2 : 1) }
            skip(1)
            out += "\"\""
        } else {
            out.append(line[i]); skip(1)
        }
    }
    return out
}
