import Foundation

/// Reading the pieces of a bank's CSV whatever its habits: the separator, the dates and the amounts.
/// `CSVMapping` uses these to work out, and remember, which column holds what.
public enum CSVText {
    /// What separates the columns: a comma, a semicolon or a tab. It's the one that splits the most lines into the
    /// same number of columns, three or more. A file with commas for decimals and semicolons between columns has
    /// both; the semicolons win because they give more columns.
    public static func separator(of text: String) -> Character {
        let lines = text.split(whereSeparator: \.isNewline).prefix(40)
        var best: (separator: Character, lines: Int, count: Int) = (",", 0, 0)
        for candidate in [Character(";"), "\t", ","] {
            var tally: [Int: Int] = [:]
            for line in lines {
                var n = 0, quoted = false
                for c in line {
                    if c == "\"" { quoted.toggle() } else if c == candidate && !quoted { n += 1 }
                }
                tally[n, default: 0] += 1
            }
            guard let usual = tally.filter({ $0.key >= 2 }).max(by: { ($0.value, $0.key) < ($1.value, $1.key) }) else { continue }
            if (usual.value, usual.key) > (best.lines, best.count) { best = (candidate, usual.value, usual.key) }
        }
        return best.separator
    }

    /// The file as rows of cells, with the space around each cell removed.
    public static func table(_ text: String, separator: Character) -> [[String]] {
        CSV.parse(text, separator: separator.unicodeScalars.first ?? ",").map { $0.map { $0.trimmingCharacters(in: .whitespaces) } }
    }

    /// A column's name as it's compared: lower case, no accents, single spaces. "Date Posted", " date-posted" and
    /// "DATE POSTED" are the same name.
    public static func tidy(_ name: String) -> String {
        name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "$" }).joined(separator: " ")
    }

    /// Whether a date written with numbers alone puts the month or the day first: 12/04/2026 is December 4 or
    /// April 12. Dates that start with the year, or name the month, read the same either way.
    public enum DateOrder: String, Codable, Sendable { case monthFirst, dayFirst }

    /// "2026-12-04", "2026/12/04", "20261204", "12/4/2026", "04-12-26", "04 Dec 2026", "Dec. 4, 2026",
    /// "4 déc. 2026", each with or without a time after it. Nil for anything else.
    public static func day(_ s: String, order: DateOrder = .monthFirst) -> Day? {
        var t = Substring(s.trimmingCharacters(in: .whitespaces))
        guard (6...40).contains(t.count), let start = t.first, start.isNumber || start.isLetter else { return nil }
        func whole(_ x: Substring, upTo digits: Int) -> Int? {
            !x.isEmpty && x.count <= digits && x.allSatisfy({ $0.isASCII && $0.isNumber }) ? Int(x) : nil
        }
        var y: Int?, m: Int?, d: Int?
        if t.count == 8, whole(t, upTo: 8) != nil {
            (y, m, d) = (Int(t.prefix(4)), Int(t.dropFirst(4).prefix(2)), Int(t.suffix(2)))
        } else {
            // 2026-12-04T10:15:00
            if let tee = t.firstIndex(of: "T"), t.distance(from: t.startIndex, to: tee) == 10 { t = t[..<tee] }
            let tokens = t.split(whereSeparator: { " /-.,".contains($0) })
            guard (3...7).contains(tokens.count) else { return nil }
            // Only a time may follow the date.
            guard tokens.dropFirst(3).allSatisfy({ x in x.allSatisfy { $0.isNumber || $0 == ":" } || ["am", "pm"].contains(x.lowercased()) }) else { return nil }
            let a = tokens[0], b = tokens[1], c = tokens[2]
            func year(_ x: Substring) -> Int? {
                guard let v = whole(x, upTo: 4) else { return nil }
                return x.count == 4 ? v : x.count == 2 ? 2000 + v : nil
            }
            if let named = month(b), let p = whole(a, upTo: 4), let q = whole(c, upTo: 4) {
                if a.count == 4 { (y, m, d) = (p, named, q) } else { (y, m, d) = (year(c), named, p) }
            } else if let named = month(a), let p = whole(b, upTo: 2) {
                (y, m, d) = (year(c), named, p)
            } else if let p = whole(a, upTo: 4), let q = whole(b, upTo: 2), let r = whole(c, upTo: 4) {
                if a.count == 4 { (y, m, d) = (p, q, r) }
                else if order == .monthFirst { (y, m, d) = (year(c), p, q) }
                else { (y, m, d) = (year(c), q, p) }
            }
        }
        guard let y, let m, let d, (1990...2100).contains(y), (1...12).contains(m), (1...Day.daysIn(y, m)).contains(d) else { return nil }
        return Day(y, m, d)
    }

    /// A month's name or short form, in English or French: "Dec", "déc.", "juillet".
    static func month(_ s: Substring) -> Int? {
        let t = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        guard t.count >= 3, t.allSatisfy(\.isLetter) else { return nil }
        let names: [(String, Int)] = [("jan", 1), ("feb", 2), ("fev", 2), ("mar", 3), ("apr", 4), ("avr", 4), ("may", 5), ("mai", 5),
                                      ("juin", 6), ("jun", 6), ("juil", 7), ("jul", 7), ("aug", 8), ("aou", 8), ("sep", 9),
                                      ("oct", 10), ("nov", 11), ("dec", 12)]
        return names.first { t.hasPrefix($0.0) }?.1
    }

    /// "$1,234.56", "-1234.5", "(12.00)", "12.00-", "+5", "1 234,56", "1.234,56". Nil for anything that isn't a number.
    public static func amount(_ s: String) -> Cents? { number(s)?.cents }

    /// The amount, and how many digits it was written with after the decimal mark. Money in a statement nearly
    /// always has two, which tells a column of amounts from one of cheque or reference numbers.
    static func number(_ s: String) -> (cents: Cents, decimals: Int)? {
        var t = s.trimmingCharacters(in: .whitespaces)
        for junk in ["\u{00A0}", "\u{202F}", " ", "$"] { t = t.replacingOccurrences(of: junk, with: "") }
        var negative = false
        if t.hasPrefix("("), t.hasSuffix(")") { negative = true; t = String(t.dropFirst().dropLast()) }
        if t.hasPrefix("-") || t.hasPrefix("−") { negative = true; t.removeFirst() } else if t.hasPrefix("+") { t.removeFirst() }
        if t.hasSuffix("-") { negative = true; t.removeLast() }
        // A comma is the decimal mark when one or two digits follow the last one and no period comes after it.
        if let comma = t.lastIndex(of: ","), t.lastIndex(of: ".").map({ $0 < comma }) ?? true,
           (1...2).contains(t.distance(from: comma, to: t.endIndex) - 1) {
            let wholePart = t[..<comma].replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: "")
            t = wholePart + "." + t[t.index(after: comma)...]
        } else {
            t = t.replacingOccurrences(of: ",", with: "")
        }
        let parts = t.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              parts.contains(where: { !$0.isEmpty }), t.count <= 16, let value = Double(t) else { return nil }
        let cents = Money.cents(value)
        return (negative ? -cents : cents, parts.count == 2 ? parts[1].count : 0)
    }
}
