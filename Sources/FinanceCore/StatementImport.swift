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
    /// Reads a bank file added after setup and imports its rows (`Store.importFile`). A CSV nothing knows is read
    /// as setup reads it, by working out its layout (`BankFormats.readOrGuess`). The layout is kept with the
    /// account its rows go to, so the next file reads without guessing. A file whose layout can't be worked out
    /// for certain is refused with setup's words, and nothing is imported from it.
    /// - Parameter fileName: the file's name. When the file doesn't say what kind of account it's for, its name
    ///   may ("savings.csv").
    mutating func importStatement(_ text: String, fileName: String, today: Day) throws -> StatementImport {
        let read = try BankFormats.readOrGuess(text, accounts: accounts)
        guard read.doubts.isEmpty else { throw ImportError.unsure(read.doubts) }
        guard !read.rows.isEmpty else { throw ImportError.empty }
        var (rows, made, _) = try makeFirstAccounts(for: read.rows, today: today)
        if let layout = read.layout {
            rows = keep(layout, for: rows, fileName: fileName, today: today, made: &made)
        }
        let outcome = Importer.apply(rows, fileName: fileName, to: &self, today: today)
        return StatementImport(format: read.format, outcome: outcome, made: made, into: outcome.record.accountNames.filter { !made.contains($0) })
    }
}

extension AppData {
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
