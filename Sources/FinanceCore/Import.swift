import Foundation

/// One row read from a bank export, before it's matched to an account.
public struct ParsedRow: Hashable, Sendable {
    public var accountText: String
    public var date: Day
    public var description: String
    public var amount: Cents
    public var balance: Cents?
    /// The day `balance` is as of, when the source says and it isn't simply the row's own date: a statement's
    /// closing balance can be dated after its last transaction.
    public var balanceDate: Day? = nil
    /// Position in the file, used to order same-day rows (exports are newest first).
    public var index: Int
    /// Set when the row comes from a sync rather than a file: the account it's in, and how to file it when no
    /// payee rule does.
    public var accountID: UUID? = nil
    /// The source's own id for the row, which keeps it from being added twice. A sync's ids are unique on their
    /// own. A file's (an OFX statement's) are only unique within one account, so the import keeps them apart by
    /// the account the row lands in.
    public var externalID: String? = nil
    public var categoryID: UUID? = nil
    public var isTransfer = false
    /// A statement's closing balance with no transactions beside it (a quiet month): it can only move the account's
    /// balance to a later day, and is never added as a transaction. Its `date` is the day the balance is as of.
    public var balanceOnly = false

    public init(accountText: String, date: Day, description: String, amount: Cents, balance: Cents? = nil, index: Int = 0) {
        self.accountText = accountText; self.date = date; self.description = description; self.amount = amount
        self.balance = balance; self.index = index
    }
}

public enum ImportError: Error, LocalizedError {
    case unrecognized(String)
    case empty
    /// The file is laid out the way several accounts' statements are, and doesn't say which it's for.
    case severalAccounts([String])
    /// The file is a CSV whose layout was worked out, but not for certain: these are what couldn't be settled.
    case unsure(Set<CSVMapping.Doubt>)
    /// A CSV with one column of amounts, all else settled, that doesn't say whether its positive amounts are money in:
    /// the person is asked (`importStatement`'s `positiveIsMoneyIn`).
    case whichWayIn
    /// A row with an amount is dated on a day that doesn't exist. `row` names it: "Row 3", or a transaction's name.
    case notADate(row: String, date: String)
    public var errorDescription: String? {
        switch self {
        case .notADate(let row, let date) where date.isEmpty: "\(row) has no date, so nothing was imported from this file."
        case .notADate(let row, let date): "\(row)'s date, \(date), isn't a real date, so nothing was imported from this file."
        case .unrecognized(let why): "This file isn't a format the app knows yet. \(why)"
        case .unsure(let doubts): SetupDraft.problem(for: doubts)
        case .whichWayIn: "Financy can't tell whether the positive amounts in this file are money in or money out. "
            + "Drop it on the window to say which."
        case .empty: "The file has no transactions in it."
        case .severalAccounts(let names): "This file could be for \(names.joined(separator: " or ")): their statements are laid out the same way, and it doesn't say which account it's from."
        }
    }
}

extension ImportError {
    /// A bank file row's date, read by its reader, or the file refused: a row with an amount is never left out or
    /// put on another day because its date doesn't exist.
    static func day(_ day: Day?, written: String, row: @autoclosure () -> String) throws -> Day {
        guard let day else { throw ImportError.notADate(row: row(), date: written) }
        return day
    }
}

public enum CSV {
    /// RFC 4180-ish parser: quoted fields, escaped quotes, CRLF. Some banks separate with a semicolon or a tab.
    public static func parse(_ text: String, separator: Unicode.Scalar = ",") -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = ""
        var inQuotes = false
        var it = text.unicodeScalars.makeIterator()
        var pending: Unicode.Scalar? = nil
        func next() -> Unicode.Scalar? { if let p = pending { pending = nil; return p }; return it.next() }
        while let c = next() {
            if inQuotes {
                if c == "\"" {
                    if let n = it.next() {
                        if n == "\"" { field.unicodeScalars.append("\"") } else { inQuotes = false; pending = n }
                    } else { inQuotes = false }
                } else { field.unicodeScalars.append(c) }
            } else {
                switch c {
                case "\"": inQuotes = true
                case separator: row.append(field); field = ""
                case "\n": row.append(field); rows.append(row); row = []; field = ""
                case "\r": break
                default: field.unicodeScalars.append(c)
                }
            }
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows.filter { !($0.count == 1 && $0[0].trimmingCharacters(in: .whitespaces).isEmpty) }
    }
}

