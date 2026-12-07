import Foundation

/// The first-run setup, as far as it's got: the statements dropped in, and what the person changed about the
/// accounts made from them. Nothing here is kept as data; `build` works the household out again from the start
/// each time, so a file can be taken away or an account renamed at any point and everything after follows.
public struct SetupDraft: Sendable {
    /// One file dropped in.
    public struct Drop: Identifiable, Hashable, Sendable {
        public var id: UUID
        public var fileName: String
        /// Its text. Nil when it isn't a text file at all (a PDF, a picture).
        public var text: String?
        /// For a file that names no account and is laid out like one already read: true makes it an account of
        /// its own, false adds it to that one. Nil leaves it to `build`, which goes by whether the two overlap.
        public var apart: Bool?

        public init(id: UUID = UUID(), fileName: String, text: String?, apart: Bool? = nil) {
            self.id = id; self.fileName = fileName; self.text = text; self.apart = apart
        }
    }

    /// What the person changed about an account a statement made.
    public struct Edit: Hashable, Sendable {
        public var name: String?
        public var kind: AccountKind?
        /// What's in it today, or what's owed as a positive amount, for an account whose file gives no balance.
        public var balance: Cents?
        public init(name: String? = nil, kind: AccountKind? = nil, balance: Cents? = nil) {
            self.name = name; self.kind = kind; self.balance = balance
        }
    }

    /// An account with no statement: a name and what's in it.
    public struct ByHand: Identifiable, Hashable, Sendable {
        public var id: UUID
        public var name: String
        public var kind: AccountKind
        /// What's in it, or for a card or a loan what's owed, as a positive amount.
        public var amount: Cents
        public init(id: UUID = UUID(), name: String, kind: AccountKind, amount: Cents) {
            self.id = id; self.name = name; self.kind = kind; self.amount = amount
        }
    }

    public var drops: [Drop] = []
    public var byHand: [ByHand] = []
    /// By an account's `key`.
    public var edits: [String: Edit] = [:]
    /// The id each account was given the first time it was made, so it's the same account every time.
    var ids: [String: UUID] = [:]

    public init() {}

    /// An account as the setup made it.
    public struct Made: Identifiable, Hashable, Sendable {
        public var id: UUID
        /// What `edits` goes by: the file that first made it and how that file names it.
        public var key: String
        public var name: String
        public var kind: AccountKind
        /// The statement said what kind it is. False: it's a guess (chequing) and worth a look.
        public var kindKnown: Bool
        /// Its balance, negative when it's owed, and whether a statement gave it. Without one it's what the person
        /// typed (`Edit.balance`), and nothing until they do.
        public var balance: Cents
        public var hasBalance: Bool
        public var transactions: Int
        public var from: Day?
        public var to: Day?
        /// The files it was read from. Empty for one added by hand.
        public var files: [String]
    }

    /// What became of one dropped file.
    public struct File: Identifiable, Hashable, Sendable {
        public var id: UUID
        public var fileName: String
        /// Why nothing was read from it, in words for the person. Nil when it was read.
        public var problem: String?
        public var added: Int
        public var duplicates: Int
        /// The accounts its rows went to.
        public var accounts: [UUID]
        /// Set for a file that names no account and is laid out like one already read: whether it was made an
        /// account of its own. The person can have it the other way (`Drop.apart`).
        public var apart: Bool?
        /// The account it was added to, or would be if it weren't apart.
        public var alongside: UUID?
    }

    public struct Built: Sendable {
        public var data: AppData
        public var accounts: [Made]
        public var files: [File]
    }

