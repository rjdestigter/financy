import Foundation

/// Reads OFX and QFX statements, which nearly every Canadian bank and credit union can export ("Money",
/// "Quicken" or "Quickbooks" download). Both the older tagged form, where a value has no closing tag
/// (`<TRNAMT>-12.34`), and the XML form are read the same way.
///
/// What comes out:
/// - `accountText` is the account type and number, so an account's import key (its last digits) finds it.
/// - Each row carries the bank's own transaction id, so a second download that overlaps the first adds nothing.
/// - The statement's closing balance goes on the newest row, with the day it is as of, which is how the import
///   sets the account's balance. The file's sign is kept: money owed on a card or loan is negative, as OFX says
///   and as accounts store it.
/// - A statement with no transactions, from a quiet month, gives its closing balance alone (`ParsedRow.balanceOnly`).
public enum OFX {
    public static func looksLike(_ text: String) -> Bool {
        let head = text.prefix(4000).uppercased()
        return head.contains("<OFX>") || head.contains("OFXHEADER")
    }

    /// "QFX" when the file has Intuit's additions, otherwise "OFX".
    public static func formatName(_ text: String) -> String {
        text.range(of: "<INTU.", options: .caseInsensitive) != nil ? "QFX" : "OFX"
    }

    private struct Statement {
        var card = false
        var accountID = "", accountType = ""
        var transactions: [[String: String]] = []
        var balance: Cents?
        /// The balance's date as written: read once the statement's rows are, so a day that doesn't exist refuses the file.
        var balanceDate: String?
    }