public enum BankFormats {
    /// The text of an export, however the bank saved it: UTF-8 (with or without a byte-order mark), UTF-16 with
    /// one, or Windows-1252, which older exports use for accents and curly quotes. Nil when it isn't text.
    public static func text(from data: Data) -> String? {
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { return String(data: data.dropFirst(3), encoding: .utf8) }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16) }
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        // Windows-1252 leaves a few bytes undefined; Latin-1 reads anything.
        return String(data: data, encoding: .windowsCP1252) ?? String(data: data, encoding: .isoLatin1)
    }

    /// Detects the format and returns rows. `accounts` are the ones whose saved CSV layouts may be tried.
    public static func read(_ text: String, accounts: [Account] = []) throws -> (format: String, rows: [ParsedRow]) {
        if OFX.looksLike(text) { return (OFX.formatName(text), try OFX.read(text)) }
        let table = CSV.parse(text)
        guard let first = table.first else { throw ImportError.empty }
        let header = first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        if header.contains("fullaccount") && header.contains("debitamount") {
            return (accountColumnFormat, try withAccountColumn(table))
        }
        // A layout someone confirmed for one of their accounts comes before the reader for files with no headings, which takes any file
        // that starts with a date.
        if let rows = try saved(text, accounts) { return ("CSV", rows) }
        if let rows = headerless(table) { return (headerlessFormat, rows) }
        throw ImportError.unrecognized("Supported now: OFX or QFX from any bank (often called a Money, Quicken or Quickbooks download), and CSV downloads.")
    }

    /// The file's rows, read with a layout saved on one of the accounts, when one fits. A layout with a column
    /// that names the account leaves finding it to the import keys, as with any statement. One without belongs to
    /// the account it's saved on; when it's saved on several, the file can't say which it's for.
    static func saved(_ text: String, _ accounts: [Account]) throws -> [ParsedRow]? {
        var fits: [(account: Account, mapping: CSVMapping, rows: [ParsedRow])] = []
        for account in accounts {
            guard let mapping = account.csvMapping, let rows = try mapping.rows(from: text) else { continue }
            fits.append((account, mapping, rows))
        }
        // A layout that reads the account from the file comes first: what the file says about whose rows these
        // are counts for more than which account a layout happens to be kept with. It isn't used for another
        // account's rows alone: that account's file may count its amounts the other way.
        func forItsAccount(_ fit: (account: Account, mapping: CSVMapping, rows: [ParsedRow])) -> Bool {
            let owners = Importer.owners(of: fit.rows, among: accounts)
            let reached = Set(fit.rows.compactMap { owners[$0.accountText] })
            return reached.isEmpty || reached.contains(fit.account.id)
        }
        if let named = fits.first(where: { $0.mapping.account != nil && forItsAccount($0) }) { return named.rows }
        fits.removeAll { $0.mapping.account != nil }
        guard let one = fits.first else { return nil }
        guard fits.count == 1 else { throw ImportError.severalAccounts(fits.map(\.account.name)) }
        return one.rows.map { var row = $0; row.accountID = one.account.id; return row }
    }

    static let accountColumnFormat = "Bank CSV"

    /// Whether every row of a file with an account column that has anything in it is long enough to be read: one
    /// that stops short is skipped by `withAccountColumn`, so the file is more than its rows say.
    static func everyRowRead(_ table: [[String]]) -> Bool {
        guard let header = table.first else { return false }
        let h = header.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        let needed = ["fullaccount", "date", "description", "debitamount", "creditamount"].compactMap { h.firstIndex(of: $0) }
        guard needed.count == 5, let last = needed.max() else { return false }
        return table.dropFirst().allSatisfy { r in
            r.count > last || r.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty }
        }
    }

    /// "FullAccount",Date,"Description","ChequeNumber","DebitAmount","CreditAmount","Balance"
    static func withAccountColumn(_ table: [[String]]) throws -> [ParsedRow] {
        let h = table[0].map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        func col(_ n: String) -> Int? { h.firstIndex(of: n) }
        guard let ia = col("fullaccount"), let id = col("date"), let ides = col("description"),
              let idr = col("debitamount"), let icr = col("creditamount") else { throw ImportError.unrecognized("Missing columns.") }
        let ib = col("balance")
        var out: [ParsedRow] = []
        for (i, r) in table.dropFirst().enumerated() where r.count > max(ia, id, ides, idr, icr) {
            let dateText = r[id].split(separator: " ").first.map(String.init) ?? ""
            let debit = Money.parse(r[idr]), credit = Money.parse(r[icr])
            let read = CSVText.day(dateText, order: .monthFirst)
            guard read != nil || debit != nil || credit != nil else { continue }
            let date = try ImportError.day(read, written: dateText, row: "Row \(i + 2)")
            out.append(ParsedRow(accountText: r[ia], date: date,
                                 description: r[ides].split(whereSeparator: \.isWhitespace).joined(separator: " "),
                                 amount: (credit ?? 0) - (debit ?? 0),
                                 balance: ib.flatMap { r.count > $0 ? Money.parse(r[$0]) : nil }, index: i))
        }
        return out
    }

    static let headerlessFormat = "Bank CSV without headings"
    /// What the reader for files with no headings calls the account of a file with no account column, or an empty
    /// one: a chequing or savings download. It stands in for a name, and two accounts' files both get it, so it's
    /// never kept as an account's import key.
    static let headerlessUnnamed = "Bank download"

    /// A file with no headings, read only when every row of it is laid out this way: a real date written year first,
    /// words for the description, money out and money in with at most one of them filled and neither negative, and
    /// in a fifth column, if any, the account, which isn't an amount or a running balance. A file laid out another way
    /// (a running balance, one signed amount, the day first) is left to the guess, which reads each of those right.
    /// 2026-12-04,COFFEE SHOP,12.00,,4000********1234  (debit = charge, credit = payment)
    static func headerless(_ table: [[String]]) -> [ParsedRow]? {
        func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespaces) }
        var rows: [ParsedRow] = [], fifths: [String] = []
        for (i, r) in table.enumerated() {
            // Written year first, as `Day(iso:)` reads it, and a date `CSVText.day` reads the same.
            guard (4...5).contains(r.count), let day = Day(iso: r[0]), CSVText.day(r[0]) == day, CSVText.number(r[1]) == nil,
                  let out = headerlessMoney(r[2]), let into = headerlessMoney(r[3]), out == 0 || into == 0 else { return nil }
            let fifth = r.count == 5 ? trimmed(r[4]) : ""
            // An account is a name or a number, never an amount with a decimal point.
            if let n = CSVText.number(fifth), n.decimals > 0 { return nil }
            fifths.append(fifth)
            rows.append(ParsedRow(accountText: fifth.isEmpty ? headerlessUnnamed : r[4], date: day,
                                  description: r[1].split(whereSeparator: \.isWhitespace).joined(separator: " "),
                                  amount: into - out, balance: nil, index: i))
        }
        guard !rows.isEmpty else { return nil }
        // Whole numbers that run with the amounts are a balance, not an account.
        let numbers = fifths.map { CSVText.amount($0) }
        return numbers.contains(nil) || CSVMapping.run(rows.map(\.amount), numbers, oldestFirst: nil) == nil ? rows : nil
    }

    /// A money cell of a file with no headings: 0 when empty, nil when it holds anything but an amount that isn't negative.
    static func headerlessMoney(_ s: String) -> Cents? {
        s.trimmingCharacters(in: .whitespaces).isEmpty ? 0 : Money.parse(s).flatMap { $0 >= 0 ? $0 : nil }
    }
}

