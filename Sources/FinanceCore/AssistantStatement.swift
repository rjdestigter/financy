import Foundation

// add_statement: an assistant reads a bank or card statement (a PDF, usually) and hands its rows over. They go in
// the way a dropped file's do (`Importer.apply`), after a guard a file doesn't need: what was read off a page has
// to add up, the opening balance and the rows coming to the closing balance to the cent.

/// A statement as an assistant read it.
public struct ReadStatement: Sendable {
    public struct Row: Sendable, Hashable {
        public var date: Day
        public var description: String
        /// As the account sees it: money in is positive. On a card, a purchase is negative.
        public var amount: Cents
    }

    /// The account's name in the app, or what to call a new one.
    public var accountName: String
    public var kind: AccountKind
    /// The end of the account or card number, four digits at most. The rest is never kept.
    public var lastDigits: String?
    public var from: Day?
    public var to: Day
    /// As the account holds them: what's owed on a card or loan is negative.
    public var opening: Cents
    public var closing: Cents
    public var rows: [Row]

    /// The kinds of account a statement can be for. A mortgage has its own statement and its own screen.
    public static let kinds: [AccountKind] = [.chequing, .savings, .creditCard, .loan]
    /// The most rows taken at once: a year of a busy account.
    public static let mostRows = 3_000
}

/// What adding a statement did.
public struct StatementFiled: Sendable {
    public var account: Account
    /// The account wasn't there, and was made.
    public var made: Bool
    public var added: Int
    public var duplicates: Int
    public var matched: Int
    public var needsReview: Int
    /// The account now shows the statement's closing balance. False when the app has a newer one.
    public var balanceSet: Bool
}

extension Importer {
    /// How a row read by an assistant is marked (in its `externalID`, and so its transaction's import hash), to
    /// tell it from one that came out of a bank's file.
    static let readMark = "read|"

    static func wasRead(_ t: Transaction) -> Bool { t.importHash?.hasPrefix("ext|" + readMark) ?? false }

    /// An account's row on a day for an amount, as the two sources of a statement are held against each other:
    /// a bank's file and a page read by an assistant word the same transaction differently.
    static func pair(_ account: UUID, _ date: Day, _ amount: Cents) -> String { "\(account)|\(date)|\(amount)" }
}

