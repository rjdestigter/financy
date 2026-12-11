import Foundation

/// An account a statement is for that the app doesn't have yet, as far as the statement says: enough to make the
/// account, or to tie the statement to one that's there.
public struct StatementAccount: Identifiable, Hashable, Sendable {
    public var id: String { accountText }
    /// How the statement's rows name the account. Empty when the statement doesn't name one (a CSV with no
    /// account column), or the reader's stand-in when the file has no headings either.
    public var accountText: String
    /// The kind of account, when the statement says so or the number shows it. Nil: it has to be asked.
    public var kind: AccountKind?
    /// A name to start from: "Chequing ••1234".
    public var name: String
    /// Text that finds this account in its next statement. Nil when the statement doesn't name its account.
    public var importKey: String?
    /// The latest balance the statement gives, and the day it's as of, as importing its rows would date it:
    /// never a day that hasn't come. Nil when it gives none.
    public var balance: Cents?
    public var balanceDate: Day?
    /// An account already in the app whose import key fits this name and another in the same file, so it
    /// couldn't be taken for either: one of them is probably it. Nil otherwise.
    public var mayBe: UUID?
    /// How many of the statement's rows are this account's, and the days they run from and to.
    public var transactions: Int
    public var from: Day
    public var to: Day
}

public enum StatementAccounts {
    /// The accounts these rows are for that none of `accounts` answers to, in the order they first appear.
    public static func unknown(in rows: [ParsedRow], accounts: [Account], today: Day) -> [StatementAccount] {
        // Known as importing knows it: a key that fits two names in the file settles neither, so both are here.
        let owners = Importer.owners(of: rows, among: accounts)
        var order: [String] = [], mine: [String: [ParsedRow]] = [:]
        for row in rows where row.accountID == nil && owners[row.accountText] == nil {
            if mine[row.accountText] == nil { order.append(row.accountText) }
            mine[row.accountText, default: []].append(row)
        }
        let names = Set(rows.map(\.accountText))
        return order.compactMap { text in
            guard let own = mine[text], let from = own.map(\.date).min(), let to = own.map(\.date).max() else { return nil }
            let kind = kind(of: text)
            // The latest balance: the newest row that carries one, as the importer takes it.
            let latest = own.filter { $0.balance != nil }.max { ($0.date, -$0.index) < ($1.date, -$1.index) }
            let runs: [Substring] = text.split(whereSeparator: { !$0.isNumber })
            // The end of its number: the last run of four digits or more, which is what's left showing at the end
            // of a card however much of the rest is starred out. With none that long, the longest there is.
            let lastFour = (runs.last { $0.count >= 4 } ?? runs.reversed().max { $0.count < $1.count }).map { String($0.suffix(4)) }
            // What finds the account in its next statement is the whole of how this one names it: a type and a
            // number together tell apart two accounts under one number. A card goes by its last four digits,
            // the part that stays when a bank stars out the rest, unless another account here has them too.
            // The reader's stand-in for a file that names no account isn't a name, so it finds nothing next time.
            var key = text == BankFormats.headerlessUnnamed ? "" : text.trimmingCharacters(in: .whitespaces)
            if kind == .creditCard, let lastFour, lastFour.count == 4,
               !names.contains(where: { $0 != text && $0.localizedCaseInsensitiveContains(lastFour) }) { key = lastFour }
            let name = lastFour.map { "\(kind?.label ?? "Account") ••\($0)" } ?? kind?.label ?? (key.isEmpty ? "New account" : key)
            let fits = accounts.first { a in a.importKey.map { !$0.isEmpty && text.localizedCaseInsensitiveContains($0) } ?? false }
            return StatementAccount(accountText: text, kind: kind, name: name, importKey: key.isEmpty ? nil : key,
                                    balance: latest?.balance, balanceDate: latest.map { Importer.balanceDay(of: $0, today: today) }, mayBe: fits?.id,
                                    transactions: own.count, from: from, to: to)
        }
    }