public struct ImportOutcome: Sendable {
    public var record: ImportRecord
    public var unknownAccounts: [String]
    /// Accounts whose balance the file moved to a later day, or gave its first, rows added or not.
    public var laterBalances: Set<UUID> = []
}

/// The transactions a file's rows are checked against as they're taken one by one, so a row that's there already
/// isn't added again.
struct KnownRows {
    enum Found { case imported, read, new(hash: String) }
    private let existing: Set<String>
    private var seenInFile: [String: Int] = [:]
    // What an assistant read off a statement for these accounts (`add_statement`). A file's row for the same
    // day and amount is the same transaction in the bank's own words, and isn't added beside it.
    private var read: [String: Int] = [:], seenPairs: [String: Int] = [:]

    init(_ transactions: [Transaction]) {
        existing = Set(transactions.compactMap(\.importHash))
        for t in transactions where Importer.wasRead(t) { read[Importer.pair(t.accountID, t.date, t.amount), default: 0] += 1 }
    }

    mutating func look(up row: ParsedRow, in account: UUID) -> Found {
        let base = "\(account)|\(row.date)|\(row.description)|\(row.amount)|\(row.balance.map(String.init) ?? "-")"
        let n = seenInFile[base, default: 0]; seenInFile[base] = n + 1
        // A file's ids can repeat from one bank or account to the next, so they count only within the account.
        let hash = row.externalID.map { row.accountID == nil ? "ext|\(account)|\($0)" : "ext|\($0)" } ?? "\(base)|\(n)"
        if existing.contains(hash) { return .imported }
        if !read.isEmpty, row.externalID?.hasPrefix(Importer.readMark) != true {
            let key = Importer.pair(account, row.date, row.amount)
            let nth = seenPairs[key, default: 0]
            seenPairs[key] = nth + 1
            if nth < read[key, default: 0] { return .read }
        }
        return .new(hash: hash)
    }
}