    /// The household these statements make, starting from `base` (a new profile's categories and settings, with
    /// no accounts of its own).
    public mutating func build(on base: AppData, today: Day) -> Built {
        var data = base
        var made: [Made] = [], files: [File] = []
        func count(_ data: AppData) -> [UUID: Int] { Dictionary(grouping: data.transactions, by: \.accountID).mapValues(\.count) }

        for drop in drops {
            var file = File(id: drop.id, fileName: drop.fileName, problem: nil, added: 0, duplicates: 0, accounts: [], apart: nil, alongside: nil)
            defer { files.append(file) }
            guard let text = drop.text else {
                file.problem = "This isn't a file Financy can read here. Statements come as CSV, OFX or QFX downloads from your bank; PDFs come in through an AI assistant."
                continue
            }
            do {
                var rows: [ParsedRow]
                var layout: CSVMapping?
                // Accounts made earlier whose kept layout reads this file, when it names no account of its own. It
                // may be more of one of them, or another account at the same bank: nothing in it says.
                let fits: [(account: Account, rows: [ParsedRow])] = data.accounts.compactMap { account in
                    guard let kept = account.csvMapping, kept.account == nil, let own = kept.rows(from: text), !own.isEmpty else { return nil }
                    return (account, own.map { var row = $0; row.accountID = account.id; return row })
                }
                var read: StatementRead?
                do { read = try BankFormats.readOrGuess(text, accounts: data.accounts) } catch ImportError.severalAccounts where !fits.isEmpty {}
                let byKeptLayout = read.map { r in r.layout == nil && fits.contains { $0.account.id == r.rows.first?.accountID } } ?? true

                if byKeptLayout, !fits.isEmpty {
                    // Which of them it goes with: one that already has some of its rows, or whose balance it carries
                    // on from. With neither, a file covering the same days as the account is another account.
                    func likeness(_ fit: (account: Account, rows: [ParsedRow])) -> Int {
                        var trial = data
                        let already = Importer.apply(fit.rows, fileName: drop.fileName, to: &trial, today: today).record.duplicates
                        if already > 0 { return 2 + already }
                        let had = data.transactions.filter { $0.accountID == fit.account.id }.map(\.date)
                        guard let last = had.max(), let oldest = fit.rows.min(by: { ($0.date, -$0.index) < ($1.date, -$1.index) }) else { return 0 }
                        if oldest.date >= last, let balance = oldest.balance, balance - oldest.amount == fit.account.balance { return 2 }
                        // No days in common, and nothing else it could be: taken as the next stretch of the same account.
                        return fits.count == 1 && oldest.date > last ? 1 : 0
                    }
                    let scored = fits.map { (fit: $0, like: likeness($0)) }
                    let best = scored.reduce(scored[0]) { $1.like > $0.like ? $1 : $0 }
                    let apart = drop.apart ?? (best.like == 0)
                    file.apart = apart
                    file.alongside = best.fit.account.id
                    if apart {
                        // Its own account, read by its own layout when that can be worked out: a card laid out like
                        // a chequing account still has its balance the other way round.
                        if let guess = CSVMapping.guess(text), guess.doubts.isEmpty, let own = guess.mapping.rows(from: text), !own.isEmpty {
                            rows = own
                            layout = guess.mapping
                        } else {
                            rows = best.fit.rows.map { var row = $0; row.accountID = nil; return row }
                            layout = best.fit.account.csvMapping
                        }
                    } else {
                        rows = best.fit.rows
                    }
                } else if let read {
                    guard !read.rows.isEmpty else { throw ImportError.empty }
                    guard read.doubts.isEmpty else {
                        file.problem = Self.problem(for: read.doubts)
                        continue
                    }
                    rows = read.rows
                    layout = read.layout
                } else {
                    throw ImportError.unrecognized("")
                }

                for statement in StatementAccounts.unknown(in: rows, accounts: data.accounts, today: today) {
                    let key = "\(drop.id)|\(statement.accountText)"
                    let id = ids[key] ?? UUID()
                    ids[key] = id
                    let edit = edits[key]
                    let account = data.addAccount(for: statement, name: edit?.name.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 },
                                                  kind: edit?.kind, layout: layout, today: today, id: id)
                    rows = StatementAccounts.assign(rows, of: statement, to: account)
                    made.append(Made(id: id, key: key, name: account.name, kind: account.kind, kindKnown: statement.kind != nil || edit?.kind != nil,
                                     balance: 0, hasBalance: statement.balance != nil, transactions: 0, from: nil, to: nil, files: []))
                }

                let before = count(data)
                let outcome = Importer.apply(rows, fileName: drop.fileName, to: &data, today: today)
                let after = count(data)
                file.added = outcome.record.added
                file.duplicates = outcome.record.duplicates
                // Where its rows went: accounts that gained some, or that already had every one of them.
                let named = Importer.owners(of: rows, among: data.accounts)
                let reached = Set(rows.compactMap { $0.accountID ?? named[$0.accountText] })
                file.accounts = data.accounts.map(\.id).filter { reached.contains($0) && (after[$0, default: 0] > before[$0, default: 0] || outcome.record.duplicates > 0) }
                if !outcome.unknownAccounts.isEmpty, outcome.record.added == 0, outcome.record.duplicates == 0 {
                    file.problem = "Financy couldn't tell which account this file is for."
                }
                for i in made.indices where file.accounts.contains(made[i].id) { made[i].files.append(drop.fileName) }
            } catch {
                file.problem = Self.problem(for: error)
            }
        }

