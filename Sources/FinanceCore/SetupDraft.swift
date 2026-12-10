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
        /// For a card: how it's paid, and from which account. Nil is the likely answer (`CardPayment.likely`).
        public var payment: CardPayment?
        public var paidFrom: UUID?
        public init(name: String? = nil, kind: AccountKind? = nil, balance: Cents? = nil, payment: CardPayment? = nil, paidFrom: UUID? = nil) {
            self.name = name; self.kind = kind; self.balance = balance; self.payment = payment; self.paidFrom = paidFrom
        }
    }

    /// How a card is paid, as the setup asks it. It decides when the card's spending leaves the bank account.
    public enum CardPayment: Hashable, Sendable {
        /// What it owes is paid in full each month, on this day.
        case inFull(day: Int)
        /// Each purchase is paid off a few days after it's made.
        case asYouGo
        /// Some other way, or not known yet: the card's payments are left out of the forecast.
        case leftOut

        /// Paid in full on the day of the month it's been paid on most, going by the payments into it its
        /// statements show. Without any, the 15th. A payment is money in that left a bank account of the
        /// household, or that the card's statement calls a payment: refunds and cash back aren't.
        public static func likely(for card: UUID, in data: AppData) -> CardPayment {
            let sides = RegularItems.otherSides(data.transactions)
            let cash = Set(data.accounts.filter(\.kind.isCash).map(\.id))
            let paid = data.transactions.filter { t in
                guard t.accountID == card, t.amount > 0 else { return false }
                if let other = sides[t.id], cash.contains(other) { return true }
                let words = "\(t.payee) \(t.memo)".lowercased()
                return ["payment", "paiement", "pymt"].contains { words.contains($0) }
            }
            let days = Dictionary(grouping: paid, by: \.date.day)
            let day = days.max { a, b in
                (a.value.count, a.value.map(\.date).max() ?? a.value[0].date) < (b.value.count, b.value.map(\.date).max() ?? b.value[0].date)
            }?.key
            return .inFull(day: day ?? 15)
        }

        /// The habit it stands for. A statement closes about three weeks before it's paid.
        public var habit: CardHabit? {
            switch self {
            case .inFull(let day): .statementInFull(statementDay: (day + 30 - 22) % 30 + 1, dueDay: day)
            case .asYouGo: .payAsYouGo(lagDays: 2)
            case .leftOut: nil
            }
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
        /// What `edits` goes by. An account its statements name goes by that name, whichever file it's read
        /// from; one they don't name goes by the file that made it.
        public var key: String
        public var name: String
        public var kind: AccountKind
        /// The statement said what kind it is. False: it's a guess (chequing) and worth a look.
        public var kindKnown: Bool
        /// Its balance, negative when it's owed, and whether any of its statements gave one. Without one it's
        /// what the person typed (`Edit.balance`), and nothing until they do.
        public var balance: Cents
        public var hasBalance: Bool
        public var transactions: Int
        public var from: Day?
        public var to: Day?
        /// The files it was read from. Empty for one added by hand.
        public var files: [String]
        /// For a card: how it's paid, and from which account, as the person said or as is likely.
        public var payment: CardPayment? = nil
        public var paidFrom: UUID? = nil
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
        // Accounts made from downloads with no headings that name no account, and accounts a statement has given a balance for.
        var unnamedHeaderless = Set<UUID>(), given = Set<UUID>()
        func count(_ data: AppData) -> [UUID: Int] { Dictionary(grouping: data.transactions, by: \.accountID).mapValues(\.count) }

        for drop in drops {
            var file = File(id: drop.id, fileName: drop.fileName, problem: nil, added: 0, duplicates: 0, accounts: [], apart: nil, alongside: nil)
            defer { files.append(file) }
            guard let text = drop.text else {
                file.problem = "Financy reads QFX, OFX and CSV downloads. A PDF needs an AI assistant to read it."
                continue
            }
            do {
                var rows: [ParsedRow]
                var layout: CSVMapping?
                // Accounts made earlier whose kept layout reads this file, when it names no account of its own. It
                // may be more of one of them, or another account at the same bank: nothing in it says.
                var fits: [(account: Account, rows: [ParsedRow])] = data.accounts.compactMap { account in
                    guard let kept = account.csvMapping, kept.account == nil, let own = kept.rows(from: text), !own.isEmpty else { return nil }
                    return (account, own.map { var row = $0; row.accountID = account.id; return row })
                }
                var read: StatementRead?
                do { read = try BankFormats.readOrGuess(text, accounts: data.accounts) } catch ImportError.severalAccounts where !fits.isEmpty {}
                let byKeptLayout = read.map { r in r.layout == nil && fits.contains { $0.account.id == r.rows.first?.accountID } } ?? true
                // A download with no headings and no account in it, or an empty one, is the same question: left to the
                // reader's stand-in name, two accounts' files would run together as one.
                var bare: [ParsedRow]?
                if let r = read, r.format == BankFormats.headerlessFormat, !r.rows.isEmpty, r.rows.allSatisfy({ row in
                    row.accountID == nil && (row.accountText == BankFormats.headerlessUnnamed || row.accountText.trimmingCharacters(in: .whitespaces).isEmpty)
                }) {
                    let plain = r.rows.map { var row = $0; row.accountText = ""; return row }
                    bare = plain
                    fits = data.accounts.filter { unnamedHeaderless.contains($0.id) }.map { account in
                        (account, plain.map { var row = $0; row.accountID = account.id; return row })
                    }
                }

                if byKeptLayout || bare != nil, !fits.isEmpty {
                    // Which of them it goes with: one that already has some of its rows, or whose balance it carries
                    // on from. With neither, a file covering the same days as the account is another account.
                    func likeness(_ fit: (account: Account, rows: [ParsedRow])) -> Int {
                        var trial = data
                        let already = Importer.apply(fit.rows, fileName: drop.fileName, to: &trial, today: today).record.duplicates
                        if already > 0 { return 2 + already }
                        let had = data.transactions.filter { $0.accountID == fit.account.id }.map(\.date)
                        guard let first = had.min(), let last = had.max(), let newest = fit.rows.map(\.date).max(),
                              let oldest = fit.rows.min(by: { ($0.date, -$0.index) < ($1.date, -$1.index) }) else { return 0 }
                        if oldest.date >= last, let balance = oldest.balance, balance - oldest.amount == fit.account.balance { return 2 }
                        // No days in common, and nothing else it could be: taken as another stretch of the same
                        // account, whichever of the two files was read first.
                        return fits.count == 1 && (oldest.date > last || newest < first) ? 1 : 0
                    }
                    let scored = fits.map { (fit: $0, like: likeness($0)) }
                    let best = scored.reduce(scored[0]) { $1.like > $0.like ? $1 : $0 }
                    let apart = drop.apart ?? (best.like == 0)
                    file.apart = apart
                    file.alongside = best.fit.account.id
                    if !apart {
                        rows = best.fit.rows
                    } else if let bare {
                        rows = bare
                    } else {
                        // Its own account is read by its own layout: a card laid out like a chequing account has
                        // its amounts the other way round. When that can't be worked out for certain the file isn't
                        // read as another account's would be; it's refused, and can still be added to that one.
                        guard let guess = CSVMapping.guess(text), let own = guess.mapping.rows(from: text), !own.isEmpty else {
                            file.problem = Self.problem(for: [.columns])
                            continue
                        }
                        guard guess.doubts.isEmpty else {
                            file.problem = Self.problem(for: guess.doubts)
                            continue
                        }
                        rows = own
                        layout = guess.mapping
                    }
                } else if let bare {
                    rows = bare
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
                    let key = statement.importKey.map { "named|\($0)" } ?? "\(drop.id)|\(statement.accountText)"
                    let id = ids[key] ?? UUID()
                    ids[key] = id
                    let edit = edits[key]
                    let account = data.addAccount(for: statement, name: edit?.name.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 },
                                                  kind: edit?.kind, layout: layout, today: today, id: id)
                    rows = StatementAccounts.assign(rows, of: statement, to: account)
                    if bare != nil { unnamedHeaderless.insert(id) }
                    made.append(Made(id: id, key: key, name: account.name, kind: account.kind, kindKnown: statement.kind != nil || edit?.kind != nil,
                                     balance: 0, hasBalance: false, transactions: 0, from: nil, to: nil, files: []))
                }

                let before = count(data)
                let outcome = Importer.apply(rows, fileName: drop.fileName, to: &data, today: today)
                let after = count(data)
                // A balance the bank gave, whichever of an account's files it's in. Until one has, the account's
                // nothing-as-of-its-last-row is only a stand-in, and no date on it keeps a real balance out.
                let whose = Importer.owners(of: rows, among: data.accounts)
                var latest: [UUID: ParsedRow] = [:]
                for row in rows where row.balance != nil {
                    guard let id = row.accountID ?? whose[row.accountText] else { continue }
                    if let held = latest[id], (held.date, -held.index) >= (row.date, -row.index) { continue }
                    latest[id] = row
                }
                for (id, row) in latest {
                    if !given.contains(id), let balance = row.balance, let a = data.accounts.firstIndex(where: { $0.id == id }) {
                        data.accounts[a].balance = balance
                        data.accounts[a].balanceDate = Importer.balanceDay(of: row, today: today)
                    }
                    given.insert(id)
                }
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
            if !made[i].files.isEmpty { made[i].hasBalance = given.contains(made[i].id) }
            // A balance the person typed, where no file had one: it's what the account holds today.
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

        for i in made.indices { Self.pay(&made[i], in: &data, as: edits[made[i].key]) }
        return Built(data: data, accounts: made, files: files)
    }

    /// The household as setup leaves it: the regular items the person kept are scheduled, and the profile is no
    /// longer waiting for setup. With no account made, it keeps the one a new profile starts with.
    public static func finish(_ built: Built, keeping items: [RegularItem], starter: [Account]) -> AppData {
        var data = built.data
        if data.accounts.isEmpty { data.accounts = starter }
        // An item is kept as it was found, and the data may have moved on since. Items found in an earlier
        // working-out of the same statements point at that one's transactions; and while the setup was on screen
        // something else (an assistant) may have scheduled one already, which ties its transactions to that.
        // When any isn't as it was found, each is looked up among what's found now: by the transactions it
        // shares when its own are still here, by its id when they were made afresh. One that's no longer found
        // is left out, so what's scheduled is tied to the transactions that are kept and nothing is scheduled twice.
        var items = items
        let here = Set(data.transactions.map(\.id))
        let open = Set(data.transactions.filter { $0.ruleID == nil }.map(\.id))
        if items.contains(where: { !open.isSuperset(of: $0.transactionIDs) }) {
            var now = RegularItems.find(in: data)
            items = items.compactMap { take($0, from: &now, here: here) }
        }
        for item in items { data.schedule(item) }
        data.settings.setupPending = nil
        data.settings.nextSteps = true
        return data
    }

    /// The item among `now` that an item found earlier has become, taken out of `now` so it's matched once: the
    /// one it shares most transactions with when its own are still here, the one with its id when they were made
    /// afresh. An id alone isn't enough while the transactions are the same ones: of two subscriptions alike,
    /// the one left when the other is scheduled gets the other's id.
    static func take(_ item: RegularItem, from now: inout [RegularItem], here: Set<UUID>) -> RegularItem? {
        let mine = Set(item.transactionIDs)
        let at: Int?
        if mine.isDisjoint(with: here) {
            at = now.firstIndex { $0.id == item.id }
        } else {
            func shared(_ i: Int) -> Int { now[i].transactionIDs.filter(mine.contains).count }
            at = now.indices.filter { shared($0) > 0 }.max { shared($0) < shared($1) }
        }
        return at.map { now.remove(at: $0) }
    }

    /// What the person has done about what repeats: the items they've been shown on "What repeats", and the ones
    /// they ticked or unticked themselves. Both go by item id, for the items as they were last found.
    public struct Review: Sendable, Equatable {
        public var chosen: [String: Bool] = [:]
        public var seen: Set<String> = []
        public init() {}

        /// Ticked: as the person left it, or for one they haven't touched, when it's been seen often enough to be sure.
        public func isOn(_ item: RegularItem) -> Bool { chosen[item.id] ?? item.isSure }

        /// Found, and never shown to the person. A sure one is ticked without their doing anything, so the setup
        /// isn't finished while there are any: nothing is scheduled that they haven't had in front of them.
        public func unseen(among found: [RegularItem]) -> [RegularItem] { found.filter { !seen.contains($0.id) } }

        /// These are on screen in front of the person.
        public mutating func see(_ found: [RegularItem]) { seen.formUnion(found.map(\.id)) }

        public mutating func toggle(_ item: RegularItem) {
            chosen[item.id] = !isOn(item)
            seen.insert(item.id)
        }

        /// The same for what's found now, in `data`: each tick and each look follows its item (`choices`), and an
        /// item that's new is one they haven't seen.
        public func carried(from old: [RegularItem], to new: [RegularItem], in data: AppData) -> Review {
            var next = Review()
            next.chosen = SetupDraft.choices(chosen, from: old, to: new, in: data)
            let looked = Dictionary(seen.map { ($0, true) }, uniquingKeysWith: { a, _ in a })
            next.seen = Set(SetupDraft.choices(looked, from: old, to: new, in: data).keys)
            return next
        }
    }

    /// What the person ticked or unticked themselves (by item id), carried from one finding of what repeats to
    /// the next, in `data`. Each choice follows its item's transactions, so it stays with the item it was made
    /// for; a choice for an item that's no longer found is dropped rather than left for another to inherit.
    public static func choices(_ chosen: [String: Bool], from old: [RegularItem], to new: [RegularItem], in data: AppData) -> [String: Bool] {
        guard !chosen.isEmpty else { return [:] }
        let here = Set(data.transactions.map(\.id))
        var now = new
        var carried: [String: Bool] = [:]
        for item in old {
            guard let on = chosen[item.id], let match = take(item, from: &now, here: here) else { continue }
            carried[match.id] = on
        }
        return carried
    }

    /// A card is paid from the everyday account, in full each month, unless the person said otherwise.
    static func pay(_ made: inout Made, in data: inout AppData, as edit: Edit?) {
        guard made.kind == .creditCard, let a = data.accounts.firstIndex(where: { $0.id == made.id }) else {
            made.payment = nil
            made.paidFrom = nil
            return
        }
        let payment = edit?.payment ?? CardPayment.likely(for: made.id, in: data)
        let from = edit?.paidFrom.flatMap { id in data.account(id).flatMap { $0.kind.isCash ? id : nil } } ?? FirstForecast.everyday(in: data)?.id
        made.payment = payment
        made.paidFrom = from
        data.accounts[a].cardHabit = from == nil ? nil : payment.habit
        data.accounts[a].paidFrom = from == nil || payment.habit == nil ? nil : from
    }

    /// Takes how a card is paid into what's already been worked out. Nothing else changes, so nothing is read again.
    public mutating func pay(_ account: Made, _ payment: CardPayment, from: UUID?, in built: inout Built) {
        var edit = edits[account.key] ?? Edit()
        edit.payment = payment
        edit.paidFrom = from
        edits[account.key] = edit
        guard let m = built.accounts.firstIndex(where: { $0.id == account.id }) else { return }
        Self.pay(&built.accounts[m], in: &built.data, as: edit)
    }

    /// The balance the forecast starts from was typed in, not read from a statement.
    public func balanceWasTyped(_ account: Made) -> Bool { !account.hasBalance && edits[account.key]?.balance != nil }

    /// Renames an account in what's already been worked out. A name changes nothing else, so nothing is read again.
    public mutating func rename(_ account: Made, to name: String, in built: inout Built) {
        var edit = edits[account.key] ?? Edit()
        edit.name = name
        edits[account.key] = edit
        if let i = built.accounts.firstIndex(where: { $0.id == account.id }) { built.accounts[i].name = name }
        if let i = built.data.accounts.firstIndex(where: { $0.id == account.id }) { built.data.accounts[i].name = name }
    }

    /// Takes a typed balance into what's already been worked out, for an account no statement gave one for.
    /// False when a statement did, and nothing is changed.
    @discardableResult
    public mutating func setBalance(_ account: Made, to balance: Cents, in built: inout Built, today: Day) -> Bool {
        guard let m = built.accounts.firstIndex(where: { $0.id == account.id }), !built.accounts[m].hasBalance, !built.accounts[m].files.isEmpty,
              let a = built.data.accounts.firstIndex(where: { $0.id == account.id }) else { return false }
        var edit = edits[account.key] ?? Edit()
        edit.balance = balance
        edits[account.key] = edit
        built.data.accounts[a].balance = built.data.accounts[a].kind.isDebt ? -abs(balance) : balance
        built.data.accounts[a].balanceDate = today
        built.accounts[m].balance = built.data.accounts[a].balance
        return true
    }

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
            "Financy couldn't read this file. Try your bank's QFX or OFX download."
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
    /// Nothing has used this account: it holds nothing, and nothing else in the data refers to it (no
    /// transaction, scheduled item, bill or plan).
    func isUntouched(_ id: UUID) -> Bool {
        guard let account = account(id), account.balance == 0, let json = try? JSONEncoder().encode(self),
              let text = String(data: json, encoding: .utf8) else { return false }
        // Once, as the account's own id.
        return text.components(separatedBy: id.uuidString).count == 2
    }

    /// The empty account a new profile starts with, while nothing uses it: untouched, and not made empty on
    /// purpose (an assistant's `add_account`, or a balance of zero set). The first-run setup replaces it with the
    /// accounts the person's statements make.
    func isUnusedStarter(_ id: UUID) -> Bool {
        guard let a = account(id), a.waitingForBalance != true, a.balanceSetAt == nil else { return false }
        return isUntouched(id)
    }

    /// Marks a profile that's just been made as waiting for the first-run setup, and starts it on the province
    /// its Mac's time zone suggests.
    mutating func awaitSetup(timeZone identifier: String) {
        settings.setupPending = true
        if let province = Province.guess(timeZone: identifier) { settings.home = province }
    }
}