public enum Importer {
    /// Adds rows to `data`: skips duplicates, files them with payee rules, matches scheduled items,
    /// and updates balances from the bank's own running balance.
    public static func apply(_ rows: [ParsedRow], fileName: String, to data: inout AppData, today: Day) -> ImportOutcome {
        var record = ImportRecord(fileName: fileName)
        var unknown = Set<String>()
        var known = KnownRows(data.transactions)
        let oldest = min(today.year - 3, rows.map(\.date.year).min() ?? today.year)
        let cal = BusinessCalendar(years: (oldest - 1)...(max(today.year, rows.map(\.date.year).max() ?? today.year) + 1), settings: data.settings)
        var touched = Set<UUID>()
        // Accounts whose rows in the file were all imported before: only a later balance than theirs is taken.
        var onlyKnown = Set<UUID>()
        var laterBalances = Set<UUID>()
        var newTx: [Transaction] = []

        let owners = owners(of: rows, among: data.accounts)
        // The file's new rows, oldest first, with the account each goes to.
        var fresh: [(row: ParsedRow, account: Account, hash: String)] = []
        for row in rows.sorted(by: { ($0.date, -$0.index) < ($1.date, -$1.index) }) {
            guard let id = row.accountID ?? owners[row.accountText], let acct = data.account(id) else { unknown.insert(row.accountText); continue }
            // A balance with no rows is taken as a file of rows imported before is: only when it's later.
            if row.balanceOnly { onlyKnown.insert(acct.id); continue }
            switch known.look(up: row, in: acct.id) {
            // A file of rows already imported still gives the account a balance, if it's a newer one than it has.
            case .imported: record.duplicates += 1; onlyKnown.insert(acct.id)
            // The file's balance still counts for the account, even when all its rows were read already.
            case .read: record.duplicates += 1; touched.insert(acct.id)
            case .new(let mark): fresh.append((row, acct, mark))
            }
        }
        let typedIn = typedInPairs(fresh.map { ($0.row, $0.account.id) }, in: data)
        // Entries you typed in that a statement row now stands for.
        var replaced = Set(typedIn.values.map(\.id))

        for (i, (row, acct, hash)) in fresh.enumerated() {
            var t = Transaction(accountID: acct.id, date: row.date, payee: row.description, amount: row.amount,
                                bankBalance: row.balance, importHash: hash, bankDescription: row.description)
            // The first rule that fits and says where it goes files it, as Re-apply does. A new name for the payee
            // comes from the first that fits.
            let fitting = data.payeeRules.filter { $0.matches(row.description, accountID: acct.id) }
            let byRule = fitting.first(where: \.files)
            if let pr = byRule {
                t.categoryID = pr.categoryID
                t.isTransfer = pr.isTransfer
            }
            if let n = fitting.first?.renameTo { t.payee = n; t.memo = row.description }
            if t.categoryID == nil && !t.isTransfer { t.categoryID = row.categoryID; t.isTransfer = row.isTransfer }
            if acct.kind == .mortgage { t.isTransfer = true }
            // The statement's copy replaces one you typed in, and keeps how you filed it.
            if let m = typedIn[i] {
                // Filed by you (a category, or a transfer, which has none), it stays filed that way.
                if m.categoryID != nil || m.isTransfer {
                    t.categoryID = m.categoryID
                    t.isTransfer = m.isTransfer || acct.kind == .mortgage
                }
                t.takeLink(from: m)
                t.recordedAt = m.recordedAt
                t.pairID = m.pairID
                t.lines = m.lines
                t.receiptID = m.receiptID
                if !m.memo.isEmpty { t.memo = m.memo }
                // A receipt matched to the typed-in entry moves to the statement's copy.
                if let k = data.receipts?.firstIndex(where: { $0.transactionID == m.id }) { data.receipts![k].transactionID = t.id }
            }
            if t.ruleID == nil {
                // Entries you or the app recorded don't hold their payment against the statement: its copy is the real one.
                // Entries paired with a later row still hold their payment: that row takes it over.
                let waiting = typedIn.filter { $0.key > i }.map(\.value)
                match(&t, in: data, calendar: cal,
                      already: data.transactions.filter { !replaced.contains($0.id) && !$0.isManual } + newTx + waiting)
                // The statement's copy of a payment already recorded (by you, or by the app from the estimate) replaces
                // it even when the amount differs, so it isn't counted twice.
                if let s = t.settlement,
                   let m = data.transactions.first(where: { $0.isManual && $0.accountID == acct.id && $0.settles(s.key, on: s.nominal)
                                                            && !replaced.contains($0.id) }) {
                    replaced.insert(m.id)
                    t.categoryID = m.categoryID ?? t.categoryID
                    t.pairID = m.pairID
                    // Its lines only still fit when they add up to what was actually paid.
                    if t.lines == nil, let ls = m.lines, ls.reduce(0, { $0 + $1.amount }) == abs(t.amount) { t.lines = ls; t.receiptID = m.receiptID }
                    if !m.memo.isEmpty { t.memo = m.memo }
                    if let k = data.receipts?.firstIndex(where: { $0.transactionID == m.id }) { data.receipts![k].transactionID = t.id }
                }
            }
            if t.categoryID == nil, !t.isTransfer, let r = data.rule(t.ruleID) { t.categoryID = r.categoryID }
            t.needsReview = !t.isFiled
            // A payee rule's filing waits for a look, unless you filed it when you typed it in, or it's a scheduled
            // payment or a mortgage's, which were settled when they were set up.
            if byRule != nil, t.isFiled, t.ruleID == nil, acct.kind != .mortgage,
               !(typedIn[i]?.isFiled ?? false) { t.awaitReview() }
            if t.ruleID != nil { record.matched += 1 }
            if t.needsReview { record.needsReview += 1 }
            newTx.append(t)
            touched.insert(acct.id)
            record.firstDay = min(record.firstDay ?? row.date, row.date)
            record.lastDay = max(record.lastDay ?? row.date, row.date)
        }
        data.transactions.removeAll { replaced.contains($0.id) }
        data.transactions.append(contentsOf: newTx)
        record.added = newTx.count
        // A payment matched to a scheduled transfer is a move between accounts, and so is its other side.
        record.needsReview -= data.fileScheduledTransfers(among: Set(newTx.map(\.id)))
        record.replacedManual = replaced.count
        let receipts = data.matchWaitingReceipts()
        if receipts > 0 { record.receiptsMatched = receipts }

        onlyKnown.subtract(touched)
        // Bank-reported balances win: the newest row (first in file order on its day) is the balance now.
        for id in touched.union(onlyKnown) {
            guard let idx = data.accounts.firstIndex(where: { $0.id == id }) else { continue }
            let mine = rows.filter { ($0.accountID ?? owners[$0.accountText]) == id }
            guard let newest = newestBalance(in: mine, today: today), let b = newest.balance else { continue }
            let asOf = balanceDay(of: newest, today: today)
            // An account made with no balance (`add_account`) takes the first one a file gives, however old, unless
            // one has been set since.
            let waiting = data.accounts[idx].waitingForBalance == true && data.accounts[idx].balanceSetAt == nil
            // The mortgage's account goes by the day its balance was known, which can be after the day it's held as of.
            let known = data.mortgage.flatMap { $0.accountID == id ? data.mortgageBalanceKnown($0) : nil }
            let since = max(data.accounts[idx].balanceDate, known ?? data.accounts[idx].balanceDate)
            // Rows all imported before, or a balance with no rows, as of the day it already has: the same file
            // again, which changes nothing.
            if onlyKnown.contains(id) || newest.balanceOnly, asOf <= since, !waiting { continue }
            if asOf >= since || waiting {
                if onlyKnown.contains(id) { touched.insert(id) }
                if asOf > data.accounts[idx].balanceDate || waiting { laterBalances.insert(id) }
                data.accounts[idx].balance = b
                data.accounts[idx].balanceDate = asOf
                data.accounts[idx].balanceSetAt = Date()
                data.accounts[idx].waitingForBalance = nil
                if data.mortgage?.accountID == id, asOf >= data.mortgage!.balanceDate {
                    data.mortgage!.balance = -b
                    data.mortgage!.balanceDate = asOf
                    data.mortgage!.balanceKnown = asOf
                }
            }
        }
        let recorded = touched.compactMap { data.account($0) }
        record.accountNames = recorded.map(\.name).sorted()
        record.accountIDs = recorded.map(\.id).sorted { $0.uuidString < $1.uuidString }
        if record.added == 0 && record.duplicates == 0 && !unknown.isEmpty {
            record.problem = "No account matched. Set an import key on the account (e.g. “cheq-0” or the card's last 4 digits)."
        }
        // Mortgage payments are split into interest, principal and property tax; the mortgage statement's balances
        // give the bank's exact interest.
        data.splitMortgagePayments()
        data.applyPayStatements()
        data.imports.insert(record, at: 0)
        return ImportOutcome(record: record, unknownAccounts: unknown.sorted(), laterBalances: laterBalances)
    }