    public static func read(_ text: String) throws -> [ParsedRow] {
        var statements: [Statement] = []
        var statement: Statement?
        var transaction: [String: String]?
        var inAccount = false, inBalance = false
        // Inside a transaction, the account or payee it went to has fields of its own (another ACCTID, a NAME).
        var nested = 0

        func endTransaction() {
            if let t = transaction { statement?.transactions.append(t) }
            transaction = nil; nested = 0
        }
        func endStatement() {
            endTransaction()
            if let s = statement { statements.append(s) }
            statement = nil; inAccount = false; inBalance = false
        }

        // A value: a tag followed by text.
        func field(_ tag: String, _ value: String) {
            guard !value.isEmpty else { return }
            if transaction != nil {
                // A payee's name stands in when the transaction has none of its own.
                if (nested == 0 || tag == "NAME"), transaction?[tag] == nil { transaction?[tag] = value }
            } else if inAccount {
                if tag == "ACCTID" { statement?.accountID = value }
                if tag == "ACCTTYPE" { statement?.accountType = value }
            } else if inBalance {
                if tag == "BALAMT" { statement?.balance = amount(value) }
                if tag == "DTASOF" { statement?.balanceDate = value }
            }
        }
        for piece in unwrapped(text).split(separator: "<", omittingEmptySubsequences: true) {
            guard let close = piece.firstIndex(of: ">") else { continue }
            // The tag's name, without any attributes the XML form adds.
            var tag = String(piece[..<close]).trimmingCharacters(in: .whitespaces).uppercased()
            if tag.hasPrefix("?") || tag.hasPrefix("!") || tag.hasSuffix("/") { continue }
            tag = String(tag.split(whereSeparator: \.isWhitespace).first ?? "")
            let value = decode(String(piece[piece.index(after: close)...]))
            let closing = tag.hasPrefix("/")
            if closing { tag.removeFirst() }

            switch tag {
            case "STMTRS", "CCSTMTRS":
                endStatement()
                if !closing { statement = Statement(card: tag == "CCSTMTRS") }
            case "BANKACCTFROM", "CCACCTFROM":
                inAccount = !closing
            case "LEDGERBAL":
                inBalance = !closing
            case "STMTTRN":
                endTransaction()
                if !closing && statement != nil { transaction = [:] }
            case "BANKACCTTO", "CCACCTTO", "PAYEE":
                if transaction != nil { nested += closing ? -1 : 1 }
            default:
                if !closing { field(tag, value) }
            }
        }
        endStatement()

        var rows: [ParsedRow] = []
        for s in statements {
            let type = s.card ? "Card" : s.accountType.capitalized
            let account = [type, s.accountID].filter { !$0.isEmpty }.joined(separator: " ")
            var seen: [String: Int] = [:]
            var mine: [ParsedRow] = []
            let balanceDate = try s.balance == nil ? nil
                : s.balanceDate.map { try ImportError.day(day($0), written: $0, row: "The balance") }
            for t in s.transactions {
                guard let cents = t["TRNAMT"].flatMap(amount) else { continue }
                let words = (t["NAME"] ?? t["MEMO"] ?? t["TRNTYPE"] ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
                let written = t["DTPOSTED"] ?? t["DTUSER"] ?? ""
                let named = words.isEmpty ? "A transaction" : "The \(words) transaction"
                let date = try ImportError.day(day(written), written: written, row: named)
                var row = ParsedRow(accountText: account.isEmpty ? "OFX" : account, date: date, description: words, amount: cents)
                // The bank's id keeps a transaction from being added twice. Without one, the row's own details do.
                let own = t["FITID"] ?? "\(date)|\(cents)|\(words)"
                let n = seen[own, default: 0]; seen[own] = n + 1
                row.externalID = "ofx|\(s.accountID)|\(own)" + (n > 0 ? "|\(n)" : "")
                mine.append(row)
            }
            guard !mine.isEmpty else {
                // A quiet month: no transactions, but a closing balance and its day still say where the account stands.
                // Transactions that couldn't be read aren't a quiet month: those leave the statement out.
                if s.transactions.isEmpty, let balance = s.balance, let balanceDate {
                    var row = ParsedRow(accountText: account.isEmpty ? "OFX" : account, date: balanceDate, description: "",
                                        amount: 0, balance: balance, index: rows.count)
                    row.balanceDate = balanceDate
                    row.balanceOnly = true
                    rows.append(row)
                }
                continue
            }
            // Rows are numbered newest first, whichever way the bank wrote them.
            let oldestFirst = mine.first!.date <= mine.last!.date
            for i in mine.indices { mine[i].index = rows.count + (oldestFirst ? mine.count - 1 - i : i) }
            // The closing balance goes on the newest row it covers, the newest one on or before the day it is as
            // of, and keeps that day: it can be later than the last transaction. A balance from before every row
            // here isn't the balance after any of them, so it's left out.
            let covered = mine.indices.filter { i in balanceDate.map { mine[i].date <= $0 } ?? true }
            if let balance = s.balance, let newest = covered.min(by: { (mine[$0].date, -mine[$0].index) > (mine[$1].date, -mine[$1].index) }) {
                mine[newest].balance = balance
                mine[newest].balanceDate = balanceDate
            }
            rows += mine
        }
        guard !rows.isEmpty else { throw ImportError.empty }
        return rows
    }

    /// "20261204120000.000[-7:MST]" → December 4, 2026.
    public static func day(_ s: String) -> Day? {
        let digits = s.prefix(8)
        guard digits.count == 8, digits.allSatisfy(\.isNumber),
              let y = Int(digits.prefix(4)), let m = Int(digits.dropFirst(4).prefix(2)), let d = Int(digits.suffix(2)),
              (1...12).contains(m), (1...Day.daysIn(y, m)).contains(d) else { return nil }
        return Day(y, m, d)
    }

    /// "-12.34", "+1,234.56", and "12,34" as some French-language exports write it.
    public static func amount(_ s: String) -> Cents? {
        var t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\u{00A0}", with: "").replacingOccurrences(of: " ", with: "")
        if t.hasPrefix("+") { t.removeFirst() }
        if t.contains(",") && !t.contains(".") { t = t.replacingOccurrences(of: ",", with: ".") }
        return Money.parse(t)
    }

    /// The XML form may wrap a value as <![CDATA[ … ]]> so it can hold < and &. Those become plain values here.
    static func unwrapped(_ text: String) -> String {
        guard text.contains("<![CDATA[") else { return text }
        var out = "", rest = Substring(text)
        while let open = rest.range(of: "<![CDATA[") {
            out += rest[..<open.lowerBound]
            let body = rest[open.upperBound...]
            let end = body.range(of: "]]>")
            out += body[..<(end?.lowerBound ?? body.endIndex)]
                .replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            rest = end.map { body[$0.upperBound...] } ?? ""
        }
        return out + rest
    }

    /// Trims a value and turns its character references back into characters, in one pass, so text that was
    /// itself escaped ("&amp;lt;", or anything inside CDATA) is decoded once and no further. An "&" that doesn't
    /// start a reference, as in "A&W", is left as it is.
    static func decode(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.contains("&") else { return t }
        var out = "", rest = Substring(t)
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            let after = rest[rest.index(after: amp)...]
            if let semi = after.prefix(10).firstIndex(of: ";"), let character = reference(after[..<semi]) {
                out.append(character)
                rest = after[after.index(after: semi)...]
            } else {
                out.append("&")
                rest = after
            }
        }
        return out + rest
    }

    private static let named: [String: Character] = ["lt": "<", "gt": ">", "amp": "&", "quot": "\"", "apos": "'", "nbsp": " "]

    /// What "&name;" stands for: a named reference, or a numbered one in decimal ("#201") or hexadecimal ("#x2019").
    private static func reference(_ name: Substring) -> Character? {
        guard name.hasPrefix("#") else { return named[name.lowercased()] }
        let digits = name.dropFirst()
        let hex = digits.hasPrefix("x") || digits.hasPrefix("X")
        guard let code = UInt32(hex ? digits.dropFirst() : digits, radix: hex ? 16 : 10), code != 0 else { return nil }
        // 128 to 159 aren't printable characters. Exports that use them mean the Windows-1252 ones (146 is ’).
        if (0x80...0x9F).contains(code) { return String(data: Data([UInt8(code)]), encoding: .windowsCP1252)?.first }
        return Unicode.Scalar(code).map(Character.init)
    }
}