    /// The kind of account, from how a statement names it ("Checking 000-1234", "Visa", "…-loan-1") or the shape
    /// of its number (a card's fifteen or sixteen digits). Nil when neither says.
    public static func kind(of accountText: String) -> AccountKind? {
        let text = accountText.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        // Whole words, or their beginnings: "loan" isn't found in a name that merely contains it.
        let words = " " + text.split(whereSeparator: { !$0.isLetter }).joined(separator: " ") + " "
        func has(_ beginnings: [String]) -> Bool { beginnings.contains { words.contains(" " + $0) } }
        if has(["mortgage", "hypothe"]) { return .mortgage }
        if has(["line of credit", "credit line", "creditline", "loan", "pret ", "marge de credit"]) { return .loan }
        if has(["visa", "mastercard", "master card", "amex", "american express", "credit card", "carte de credit"]) { return .creditCard }
        if has(["saving", "epargne", "moneymrkt", "money market"]) { return .savings }
        if has(["cheq", "check", "chq", "courant"]) { return .chequing }
        // How a card statement with no type of its own is named by the reader.
        if words.hasPrefix(" card ") { return .creditCard }
        // A card number, whole or with its middle starred out.
        let long = text.split(whereSeparator: \.isWhitespace).contains { token in
            (15...16).contains(token.count) && token.allSatisfy { $0.isNumber || $0 == "*" || $0 == "x" } && token.filter(\.isNumber).count >= 8
        }
        return long ? .creditCard : nil
    }

    /// The statement's rows with those that name no account given to `account`. Rows that name their account are
    /// left to find it by its import key, as they will next time.
    public static func assign(_ rows: [ParsedRow], of statement: StatementAccount, to account: Account) -> [ParsedRow] {
        statement.importKey == nil ? assign(rows, named: statement.accountText, to: account) : rows
    }

    /// The rows with those whose account goes by this name in the file given to `account`.
    static func assign(_ rows: [ParsedRow], named accountText: String, to account: Account) -> [ParsedRow] {
        rows.map { row in
            guard row.accountID == nil, row.accountText == accountText else { return row }
            var row = row
            row.accountID = account.id
            return row
        }
    }
}

public extension AppData {
    /// Makes the account a statement is for. `name` and `kind` are the person's own, where the statement's
    /// aren't right or aren't there; `layout` is the CSV layout the statement was read by, kept so the next
    /// file reads the same way. The balance is the statement's; importing its rows sets it again. With no
    /// balance in the statement it starts at nothing as of its last row, or today when that's still to come: a
    /// balance dated ahead would hide what's scheduled before then.
    @discardableResult
    mutating func addAccount(for statement: StatementAccount, name: String? = nil, kind: AccountKind? = nil, layout: CSVMapping? = nil, today: Day,
                             id: UUID = UUID()) -> Account {
        var account = Account(id: id, name: name ?? statement.name, kind: kind ?? statement.kind ?? .chequing, balance: statement.balance ?? 0,
                              balanceDate: min(statement.balanceDate ?? statement.to, today), importKey: statement.importKey)
        account.csvMapping = layout
        accounts.append(account)
        return account
    }

    /// For a household where no account has an import key yet (it started without any downloads, with accounts
    /// typed in, or with downloads that name no account), an account for each of these rows' accounts that the app
    /// doesn't have, so importing them adds them: the one empty account of its kind when there is exactly one (the
    /// Chequing a new file starts with), else a new one. Other households are left alone: they tie a new statement
    /// to its account in Settings. Returns the rows, and the accounts made and filled.
    ///
    /// Whatever the household, a file with no headings that names no account goes first to the account it's more
    /// of (`accountForUnnamed`). Throws when it could be for several.
    mutating func makeFirstAccounts(for rows: [ParsedRow], today: Day) throws -> (rows: [ParsedRow], made: [String], filled: [String]) {
        var rows = rows, made: [String] = [], filled: [String] = []
        if let account = try accountForUnnamed(in: rows) {
            rows = StatementAccounts.assign(rows, named: BankFormats.headerlessUnnamed, to: account)
            filled.append(account.name)
        }
        guard !accounts.contains(where: { !($0.importKey ?? "").isEmpty }) else { return (rows, made, filled) }
        for statement in StatementAccounts.unknown(in: rows, accounts: accounts, today: today)
        where statement.importKey != nil || statement.accountText == BankFormats.headerlessUnnamed {
            let kind = statement.kind ?? .chequing
            // One just given rows that name no account has no import key to show for it.
            let given = Set(rows.compactMap(\.accountID))
            let empty = accounts.indices.filter { i in
                accounts[i].kind == kind && (accounts[i].importKey ?? "").isEmpty && !given.contains(accounts[i].id)
                    && !transactions.contains { $0.accountID == accounts[i].id }
            }
            let account: Account
            if empty.count == 1 {
                let i = empty[0]
                attach(statement, to: accounts[i].id)
                if let balance = statement.balance {
                    accounts[i].balance = balance
                    accounts[i].balanceDate = min(statement.balanceDate ?? statement.to, today)
                    accounts[i].waitingForBalance = nil
                }
                account = accounts[i]
                filled.append(account.name)
            } else {
                account = addAccount(for: statement, today: today)
                made.append(account.name)
            }
            rows = StatementAccounts.assign(rows, of: statement, to: account)
        }
        return (rows, made, filled)
    }

