import Foundation

/// Every transaction as a spreadsheet, for taking your data out. One row for each part of a transaction: a split
/// one has a row per line, plus one for what the lines leave over, so the Amount column adds up by category.
public enum TransactionsCSV {
    public static let header = ["Date", "Account", "Payee", "Amount", "Category", "Line", "Quantity", "Unit", "Memo",
                                "Transfer", "Transaction amount", "Bank balance", "Foreign amount", "Scheduled item",
                                "Needs review", "Source", "Transaction ID"]
    /// A byte-order mark first, so a spreadsheet reads the file as UTF-8 (› and accents included).
    static let byteOrderMark = "\u{FEFF}"
    static let lineEnd = "\r\n"
    /// A text cell starting with one of these is read as a formula by a spreadsheet; a leading ' keeps it text.
    static let formulaStarts: Set<Unicode.Scalar> = ["=", "+", "-", "@", "\t", "\r"]
    /// A cell holding one of these goes in quotes. Looked for scalar by scalar: a comma with an accent after it is one
    /// Character, but still a comma to a spreadsheet.
    static let needsQuotes: Set<Unicode.Scalar> = [",", "\"", "\n", "\r"]

    /// One row: a transaction, or one part of a split one.
    public struct Row: Equatable, Sendable {
        public var date: Day
        public var account: String
        public var payee: String
        /// This row's part, + in and − out. The parts of a transaction add up to `total`.
        public var amount: Cents
        public var category: String
        public var line: String
        public var quantity: Double?
        public var unit: String
        public var memo: String
        public var transfer: Bool
        public var total: Cents
        public var bankBalance: Cents?
        public var foreignAmount: String
        public var scheduledItem: String
        public var needsReview: Bool
        /// "Imported" or "Typed in".
        public var source: String
        public var transactionID: UUID
    }

    /// Every transaction, by date, then account in the app's order, then as recorded. A split one's lines come
    /// first and what they leave over last; a part of nothing is left out unless it's the whole transaction.
    public static func rows(_ data: AppData) -> [Row] {
        let accountOrder = Dictionary(data.accounts.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        let sorted = data.transactions.enumerated().sorted { a, b in
            if a.element.date != b.element.date { return a.element.date < b.element.date }
            let (x, y) = (accountOrder[a.element.accountID] ?? Int.max, accountOrder[b.element.accountID] ?? Int.max)
            return x != y ? x < y : a.offset < b.offset
        }.map(\.element)
        return sorted.flatMap { t in
            t.allocations.map { part in
                Row(date: t.date, account: data.account(t.accountID)?.name ?? "", payee: t.payee, amount: part.amount,
                    category: data.path(of: part.categoryID), line: part.line?.name ?? "", quantity: part.line?.quantity,
                    unit: part.line?.unit ?? "", memo: t.memo, transfer: t.isTransfer, total: t.amount,
                    bankBalance: t.bankBalance, foreignAmount: t.foreignAmount ?? "", scheduledItem: data.rule(t.ruleID)?.name ?? "",
                    needsReview: t.needsReview, source: t.isManual ? "Typed in" : "Imported", transactionID: t.id)
            }
        }
    }

    /// The file: a header, then `rows`, with commas, quotes where needed and Windows line ends, as spreadsheets expect.
    public static func text(_ data: AppData) -> String {
        let lines = [header.map(quoted)] + rows(data).map(cells)
        return byteOrderMark + lines.map { $0.joined(separator: ",") }.joined(separator: lineEnd) + lineEnd
    }

    /// "Financy transactions 2026-12-07.csv"
    public static func fileName(today: Day) -> String { "Financy transactions \(today).csv" }

    static func cells(_ r: Row) -> [String] {
        let text = [r.account, r.payee, r.category, r.line, r.unit, r.memo, r.foreignAmount, r.scheduledItem].map(safe)
        return [r.date.description, text[0], text[1], plain(r.amount), text[2], text[3], r.quantity.map(number) ?? "", text[4],
                text[5], yes(r.transfer), plain(r.total), r.bankBalance.map(plain) ?? "", text[6], text[7], yes(r.needsReview),
                r.source, r.transactionID.uuidString].map(quoted)
    }

    /// Dollars with a dot and two decimals, no sign for money in and a hyphen for money out: "-12.34".
    public static func plain(_ c: Cents) -> String {
        let cents = c.magnitude % 100
        return (c < 0 ? "-" : "") + "\(c.magnitude / 100)." + (cents < 10 ? "0" : "") + "\(cents)"
    }

    static func number(_ q: Double) -> String {
        q == q.rounded() && q.magnitude < 1e15 ? String(Int(q)) : String(q)
    }

    static func yes(_ b: Bool) -> String { b ? "Yes" : "No" }

    static func safe(_ s: String) -> String {
        guard let first = s.unicodeScalars.first, formulaStarts.contains(first) else { return s }
        return "'" + s
    }

    static func quoted(_ s: String) -> String {
        guard s.unicodeScalars.contains(where: needsQuotes.contains) else { return s }
        return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
