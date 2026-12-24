import Foundation

/// CHECKS=<text>[,<text>…]: which checks a run is for, those with any of the texts in their name. Left out, or with
/// no text in it, it's all of them.
struct CheckFilter {
    let texts: [String]

    init(_ value: String?) {
        texts = (value ?? "").split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    func includes(_ name: String) -> Bool { texts.isEmpty || texts.contains { name.contains($0) } }

    /// The texts no check has in its name: a typo or a renamed check, whose run would otherwise pass without it.
    func unmatched(in names: [String]) -> [String] {
        texts.filter { text in !names.contains { $0.contains(text) } }
    }

    /// A run's last line. scripts/android-checks.sh reads the ones for a full run, to know it got to the end.
    func lastLine(ran: Int, failures: Int) -> String {
        if failures > 0 { return "\(failures) failed (\(ran) ran)" }
        if texts.isEmpty { return "All checks passed (\(ran) ran)" }
        let quoted = texts.map { "“\($0)”" }.joined(separator: " or ")
        return "Checks with \(quoted) in their name passed (\(ran) ran); the rest weren't run"
    }
}
