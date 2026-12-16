import Foundation

/// Finds recorded transactions in every account by what's typed. Each word has to be in the payee, the note, the bank's
/// text or a line's name, whatever the capitals or accents, or be an amount of the transaction or one of its lines.
public enum TransactionSearch {
    /// A transaction found, and the line that matched when the transaction's own payee, note and amount didn't.
    public struct Hit: Identifiable, Hashable, Sendable {
        public var transaction: Transaction
        public var line: LineItem?
        public var id: UUID { transaction.id }
    }

    /// An amount typed: "42.17" is that amount exactly, "42" any amount from $42.00 to $42.99. Money in or out alike.
    public enum Amount: Hashable, Sendable {
        case exact(Cents)
        case dollars(Int)

        /// Nil when the word isn't a number. Read the way the Mac writes numbers, as a field reads them.
        public init?(_ word: String, locale: Locale = .current) {
            guard let v = FieldNumber.read(word, locale: locale), let c = Cents(exactly: (abs(v) * 100).rounded()) else { return nil }
            self = Self.hasDecimals(word, locale: locale) ? .exact(c) : .dollars(c / 100)
        }

        public func matches(_ amount: Cents) -> Bool {
            switch self {
            case .exact(let c): abs(amount) == c
            case .dollars(let d): abs(amount) / 100 == d
            }
        }

        /// Whether a decimal mark was typed, as `FieldNumber.read` takes one: the Mac's, or a period where it doesn't
        /// write one between thousands.
        static func hasDecimals(_ word: String, locale: Locale) -> Bool {
            let point: Character = locale.decimalSeparator?.first ?? "."
            let marks: Set<Character> = locale.groupingSeparator?.first == "." ? [point] : [point, "."]
            return word.contains(where: marks.contains)
        }
    }

    /// Newest first; transactions on one day keep the order they were recorded in, latest first. Nothing for a blank query.
    public static func find(_ query: String, in transactions: [Transaction], locale: Locale = .current) -> [Hit] {
        let words = query.split(whereSeparator: \.isWhitespace).map { (text: fold(String($0)), amount: Amount(String($0), locale: locale)) }
        guard !words.isEmpty else { return [] }
        let found = transactions.enumerated().compactMap { i, t -> (Int, Hit)? in
            let own = fold([t.payee, t.memo, t.bankDescription ?? ""].joined(separator: "\n"))
            let lines = (t.lines ?? []).map { (line: $0, text: fold($0.name)) }
            var line: LineItem?
            for w in words {
                if own.contains(w.text) || w.amount?.matches(t.amount) == true { continue }
                guard let l = lines.first(where: { $0.text.contains(w.text) || w.amount?.matches($0.line.amount) == true }) else { return nil }
                line = line ?? l.line
            }
            return (i, Hit(transaction: t, line: line))
        }
        return found.sorted { a, b in a.1.transaction.date != b.1.transaction.date ? a.1.transaction.date > b.1.transaction.date : a.0 > b.0 }
            .map(\.1)
    }

    /// Lower case with no accents, so "Café" and "CAFE" are both "cafe".
    public static func fold(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
    }
}