    /// The most days a statement row may be from an entry you typed in for it to stand for that entry.
    public static let typedInWithin = 7

    /// Which typed-in entry each of a file's new rows replaces, by the row's place in `rows`: same account and amount,
    /// at most `typedInWithin` days apart. Paired across the whole file, nearest first, then a row naming the entry's
    /// payee or item, so an earlier row of the same amount can't take the entry from its own statement copy.
    static func typedInPairs(_ rows: [(row: ParsedRow, account: UUID)], in data: AppData) -> [Int: Transaction] {
        struct Key: Hashable { var account: UUID; var amount: Cents }
        let typed = Array(data.transactions.enumerated().filter { $0.element.isManual })
        let byKey = Dictionary(grouping: typed) { Key(account: $0.element.accountID, amount: $0.element.amount) }
        func names(_ m: Transaction, _ text: String) -> Bool {
            let words = [m.payee] + matchText(of: m.ruleID, in: data)
            return words.contains { !$0.isEmpty && text.localizedCaseInsensitiveContains($0) }
        }
        var options: [(days: Int, unnamed: Bool, row: Int, entry: Int)] = []
        for (r, (row, account)) in rows.enumerated() {
            for (e, m) in byKey[Key(account: account, amount: row.amount)] ?? [] {
                let days = abs(m.date.days(until: row.date))
                if days <= typedInWithin { options.append((days, !names(m, row.description), r, e)) }
            }
        }
        options.sort { ($0.days, $0.unnamed ? 1 : 0, $0.row, $0.entry) < ($1.days, $1.unnamed ? 1 : 0, $1.row, $1.entry) }
        var out: [Int: Transaction] = [:], taken = Set<Int>()
        for o in options where out[o.row] == nil && !taken.contains(o.entry) {
            out[o.row] = data.transactions[o.entry]
            taken.insert(o.entry)
        }
        return out
    }