        for account in byHand {
            let owed = account.kind.isDebt ? -abs(account.amount) : account.amount
            data.accounts.append(Account(id: account.id, name: account.name, kind: account.kind, balance: owed, balanceDate: today))
            made.append(Made(id: account.id, key: "hand|\(account.id)", name: account.name, kind: account.kind, kindKnown: true,
                             balance: owed, hasBalance: true, transactions: 0, from: nil, to: nil, files: []))
        }

        let days = Dictionary(grouping: data.transactions, by: \.accountID).mapValues { $0.map(\.date) }
        for i in made.indices {
            // A balance the person typed, where the file had none: it's what the account holds today.
            if !made[i].hasBalance, let typed = edits[made[i].key]?.balance, let a = data.accounts.firstIndex(where: { $0.id == made[i].id }) {
                data.accounts[a].balance = data.accounts[a].kind.isDebt ? -abs(typed) : typed
                data.accounts[a].balanceDate = today
            }
            guard let account = data.account(made[i].id) else { continue }
            made[i].balance = account.balance
            made[i].transactions = days[made[i].id]?.count ?? 0
            made[i].from = days[made[i].id]?.min()
            made[i].to = days[made[i].id]?.max()
        }
        return Built(data: data, accounts: made, files: files)
    }

    /// The household as setup leaves it: the regular items the person kept are scheduled, and the profile is no
    /// longer waiting for setup. With no account made, it keeps the one a new profile starts with.
    public static func finish(_ built: Built, keeping items: [RegularItem], starter: [Account]) -> AppData {
        var data = built.data
        if data.accounts.isEmpty { data.accounts = starter }
        for item in items { data.schedule(item) }
        data.settings.setupPending = nil
        return data
    }

    /// The balance the forecast starts from was typed in, not read from a statement.
    public func balanceWasTyped(_ account: Made) -> Bool { !account.hasBalance && edits[account.key]?.balance != nil }

    // MARK: Words for what went wrong

    static func problem(for doubts: Set<CSVMapping.Doubt>) -> String {
        var why: [String] = []
        if doubts.contains(.dateOrder) { why.append("whether its dates put the day or the month first") }
        if doubts.contains(.sign) { why.append("which amounts are money in and which are money out") }
        if doubts.contains(.columns) { why.append("which column is which") }
        let list = why.count > 1 ? why.dropLast().joined(separator: ", ") + " or " + why[why.count - 1] : why.first ?? "how it's laid out"
        return "Financy can't be sure \(list), so it hasn't read this file. If your bank offers an OFX or QFX download, that one reads without guessing."
    }

    static func problem(for error: Error) -> String {
        switch error {
        case ImportError.unrecognized:
            "Financy couldn't make sense of this file. Statements come as CSV, OFX or QFX downloads from your bank's website."
        case ImportError.empty:
            "There are no transactions in this file."
        case ImportError.severalAccounts(let names):
            "This file is laid out like \(names.joined(separator: " and ")) and doesn't say which account it's from, so it wasn't read. You can add it later on Import."
        default:
            error.localizedDescription
        }
    }
}

public extension AppData {
    /// Marks a profile that's just been made as waiting for the first-run setup, and starts it on the province
    /// its Mac's time zone suggests.
    mutating func awaitSetup(timeZone identifier: String) {
        settings.setupPending = true
        if let province = Province.guess(timeZone: identifier) { settings.home = province }
    }
}
