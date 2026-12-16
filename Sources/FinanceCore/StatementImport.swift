import Foundation

/// What became of a bank file added after setup: dropped on the window, chosen on Import, or left in the Inbox folder.
public struct StatementImport: Sendable {
    /// What the file was read as: "OFX", "CSV", "Bank CSV without headings" and so on.
    public var format: String
    public var outcome: ImportOutcome
    /// The accounts made for it.
    public var made: [String]
    /// The accounts that were here already that its rows went to, filled ones included.
    public var into: [String]
}

public extension AppData {
    /// Reads a bank file added after setup and imports its rows (`Store.importFile`), placing it as setup does
    /// (`StatementPlacement.of`). A CSV nothing knows is read by working out its layout, which is kept with the
    /// account its rows go to, so the next file reads without guessing. A file laid out like one an account keeps
    /// is compared with that account first: one covering the same days and sharing none of its rows is another
    /// account's, read by its own layout. A file whose layout can't be worked out for certain is refused with
    /// setup's words, and nothing is imported from it.
    /// A CSV with one column of amounts whose sign is all that's in doubt is settled by its running balance when its
    /// rows go to an account that's here and isn't a debt, by `positiveIsMoneyIn` otherwise, and never guessed.
    /// - Parameters:
    ///   - fileName: the file's name. When the file doesn't say what kind of account it's for, its name may
    ///     ("savings.csv").
    ///   - positiveIsMoneyIn: the person's answer to `ImportError.whichWayIn`.
    mutating func importStatement(_ text: String, fileName: String, today: Day,
                                  positiveIsMoneyIn: Bool? = nil) throws -> StatementImport {
        var place = try StatementPlacement.of(text, in: self, unnamed: [])
        // Laid out like several accounts' files, and nothing says it's more of any of them: it could be either, or
        // another account at the same bank. Setup takes it for another account; after setup, with no way to say
        // otherwise, it's refused rather than read into a new one. So is one that's as much more of one of them as
        // of another.
        if place.couldBe.count > 1, place.apart == true || place.tied {
            throw ImportError.severalAccounts(accounts.filter { place.couldBe.contains($0.id) }.map(\.name))
        }
        try settleSign(of: &place, text: text, positiveIsMoneyIn: positiveIsMoneyIn)
        guard place.doubts.isEmpty else { throw ImportError.unsure(place.doubts) }
        // A file with no headings and no account in it goes to the account it's more of as it did before setup
        // compared files (`accountForUnnamed`, in `makeFirstAccounts`), which reads the reader's own stand-in name.
        let read = place.isUnnamed ? place.asRead : place.rows
        guard !read.isEmpty else { throw ImportError.empty }
        var (rows, made, _) = try makeFirstAccounts(for: read, today: today)
        if let layout = place.layout {
            rows = keep(layout, for: rows, fileName: fileName, today: today, made: &made)
        }
        let outcome = Importer.apply(rows, fileName: fileName, to: &self, today: today)
        return StatementImport(format: place.format, outcome: outcome, made: made, into: outcome.record.accountNames.filter { !made.contains($0) })
    }
}

extension AppData {
    /// Settles a CSV with one column of amounts whose sign is all that's in doubt: by its running balance when its
    /// rows go to an account known not to be a debt (`saver`; by default, one that's here), by `positiveIsMoneyIn`
    /// otherwise. Never guessed: with neither it throws `ImportError.whichWayIn`. Any other file is left as it is.
    func settleSign(of place: inout StatementPlacement, text: String, positiveIsMoneyIn: Bool?, saver: Bool? = nil) throws {
        guard place.doubts == [.sign], let layout = place.layout, layout.amount != nil else { return }
        // An account's balance rises with money in, unless it's a debt, whose balance a file may write either way.
        let saver = saver ?? existingAccount(for: place.rows).map { !$0.kind.isDebt } ?? false
        let byBalance = saver ? place.balanceOpposite.map { !$0 } : nil
        guard let inward = byBalance ?? positiveIsMoneyIn else { throw ImportError.whichWayIn }
        // A balance that fits both ways runs with the money once the answer says which way that goes. Read again,
        // the rows of one day also come in the order that balance says.
        let opposite = place.balanceOpposite ?? (saver ? !inward : nil)
        let settled = layout.reading(positiveAsMoneyIn: inward, balanceOpposite: opposite)
        if settled != layout, let again = try settled.rows(from: text), again.count == place.rows.count {
            place.rows = again
        } else if settled.amountFlipped != layout.amountFlipped {
            place.rows = place.rows.map { r in var r = r; r.amount = -r.amount; r.balance = r.balance.map { -$0 }; return r }
        }
        place.layout = settled
        place.doubts = []
    }