    /// Ties a statement to an account that's already there, so its rows and the next statement's find it. What
    /// the account answered to before is replaced: a card that was reissued has a new number. False when there
    /// is no such account.
    @discardableResult
    mutating func attach(_ statement: StatementAccount, to accountID: UUID, layout: CSVMapping? = nil) -> Bool {
        guard let i = accounts.firstIndex(where: { $0.id == accountID }) else { return false }
        if let key = statement.importKey { accounts[i].importKey = key }
        if let layout { accounts[i].csvMapping = layout }
        return true
    }
}

extension AppData {
    /// The account that rows from a file with no headings that names no account are more of, worked out as the
    /// setup does (`StatementPlacement.of`): the one that already has the most of them or, when none has any, the only
    /// one such files have come into that has nothing from the days they cover. Nil when they're none of these
    /// accounts', or an import key settles it. Throws when they could be for several.
    func accountForUnnamed(in rows: [ParsedRow]) throws -> Account? {
        let unnamed = rows.filter { $0.accountID == nil && $0.accountText == BankFormats.headerlessUnnamed }
        guard !unnamed.isEmpty else { return nil }
        // The stand-in can be an account's import key: typed in, or kept by a version before this was worked out.
        let keyed = Importer.owners(of: unnamed, among: accounts)[BankFormats.headerlessUnnamed]
        let having = accounts.map { (account: $0, count: alreadyHas(unnamed, in: $0.id)) }.filter { $0.count > 0 }
        if let first = having.first {
            guard !having.contains(where: { $0.account.id == keyed }) else { return nil }
            return having.reduce(first) { $1.count > $0.count ? $1 : $0 }.account
        }
        guard keyed == nil else { return nil }
        let open = accounts.filter { takesUnnamedFiles($0) && sharesNoDays(unnamed, with: $0.id) }
        guard open.count <= 1 else { throw ImportError.severalAccounts(open.map(\.name)) }
        return open.first
    }

    /// Whether a file with no headings that names no account has come into this one. Nothing kept on the account
    /// says so, but any other file leaves it an import key or a layout, or gives its rows ids or balances.
    func takesUnnamedFiles(_ account: Account) -> Bool {
        (account.importKey ?? "").isEmpty && account.csvMapping == nil && transactions.contains {
            $0.accountID == account.id && $0.bankBalance == nil && $0.importHash?.hasPrefix("\(account.id)|") == true
        }
    }

    /// How many of these rows importing them into this account would find there already.
    func alreadyHas(_ rows: [ParsedRow], in accountID: UUID) -> Int {
        var known = KnownRows(transactions.filter { $0.accountID == accountID })
        return rows.count { if case .new = known.look(up: $0, in: accountID) { false } else { true } }
    }

    /// The first and last day imported into an account. Nil when nothing has been.
    func importedDays(_ accountID: UUID) -> (first: Day, last: Day)? {
        let days = transactions.filter { $0.accountID == accountID && !$0.isManual }.map(\.date)
        guard let first = days.min(), let last = days.max() else { return nil }
        return (first, last)
    }

    /// Whether these rows come after everything imported into an account, or before it all.
    func sharesNoDays(_ rows: [ParsedRow], with accountID: UUID) -> Bool {
        guard let had = importedDays(accountID), let oldest = rows.map(\.date).min(), let newest = rows.map(\.date).max() else { return false }
        return oldest > had.last || newest < had.first
    }
}