    /// The words a statement row is matched to a scheduled item by: a recurring item's, or the mortgage's payment or
    /// extra payment's, as `match` reads them.
    static func matchText(of item: UUID?, in data: AppData) -> [String] {
        guard let item else { return [] }
        if let r = data.rule(item) { return r.matchText }
        guard let m = data.mortgage else { return [] }
        if item == m.paymentRuleID { return m.paymentMatchText }
        return m.extras.first { $0.id == item }?.matchText ?? []
    }

    /// The account each account name in these rows goes to: the one whose import key it carries, the longer key first,
    /// then the kind the name says. A tie left, or a key that fits two names in the file, settles nothing: which
    /// account it is has to be said, not guessed. Rows that already say whose they are aren't looked at.
    static func owners(of rows: [ParsedRow], among accounts: [Account]) -> [String: UUID] {
        var out: [String: UUID] = [:]
        for name in Set(rows.filter { $0.accountID == nil }.map(\.accountText)) {
            var fit = accounts.filter { $0.importKey.map { carries(name, key: $0) } ?? false }
            let longest = fit.map { $0.importKey!.count }.max() ?? 0
            fit = fit.filter { $0.importKey!.count == longest }
            if fit.count > 1, let kind = StatementAccounts.kind(of: name) { fit = fit.filter { $0.kind == kind } }
            if fit.count == 1 { out[name] = fit[0].id }
        }
        // The same name written with other capitals or spacing is still one name.
        func plain(_ name: String) -> String { name.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        for names in Dictionary(grouping: out.keys, by: { out[$0] }).values where Set(names.map(plain)).count > 1 {
            for name in names { out[name] = nil }
        }
        return out
    }

    /// Whether a file's account name carries this import key: anywhere in it, ignoring case, or for a key of digits
    /// alone, only where it ends a number, its groups ("5200 1234", "000-444") counted as one number.
    static func carries(_ name: String, key: String) -> Bool {
        guard !key.isEmpty else { return false }
        guard key.allSatisfy(\.isNumber) else { return name.localizedCaseInsensitiveContains(key) }
        func endsNumber(at i: String.Index) -> Bool {
            guard i < name.endIndex else { return true }
            if name[i].isNumber { return false }
            let next = name.index(after: i)
            return !(digitGroupSeparators.contains(name[i]) && next < name.endIndex && name[next].isNumber)
        }
        var from = name.startIndex
        while let found = name.range(of: key, range: from..<name.endIndex) {
            if endsNumber(at: found.upperBound) { return true }
            from = name.index(after: found.lowerBound)
        }
        return false
    }

    /// What a bank writes between a number's groups of digits.
    static let digitGroupSeparators: Set<Character> = [" ", "-"]

    /// The row whose balance is the newest: by the day it's as of, then by the row's own day and place in the file
    /// (newest first). A statement's balance with no rows and one on a row compare by the same day.
    public static func newestBalance(in rows: [ParsedRow], today: Day) -> ParsedRow? {
        rows.filter { $0.balance != nil }.max { a, b in
            (balanceDay(of: a, today: today), a.date, -a.index) < (balanceDay(of: b, today: today), b.date, -b.index)
        }
    }

    /// The day a row's balance is as of: the balance's own date when the statement gives one, but never before
    /// the row and never a day that hasn't come yet.
    static func balanceDay(of row: ParsedRow, today: Day) -> Day {
        if row.balanceOnly { return min(row.date, today) }
        return row.balanceDate.map { max(row.date, min($0, today)) } ?? row.date
    }

    /// Links a transaction to the scheduled occurrence it fulfils.
    static func match(_ t: inout Transaction, in data: AppData, calendar cal: BusinessCalendar, already: [Transaction]) {
        let desc = t.payee.lowercased() + " " + t.memo.lowercased()
        let taken = Settlements(already)
        let window = ProjectionEngine.matchWindowDays
        let from = t.date.adding(days: -window - 3), to = t.date.adding(days: window)

        // A rule's payments are on the days you moved them to, and a row may match either day.
        struct Candidate {
            var key: UUID; var occurrences: (Day, Day) -> [Occurrence]; var expected: (Day) -> Cents; var text: [String]; var loose: Bool
        }
        var cands: [Candidate] = []
        var jobPays: [UUID: [Day: (pay: PayStatement, isStatement: Bool)]] = [:]
        for j in data.jobs { if let id = j.ruleID { jobPays[id] = data.pays(of: j, through: to.adding(days: 40)) } }
        for r in data.rules where r.isActive {
            let side: Bool = r.accountID == t.accountID || (r.direction == .transfer && r.toAccountID == t.accountID && false)
            guard side else { continue }
            var loose: Bool = r.matchesRoughly
            // A utility bill is expected at the bill's amount once it's arrived, otherwise roughly at the estimate.
            let received = r.amountFromBills ? r.billsByPayment(calendar: cal) : [:]
            if r.amountFromBills { loose = true }
            let pays = jobPays[r.id] ?? [:]
            let isPay = !pays.isEmpty
            // A bonus or back pay paid on its own, deposited at its statement's net, is no pay day's.
            if isPay, let job = data.jobs.first(where: { $0.ruleID == r.id }), job.notAPayDays(t.amount, near: t.date) != nil { continue }
            let expected: (Day) -> Cents = { d in
                let a = isPay ? (pays[d]?.pay.net ?? r.amount.amount(on: d)) : r.expectedPayment(on: d, received: received).amount
                return r.direction == .income ? a : -a
            }
            cands.append(Candidate(key: r.id, occurrences: { r.occurrences(from: $0, through: $1, calendar: cal, orPlanned: true) },
                                   expected: expected, text: r.matchText, loose: loose))
        }
        if let m = data.mortgage, m.payFromAccountID == t.accountID {
            cands.append(Candidate(key: m.paymentRuleID, occurrences: { m.paymentSchedule.occurrences(from: $0, through: $1, calendar: cal) },
                                   expected: { -(m.payment(on: $0)?.amount ?? 0) }, text: m.paymentMatchText, loose: false))
            for p in m.extras {
                cands.append(Candidate(key: p.id, occurrences: { p.schedule.occurrences(from: $0, through: $1, calendar: cal) }, expected: { -p.amount.amount(on: $0) },
                                       text: p.matchText, loose: true))
            }
        }

        var best: (key: UUID, nominal: Day, score: Int)?
        for c in cands {
            if !c.text.isEmpty && !c.text.contains(where: { desc.contains($0.lowercased()) }) { continue }
            for o in c.occurrences(from, to) {
                guard !taken.isMatched(c.key, o) else { continue }
                let exp = c.expected(o.nominal)
                guard exp != 0, (exp > 0) == (t.amount > 0) else { continue }
                let diff = abs(abs(exp) - abs(t.amount))
                let tol = c.loose ? max(abs(exp) * 45 / 100, 2_000) : max(abs(exp) / 50, 100)
                guard diff <= tol else { continue }
                // Without description text, only exact amounts within a few days count.
                let away = o.daysAway(from: t.date)
                if c.text.isEmpty && (diff > 0 || away > 3) { continue }
                let score = away * 1000 + diff
                if best == nil || score < best!.score { best = (c.key, o.nominal, score) }
            }
        }
        if let b = best {
            t.settle(.init(key: b.key, nominal: b.nominal))
            // Paying a bill that's arrived: take its lines when the amount is the bill's.
            if !t.isSplit, let r = data.rule(b.key), r.hasBill, let bill = r.billsByPayment(calendar: cal)[b.nominal],
               bill.total == -t.amount {
                t.lines = r.filed(bill.lines)
            }
        }
    }
}

extension AppData {
    /// Files what a scheduled transfer accounts for among the transactions just imported (`new`): the payment
    /// matched to it, and its other side in the account the money goes to (the same amount the other way within
    /// a few days), whichever of the two came in first. Only what isn't filed yet is touched: a transfer that's
    /// given a category keeps it. Returns how many of the new ones no longer need a look.
    mutating func fileScheduledTransfers(among new: Set<UUID>) -> Int {
        let moves = Dictionary(rules.filter { $0.direction == .transfer && $0.toAccountID != nil }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let days = transactions.filter { new.contains($0.id) }.map(\.date)
        guard !moves.isEmpty, let low = days.min(), let high = days.max() else { return 0 }
        var filed = 0
        func file(_ i: Int) {
            // Settled when it was scheduled, so a payee rule's filing of it needs no look.
            if new.contains(transactions[i].id) { transactions[i].markReviewed() }
            guard !transactions[i].isFiled else { return }
            if transactions[i].needsReview && new.contains(transactions[i].id) { filed += 1 }
            transactions[i].isTransfer = true
            transactions[i].needsReview = false
        }
        // Only what's near the days just imported can be a new payment or the other side of one.
        let near = transactions.indices.filter { transactions[$0].date >= low.adding(days: -6) && transactions[$0].date <= high.adding(days: 6) }
        let leaving = near.filter { i in transactions[i].ruleID.map { moves[$0] != nil } ?? false }
            .sorted { (transactions[$0].date, transactions[$0].id.uuidString) < (transactions[$1].date, transactions[$1].id.uuidString) }
        var used = Set<Int>()
        for i in leaving {
            let t = transactions[i]
            guard let to = t.ruleID.flatMap({ moves[$0]?.toAccountID }) else { continue }
            func away(_ k: Int) -> Int { abs(transactions[k].date.days(until: t.date)) }
            // Each payment has one other side, so two transfers of the same amount keep their own: one already
            // filed as a move before any other, then the nearest in time.
            let side = near.filter { transactions[$0].accountID == to && transactions[$0].amount == -t.amount && !used.contains($0) && away($0) <= 3 }
                .min { (transactions[$0].isTransfer ? 0 : 1, away($0)) < (transactions[$1].isTransfer ? 0 : 1, away($1)) }
            if let side { used.insert(side) }
            guard new.contains(t.id) || side.map({ new.contains(transactions[$0].id) }) ?? false else { continue }
            file(i)
            if let side, transactions[side].ruleID == nil { file(side) }
        }
        return filed
    }
}
