import Foundation

/// One check: its name, without its type's, and what it runs.
typealias Check = (name: String, run: () throws -> Void)

/// A checks type that lists its own checks, for main.swift to run as "<type>.<name>".
protocol CheckList {
    static var checks: [Check] { get }
}

extension CheckList {
    /// "MortgageChecks", the first part of each of its checks' names.
    static var typeName: String { String(describing: Self.self) }
}

/// A check that's written but not in its type's list never runs, so it never fails.
struct CheckListChecks {
    /// The checks types main.swift runs itself, outside `checkLists`.
    static let runByMain: Set = ["CheckListChecks", "ForecastSnapshotChecks"]

    /// Every `func name()` or `func name() throws` with no result, in a checks type, is in that type's list, and
    /// every type named …Checks or …Tests, or with such a func and an `expect(`, is a CheckList in the built list.
    /// Read from the checks' own source files.
    func everyCheckIsListed(_ lists: [any CheckList.Type]) {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let listed = Dictionary(lists.map { ($0.typeName, Set($0.checks.map(\.name))) }, uniquingKeysWith: { $0.union($1) })
        var written: [String: Set<String>] = [:]
        var conforming: Set<String> = [], declared: Set<String> = [], expecting: Set<String> = []
        // Made once: a regex written in the loop is worked out again on every line.
        let typeLine = /^(?:(?:@\w+|public|internal|fileprivate|private|final) )*(struct|class|enum|actor|extension) (\w+)/
        let listLine = /^extension (\w+): CheckList \{/
        let checkLine = /^    func (\w+)\(\)(?: throws)? \{/
        let expectLine = /^ .*\bexpect\(/
        for file in files where file.pathExtension == "swift" {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            var type: String?
            for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
                if let t = line.firstMatch(of: typeLine) {
                    type = String(t.2)
                    if t.1 != "extension" { declared.insert(String(t.2)) }
                }
                if let c = line.firstMatch(of: listLine) { conforming.insert(String(c.1)) }
                if let f = line.firstMatch(of: checkLine), let type {
                    written[type, default: []].insert(String(f.1))
                }
                if let type, line.contains(expectLine) { expecting.insert(type) }
            }
        }
        expect(!files.isEmpty, "no checks found in \(folder.path)")
        expect(conforming.subtracting(listed.keys).isEmpty, "not in the built list: \(conforming.subtracting(listed.keys).sorted())")
        let groups = declared.filter { $0.hasSuffix("Checks") || $0.hasSuffix("Tests") }
        let unrun = groups.union(expecting.intersection(written.keys)).subtracting(listed.keys).subtracting(Self.runByMain)
        expect(unrun.isEmpty, "not a CheckList, so never run: \(unrun.sorted())")
        for (type, names) in listed {
            let missing = (written[type] ?? []).subtracting(names)
            expect(missing.isEmpty, "\(type) doesn't list \(missing.sorted())")
        }
    }
}