    /// The one account already here that these rows go to: by their own account, or the import key their account
    /// name carries. Nil when it's none, or more than one.
    func existingAccount(for rows: [ParsedRow]) -> Account? {
        let owners = Importer.owners(of: rows, among: accounts)
        let ids = Set(rows.map { $0.accountID ?? owners[$0.accountText] })
        guard ids.count == 1, let id = ids.first ?? nil else { return nil }
        return account(id)
    }

    /// Rows read by a layout that was worked out for the file, ready to import, with the layout kept so the next
    /// file reads without guessing. Rows that name no account go to the one empty account of their kind, or to a
    /// new account made for them, which keeps the layout. When the rows name their accounts, the layout is kept
    /// with the first of them it reaches, and each row finds its account by its import key as any statement does.
    mutating func keep(_ layout: CSVMapping, for rows: [ParsedRow], fileName: String, today: Day, made: inout [String]) -> [ParsedRow] {
        var rows = rows
        let unnamed = rows.filter { $0.accountID == nil && $0.accountText.isEmpty }
        if !unnamed.isEmpty, var statement = StatementAccounts.unknown(in: unnamed, accounts: accounts, today: today).first {
            // The file doesn't say; its name may. Without either it's taken for chequing, as setup takes it.
            let stem = (fileName as NSString).deletingPathExtension
            if statement.kind == nil, let kind = StatementAccounts.kind(of: stem) {
                statement.kind = kind
                statement.name = kind.label
            }
            let given = Set(rows.compactMap(\.accountID))
            let account: Account
            if let i = emptyAccount(of: statement.kind ?? .chequing, besides: given) {
                fill(i, with: statement, layout: layout, today: today)
                account = accounts[i]
            } else {
                account = addAccount(for: statement, layout: layout, today: today)
                made.append(account.name)
            }
            rows = StatementAccounts.assign(rows, named: "", to: account)
        }
        let owners = Importer.owners(of: rows, among: accounts)
        let reached = rows.compactMap { $0.accountID ?? owners[$0.accountText] }
        if !accounts.contains(where: { reached.contains($0.id) && $0.csvMapping != nil }),
           let first = reached.first, let i = accounts.firstIndex(where: { $0.id == first }) {
            accounts[i].csvMapping = layout
        }
        return rows
    }

    /// Ties a statement to the empty account at `i` and gives it the statement's balance, when it has one.
    mutating func fill(_ i: Int, with statement: StatementAccount, layout: CSVMapping? = nil, today: Day) {
        attach(statement, to: accounts[i].id, layout: layout)
        if let balance = statement.balance {
            accounts[i].balance = balance
            accounts[i].balanceDate = min(statement.balanceDate ?? statement.to, today)
            accounts[i].balanceSetAt = Date()
            accounts[i].waitingForBalance = nil
        }
    }

    /// The one account of this kind that nothing has gone into yet and no file answers to, when there's exactly
    /// one: the Chequing a new file starts with. `given` are accounts some of the rows are already for.
    func emptyAccount(of kind: AccountKind, besides given: Set<UUID>) -> Int? {
        let empty = accounts.indices.filter { i in
            accounts[i].kind == kind && (accounts[i].importKey ?? "").isEmpty && !given.contains(accounts[i].id)
                && !transactions.contains { $0.accountID == accounts[i].id }
        }
        return empty.count == 1 ? empty[0] : nil
    }
}