extension AppData {
    /// Reads add_statement's arguments, and holds the statement to its own balances.
    public static func readStatement(_ args: [String: Any], today: Day) throws -> ReadStatement {
        guard let account = args["account"] as? [String: Any],
              let name = (account["name"] as? String)?.trimmingCharacters(in: .whitespaces), !name.isEmpty else {
            throw AssistantError("It needs the account's name, in `account.name`. Nothing was added.")
        }
        let kinds = ReadStatement.kinds.map(\.rawValue).joined(separator: ", ")
        guard let kind = (account["kind"] as? String).flatMap(AccountKind.init(rawValue:)), ReadStatement.kinds.contains(kind) else {
            throw AssistantError("`account.kind` should be one of \(kinds). Nothing was added.")
        }
        // Only the end of the number is ever kept, whatever was sent.
        let digits = String(((account["lastDigits"] as? String) ?? (account["lastDigits"] as? NSNumber)?.stringValue ?? "").filter(\.isNumber).suffix(4))
        guard let to = try assistantDay(args["to"], "to") else { throw AssistantError("It needs the statement's last day, in `to`. Nothing was added.") }
        guard to <= today else { throw AssistantError("The statement ends on \(to.medium), which hasn't come yet (today is \(today.medium)). Check the year. Nothing was added.") }
        let from = try assistantDay(args["from"], "from")
        if let from, from > to { throw AssistantError("`from` (\(from)) is after `to` (\(to)). Nothing was added.") }
        guard let openingGiven = cents(args["openingBalance"]), let closingGiven = cents(args["closingBalance"]) else {
            throw AssistantError("It needs the statement's opening and closing balance. Nothing was added.")
        }
        guard let raw = args["rows"] as? [[String: Any]], !raw.isEmpty else {
            throw AssistantError("It has no transactions. To set what an account holds without any, use set_balance. Nothing was added.")
        }
        guard raw.count <= ReadStatement.mostRows else {
            throw AssistantError("That's \(raw.count) transactions. Add \(ReadStatement.mostRows) or fewer at a time, a statement at a time. Nothing was added.")
        }
        var rows: [ReadStatement.Row] = [], problems: [String] = []
        // A purchase can be dated before the statement it's on begins, but not long before.
        let earliest = (from ?? to.adding(months: -12)).adding(days: -31)
        for (n, x) in raw.enumerated() {
            let text = (x["description"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
            let what = text.isEmpty ? "Row \(n + 1)" : "“\(text)”"
            guard let date = try? assistantDay(x["date"], "date") else { problems.append("\(what) needs a date like 2026-12-15."); continue }
            guard let amount = cents(x["amount"]), amount != 0 else { problems.append("\(what) on \(date) needs an amount, positive for money in and negative for money out."); continue }
            if text.isEmpty { problems.append("Row \(n + 1), on \(date), needs its description as printed."); continue }
            if date > to { problems.append("\(what) is dated \(date), after the statement ends (\(to)).") }
            else if date < earliest { problems.append("\(what) is dated \(date), long before the statement\(from == nil ? " ends" : " begins"). Check the year.") }
            rows.append(.init(date: date, description: text, amount: amount))
        }
        guard problems.isEmpty else { throw AssistantError(problems.prefix(8).joined(separator: " ") + " Nothing was added.") }

        // What's owed is the account's balance below zero.
        let debt = kind.isDebt
        let opening = debt ? -openingGiven : openingGiven, closing = debt ? -closingGiven : closingGiven
        let moved = rows.reduce(0) { $0 + $1.amount }
        guard opening + moved == closing else {
            let reached = debt ? -(opening + moved) : opening + moved
            let off = abs(opening + moved - closing)
            let signs = debt ? "a purchase, fee or interest is negative and a payment or refund positive" : "money in is positive and money out negative"
            throw AssistantError("It doesn't add up: the opening balance of \(Money.format(openingGiven)) and its \(rows.count) transaction\(rows.count == 1 ? "" : "s") come to \(Money.format(reached))\(debt ? " owed" : ""), not the closing balance of \(Money.format(closingGiven)). That's \(Money.format(off)) out. Look for a row that was missed, read twice or misread, and check the signs (\(signs)). Nothing was added.")
        }
        return ReadStatement(accountName: name, kind: kind, lastDigits: digits.isEmpty ? nil : digits, from: from, to: to,
                             opening: opening, closing: closing, rows: rows)
    }

    /// The last four digits of the number a name or statement key ends with: of its last run of four digits or
    /// more, so "cheq 4567", "Visa ••4567" and "4520********4567" all end in 4567, and "45671234" doesn't.
    static func ending(_ text: String?) -> String? {
        var runs: [String] = [], run = ""
        for c in (text ?? "") + " " {
            if c.isNumber { run.append(c) } else { if run.count >= 4 { runs.append(run) }; run = "" }
        }
        return runs.last.map { String($0.suffix(4)) }
    }

    /// The account in the app a statement is for: the one with that name, or else the only one of its kind ending
    /// in its digits. Nil when it's new.
    func existingAccount(for s: ReadStatement) throws -> Account? {
        try existingAccount(named: s.accountName, kind: s.kind, lastDigits: s.lastDigits)
    }

    /// The account in the app with that name, or else the only one of that kind ending in those digits: how a
    /// statement or `add_account` finds one that's there. A name whose number ends in other digits defers to the
    /// digits. `nameField` and `digitsField` name the tool's arguments in its refusals. Nil when there's none.
    func existingAccount(named name: String, kind: AccountKind, lastDigits: String?, nameField: String = "account.name",
                         digitsField: String = "account.lastDigits") throws -> Account? {
        let key = Catalog.key(name)
        let named = accounts.filter { Catalog.key($0.name) == key }
        let digits = lastDigits.flatMap { $0.count == 4 ? $0 : nil }
        func ends(_ a: Account, in digits: String) -> Bool { AppData.ending(a.importKey) == digits || AppData.ending(a.name) == digits }
        if let found = named.first, named.count == 1 {
            guard found.kind == kind else {
                throw AssistantError("\(found.name) is \(found.kind.label.lowercased()) in the app, not \(kind.label.lowercased()). Give the kind it has, or another name if this is a different account. Nothing was added.")
            }
            // Its number ends in other digits: the digits say which account it is, as a bank's file would.
            func number(_ a: Account) -> String? { AppData.ending(a.importKey) ?? AppData.ending(a.name) }
            if let digits, let own = number(found), own != digits {
                // By the number each account goes by, so a name's old digits can't bring this one back.
                let near = accounts.filter { $0.id != found.id && $0.kind == kind && number($0) == digits }
                if near.count == 1 { return near[0] }
                throw AssistantError("\(found.name)'s number ends in \(own) in the app, not \(digits). Check the digits; "
                    + "if it's another account, give it a name of its own in `\(nameField)`. Nothing was added.")
            }
            return found
        }
        // Several go by that name: its kind, then the end of its number, has to settle which. A new account
        // under a name that's taken twice already would only make a third.
        if named.count > 1 {
            var fit = named.filter { $0.kind == kind }
            if fit.count > 1, let digits { fit = fit.filter { ends($0, in: digits) } }
            if fit.count == 1 { return fit[0] }
            let called = "\(named.count) accounts are called \(named[0].name) in the app"
            throw AssistantError(digits == nil
                ? "\(called). Say which with the last four digits of its number in `\(digitsField)`, or the person can rename one. Nothing was added."
                : "\(called), and \(kind.label.lowercased()) with a number ending in \(digits ?? "") doesn't pick out one of them. The person can rename one, or give a new account another name. Nothing was added.")
        }
        guard let digits else { return nil }
        let near = accounts.filter { $0.kind == kind && ends($0, in: digits) }
        if near.count > 1 {
            throw AssistantError("More than one \(kind.label.lowercased()) account ends in \(digits): \(near.map(\.name).joined(separator: ", ")). Say which by its name in `\(nameField)`. Nothing was added.")
        }
        return near.first
    }

    /// Adds a statement an assistant read: to its account, made if it isn't there, through the same import as a
    /// dropped file. A row the account already has, from either source, isn't added again.
    @discardableResult
    public mutating func addStatement(_ s: ReadStatement, source: String, today: Day) throws -> StatementFiled {
        var made = false
        let account: Account
        // An account nothing has used yet (the one a new profile starts with) has no balance of its own: its zero,
        // dated the day the profile was made, isn't a newer balance than the statement's.
        var blank = false
        if let found = try existingAccount(for: s) {
            account = found
            blank = found.balanceSetAt == nil && (found.waitingForBalance == true || isUntouched(found.id))
        } else {
            // Later statements and downloads find it by the end of its number.
            let new = Account(name: s.accountName, kind: s.kind, balance: s.closing, balanceDate: s.to, importKey: s.lastDigits)
            accounts.append(new)
            account = new
            made = true
        }
        // The nth row on a day for an amount is already there when the account has that many: from a download,
        // or from this statement or one overlapping it, read before.
        var have: [String: Int] = [:]
        for t in transactions where t.accountID == account.id && !t.isManual { have[Importer.pair(account.id, t.date, t.amount), default: 0] += 1 }
        var seen: [String: Int] = [:], rows: [ParsedRow] = [], duplicates = 0
        var used = Set(transactions.compactMap(\.importHash)), mine = Set<String>()
        for (i, r) in s.rows.enumerated() {
            let pair = Importer.pair(account.id, r.date, r.amount)
            let n = seen[pair, default: 0]
            seen[pair] = n + 1
            if n < have[pair, default: 0] { duplicates += 1; continue }
            // Statements run oldest first, and the import takes the higher index as the earlier on a day.
            var row = ParsedRow(accountText: s.accountName, date: r.date, description: r.description, amount: r.amount, index: s.rows.count - i)
            row.accountID = account.id
            // Its own id, one the account doesn't already hold: the count above is what keeps a row from going in
            // twice, and when one of two alike was deleted the other may hold either number.
            var k = n
            while used.contains("ext|\(Importer.readMark)\(pair)|\(k)") { k += 1 }
            row.externalID = "\(Importer.readMark)\(pair)|\(k)"
            used.insert("ext|" + (row.externalID ?? ""))
            mine.insert("ext|" + (row.externalID ?? ""))
            rows.append(row)
        }
        var added = 0, matched = 0, needsReview = 0
        if !rows.isEmpty {
            let record = Importer.apply(rows, fileName: source, to: &self, today: today).record
            (added, matched, needsReview) = (record.added, record.matched, record.needsReview)
            duplicates += record.duplicates
            if let i = imports.firstIndex(where: { $0.id == record.id }) { imports[i].duplicates = duplicates }
        }
        // The closing balance is the account's, unless the app already has a newer one.
        var balanceSet = made
        if !made, let i = accounts.firstIndex(where: { $0.id == account.id }), blank || s.to >= accounts[i].balanceDate {
            if accounts[i].balance != s.closing || accounts[i].balanceDate != s.to {
                accounts[i].balance = s.closing
                accounts[i].balanceDate = s.to
                accounts[i].balanceSetAt = Date()
            }
            accounts[i].waitingForBalance = nil
            balanceSet = true
        }
        // An entry typed in after the balance was set counts on top of it, and the statement's copy of one keeps
        // its time. Once the balance is this statement's own closing balance, its rows are inside it.
        if balanceSet {
            for i in transactions.indices where transactions[i].recordedAt != nil && mine.contains(transactions[i].importHash ?? "") {
                transactions[i].recordedAt = nil
            }
        }
        return StatementFiled(account: self.account(account.id) ?? account, made: made, added: added, duplicates: duplicates,
                              matched: matched, needsReview: needsReview, balanceSet: balanceSet)
    }

    mutating func assistantAddStatement(_ args: [String: Any], today: Day, client: String?) throws -> AssistantResult {
        try noRows(args)
        let s = try AppData.readStatement(args, today: today)
        let others = accounts.filter { $0.kind == s.kind }.map(\.name)
        let named = (args["source"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        let was = try existingAccount(for: s)
        // Checked on a copy, so a statement that's refused part-way leaves nothing behind.
        var trial = self
        let f = try trial.addStatement(s, source: "\(named.isEmpty ? "Statement" : named), read by \(AssistantClient.inSentence(client))", today: today)
        self = trial
        let first = s.from ?? s.rows.map(\.date).min() ?? s.to
        let span = "\(first.medium) to \(s.to.medium)"
        func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }
        var text = "\(f.added == 0 && !f.made ? "Nothing new on" : "Added") the statement for \(f.account.name), \(span): \(count(f.added, "transaction", "transactions")) added"
        if f.duplicates > 0 { text += ", \(f.duplicates) already in the app" }
        if f.matched > 0 { text += ", \(f.matched) matched to scheduled items" }
        if f.needsReview > 0 { text += ", \(f.needsReview) with no category yet" }
        text += ". It added up to its closing balance."
        if f.made {
            text += "\nMade the account \(f.account.name) (\(f.account.kind.label.lowercased())) for it, at the statement's closing balance as of \(s.to.medium)."
            if s.lastDigits != nil { text += " Later statements and downloads find it by its last four digits." }
            if !others.isEmpty {
                text += " If it's really one that was already there (\(others.joined(separator: ", "))), the person can undo this in the app; then add it again with that name in `account.name`."
            }
        } else if f.balanceSet {
            let already = was?.balance == f.account.balance && was?.balanceDate == f.account.balanceDate
            text += "\n\(f.account.name) \(already ? "already" : "now") shows the statement's closing balance, as of \(s.to.medium)."
        } else {
            text += "\n\(f.account.name)'s balance was left as it is: the app has a newer one\(was.map { ", as of \($0.balanceDate.medium)" } ?? "")."
        }
        if f.added > 0 {
            text += "\nA download of the same days from the bank (CSV, OFX or QFX) won't add these again where its dates and amounts are the same."
        }
        let changed = f.made || f.added > 0 || was?.balance != f.account.balance || was?.balanceDate != f.account.balanceDate
        return AssistantResult(text: text, banner: changed ? "added a statement for \(f.account.name), \(span): \(count(f.added, "transaction", "transactions"))\(f.made ? ", and made the account" : "")." : nil)
    }
}

extension AppData {
    /// A statement with no rows is refused, saying what to use instead: set_balance for an account that's there,
    /// add_account for one that isn't yet.
    func noRows(_ args: [String: Any]) throws {
        guard (args["rows"] as? [Any])?.isEmpty != false else { return }
        let account = args["account"] as? [String: Any]
        let name = (account?["name"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        let kind = (account?["kind"] as? String).flatMap(AccountKind.init(rawValue:))
        let digits = ((account?["lastDigits"] as? String) ?? (account?["lastDigits"] as? NSNumber)?.stringValue).map { String($0.filter(\.isNumber).suffix(4)) }
        let there = name.isEmpty ? nil : kind.flatMap { try? existingAccount(named: name, kind: $0, lastDigits: digits) }
        throw AssistantError(there.map { "It has no transactions. To set what \($0.name) holds, use set_balance. Nothing was added." }
            ?? "It has no transactions, and the app has no such account yet. To make the account without any, use add_account, with the statement's closing balance and last day as its balance. Nothing was added.")
    }
}

extension AssistantTools {
    nonisolated(unsafe) static let statementTool: [String: Any] = [
        "name": "add_statement",
        "description": "Adds a bank or credit card statement you've read, for when the person has it as a PDF or on paper: the account, its opening and closing balance, and every transaction on it. The transactions go in as a downloaded statement's do: filed by the person's payee rules, matched to what's scheduled, and matched to receipts waiting for them. The account is made if the app doesn't have it, and takes the closing balance. Refused, changing nothing, unless the opening balance and the rows come to the closing balance to the cent, so a missed or misread row is caught: fix it and send the statement again. A row the account already has (same date and amount) isn't added twice, so the same statement or an overlapping one is safe to send again. When the person can download the account's transactions from their bank as CSV, OFX or QFX, dropping that file on the app is better: nothing is retyped.",
        "inputSchema": [
            "type": "object",
            "required": ["account", "to", "openingBalance", "closingBalance", "rows"],
            "properties": [
                "account": [
                    "type": "object", "required": ["name", "kind"],
                    "properties": [
                        "name": ["type": "string", "description": "The account's name in the app when it's already there (get_finance_context lists them). Otherwise what to call it, e.g. “Chequing ••4567”."],
                        "kind": ["type": "string", "enum": ReadStatement.kinds.map(\.rawValue), "description": "loan: a line of credit or a loan. A mortgage isn't added this way."],
                        "lastDigits": ["type": "string", "description": "The last four digits of the account or card number, when the statement shows them. Never the whole number."]
                    ] as [String: Any]
                ] as [String: Any],
                "from": ["type": "string", "description": "The statement's first day, yyyy-mm-dd."],
                "to": ["type": "string", "description": "The statement's last day, yyyy-mm-dd: the day its closing balance is as of."],
                "openingBalance": ["type": "number", "description": "Dollars, as printed. On a credit card or loan, the amount owed, positive (negative only if the account is in credit)."],
                "closingBalance": ["type": "number", "description": "Dollars, as printed, the same way round as the opening balance."],
                "rows": [
                    "type": "array",
                    "description": "Every transaction on the statement, in its order. Not the opening or closing balance lines, and not running balances.",
                    "items": [
                        "type": "object", "required": ["date", "description", "amount"],
                        "properties": [
                            "date": ["type": "string", "description": "yyyy-mm-dd. The transaction date when the statement shows two. Mind the year on a statement that runs over New Year."],
                            "description": ["type": "string", "description": "As printed."],
                            "amount": ["type": "number", "description": "Dollars, signed as the account sees it: money in is positive, money out negative. On a credit card or loan a purchase, fee or interest is negative, and a payment or refund is positive."]
                        ] as [String: Any]
                    ] as [String: Any]
                ] as [String: Any],
                "source": ["type": "string", "description": "e.g. the PDF's file name"]
            ] as [String: Any]
        ] as [String: Any]
    ]
}
