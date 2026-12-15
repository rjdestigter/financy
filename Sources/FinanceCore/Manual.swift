import Foundation

extension Account {
    /// Whether a transaction can be typed in to or from it. The mortgage's balance follows its own schedule, so its
    /// payments are marked as paid instead.
    public var takesTypedEntries: Bool { kind != .mortgage }
}

/// Changes you make by hand: transactions you type in, balances you correct, occurrences you skip.
public enum Manual {
    /// The note on an entry the app records from the forecast by itself; a pay statement may then set its amount.
    public static let automaticMemo = "Recorded automatically"

    public enum Kind: String, CaseIterable, Sendable {
        case spending, income, transfer
    }

    /// A scheduled occurrence a transaction stands for, so it comes off the forecast.
    public struct Fulfilment: Hashable, Sendable {
        /// Rule id, the mortgage's payment id, or an extra payment's id.
        public var key: UUID
        /// The scheduled date before any weekend shift.
        public var nominal: Day
        public init(key: UUID, nominal: Day) { self.key = key; self.nominal = nominal }
    }

    public struct Entry: Sendable {
        public var kind: Kind
        public var accountID: UUID
        /// Where a transfer goes.
        public var toAccountID: UUID?
        /// Positive; the kind gives the direction.
        public var amount: Cents
        public var date: Day
        public var payee: String
        public var categoryID: UUID?
        public var memo: String
        public var fulfils: Fulfilment?
        /// What it was made up of. Not for transfers.
        public var lines: [LineItem]

        public init(kind: Kind, accountID: UUID, toAccountID: UUID? = nil, amount: Cents, date: Day, payee: String,
                    categoryID: UUID? = nil, memo: String = "", fulfils: Fulfilment? = nil, lines: [LineItem] = []) {
            self.kind = kind; self.accountID = accountID; self.toAccountID = toAccountID; self.amount = amount
            self.date = date; self.payee = payee; self.categoryID = categoryID; self.memo = memo; self.fulfils = fulfils
            self.lines = lines
        }
    }

    /// Adds a transaction typed in by hand. A transfer adds both sides. Without an explicit fulfilment,
    /// it's matched to a scheduled item the same way an imported one is.
    /// - Parameter recordedAt: keep the original time when editing, so an entry already counted in a
    ///   balance you've since corrected isn't counted twice.
    @discardableResult
    public static func record(_ e: Entry, in data: inout AppData, recordedAt: Date = Date()) -> [UUID] {
        let signed = e.kind == .income ? e.amount : -e.amount
        let payee = e.payee.trimmingCharacters(in: .whitespaces)
        var main = Transaction(accountID: e.accountID, date: e.date, payee: payee.isEmpty ? defaultPayee(e, data) : payee,
                               amount: signed, categoryID: e.categoryID,
                               isTransfer: e.kind == .transfer, memo: e.memo)
        main.recordedAt = recordedAt
        if e.kind != .transfer && !e.lines.isEmpty { main.lines = e.lines }
        if let f = e.fulfils {
            main.settle(f)
        } else {
            let cal = BusinessCalendar(years: (e.date.year - 1)...(e.date.year + 1), settings: data.settings)
            Importer.match(&main, in: data, calendar: cal, already: data.transactions)
            if main.categoryID == nil, !main.isTransfer, let r = data.rule(main.ruleID) { main.categoryID = r.categoryID }
        }
        var added = [main]
        if e.kind == .transfer, let to = e.toAccountID, to != e.accountID {
            let pair = UUID()
            added[0].pairID = pair
            // The side it arrives on isn't filed: the money is counted once, where it left.
            var other = Transaction(accountID: to, date: e.date, payee: added[0].payee, amount: e.amount,
                                    categoryID: nil, isTransfer: true, memo: e.memo)
            other.recordedAt = recordedAt
            other.pairID = pair
            added.append(other)
        }
        data.transactions.append(contentsOf: added)
        // A mortgage payment is split into interest, principal and property tax; an extra one can change earlier splits,
        // its plan deleted since too.
        if let m = data.mortgage, added[0].ruleID == m.paymentRuleID || m.extras.contains(where: { $0.id == added[0].ruleID })
            || (added[0].fulfills != nil && e.toAccountID == m.accountID) {
            data.splitMortgagePayments()
        }
        // A pay deposit is split into its statement's lines.
        if !data.jobs.isEmpty, data.job(forRule: added[0].ruleID) != nil || added[0].amount > 0 { data.applyPayStatements() }
        return added.map(\.id)
    }

    /// Removes a transaction, and the other side of a transfer you typed in.
    public static func delete(_ id: UUID, in data: inout AppData) {
        guard let t = data.transactions.first(where: { $0.id == id }) else { return }
        data.transactions.removeAll { x in
            x.id == id || (t.pairID != nil && x.pairID == t.pairID && x.isManual)
        }
    }

    /// The other side of a transfer typed in by hand.
    public static func partner(of t: Transaction, in data: AppData) -> Transaction? {
        guard let p = t.pairID else { return nil }
        return data.transactions.first { $0.pairID == p && $0.id != t.id }
    }

    /// Sets what the bank shows right now. Everything up to now is taken as included.
    public static func setBalance(_ account: UUID, to balance: Cents, today: Day, in data: inout AppData, now: Date = Date()) {
        guard let i = data.accounts.firstIndex(where: { $0.id == account }) else { return }
        data.accounts[i].balance = balance
        data.accounts[i].balanceDate = today
        data.accounts[i].balanceSetAt = now
        // A balance set by hand is the account's own: a download from before it doesn't replace it.
        data.accounts[i].waitingForBalance = nil
        if data.mortgage?.accountID == account {
            data.mortgage!.balance = -balance
            data.mortgage!.balanceDate = today
        }
    }

    /// Records what's due of the rules set to record themselves, as if the app had been opened every day since it was
    /// last open (`AppData.autoRecordedThrough`): each occurrence on its own day, from the data as it was that day.
    /// Nothing from before then is gone back for: it may have been paused, deleted, or not on the schedule as it was.
    /// A file that doesn't say when it was last open gets what's in today's forecast.
    /// - Returns: the scheduled items that were recorded, oldest first.
    @discardableResult
    public static func recordDue(in data: inout AppData, today: Day, now: Date = Date()) -> [ProjectedItem] {
        let rules = data.rules.filter(\.recordsAutomatically)
        guard !rules.isEmpty else { return [] }
        var days: Set<Day> = [today]
        if let last = data.autoRecordedThrough, last < today {
            // The next day's forecast still has late payments from the days before it. After that, only a day
            // something's due can have anything to record: a payment is recorded on its date whatever's in the account.
            let next = last.adding(days: 1)
            let cal = BusinessCalendar(years: (last.year - 1)...(today.year + 1), settings: data.settings)
            days.insert(next)
            for r in rules where r.isActive {
                days.formUnion(r.occurrences(from: next, through: today, calendar: cal).map(\.actual))
            }
        }
        var done: [ProjectedItem] = []
        for day in days.sorted() {
            done += autoRecord(in: &data, projection: ProjectionEngine.project(data, today: day), today: day, now: now)
        }
        // Never back: a clock that was wrong for a while doesn't make the app look unopened since.
        data.autoRecordedThrough = max(data.autoRecordedThrough ?? today, today)
        return done
    }

    /// Records every occurrence in a forecast that's due by its first day, `today`, of the rules set to record
    /// themselves, as scheduled. A forecast has only a few days' late payments: `recordDue` covers a longer time away.
    /// Each occurrence is recorded once: delete one and it isn't recorded again.
    /// - Returns: the scheduled items that were recorded.
    @discardableResult
    public static func autoRecord(in data: inout AppData, projection p: Projection, today: Day, now: Date = Date()) -> [ProjectedItem] {
        var done: [ProjectedItem] = []
        // Payments due on the same date are recorded together, so what's been recorded is taken from before this run.
        let recorded = Dictionary(data.rules.map { ($0.id, $0.recordedByApp) }, uniquingKeysWith: { a, _ in a })
        let taken = Settlements(data.transactions)
        // The RRSP contribution that comes off a pay isn't a payment of its own: recording it would count as the pay.
        for it in p.items where it.date <= today && !it.comesWithPay {
            guard case .rule(let id) = it.source, let i = data.rules.firstIndex(where: { $0.id == id }) else { continue }
            let r = data.rules[i]
            guard r.isActive, let from = r.autoRecordFrom, it.nominal >= from || (!it.isLate && it.date >= from),
                  recorded[id]?.contains(it.nominal) != true else { continue }
            // A transfer worked out on its day (as needed, or all that's there) is in the forecast without being checked
            // against what's recorded already, or against a balance as of that day or later, which has it.
            guard !taken.isMatched(it.id) else { continue }
            if !it.isLate, let a = data.account(it.accountID), a.balanceDate >= it.date { continue }
            let kind: Kind = it.toAccountID != nil ? .transfer : it.amount > 0 ? .income : .spending
            let ids = record(Entry(kind: kind, accountID: it.accountID, toAccountID: it.toAccountID, amount: abs(it.amount),
                                   date: it.isLate ? min(it.expectedOn, today) : it.date, payee: it.name, categoryID: it.categoryID,
                                   memo: Manual.automaticMemo, fulfils: Fulfilment(key: id, nominal: it.nominal),
                                   lines: it.toAccountID == nil ? (it.lines ?? []) : []),
                             in: &data, recordedAt: now)
            // The side a transfer arrives on, in an account whose balance is as of a later day, is in that balance
            // already, like any entry older than the balance.
            for k in data.transactions.indices where ids.dropFirst().contains(data.transactions[k].id) {
                if let a = data.account(data.transactions[k].accountID), a.balanceDate > data.transactions[k].date {
                    data.transactions[k].recordedAt = nil
                }
            }
            data.noteRecordedByApp(rule: id, nominal: it.nominal)
            done.append(it)
        }
        return done
    }

    /// Scheduled items that can be marked as having happened: everything but interest and growth, which arrive
    /// with the statement.
    public static func canConfirm(_ it: ProjectedItem) -> Bool {
        switch it.source {
        case .interest, .budget: return false // the budget's spending happens as you spend, not in one go
        default: return true
        }
    }

    /// "paid", "received" or "done", for buttons and messages about marking a scheduled item.
    public static func verb(for it: ProjectedItem, in data: AppData) -> String {
        if it.amount > 0 && !it.isTransfer { return "received" }
        if it.isTransfer, let to = data.account(it.toAccountID), !to.kind.isDebt { return "done" }
        return "paid"
    }

    /// What recording a scheduled item writes: its amount and accounts, dated today (or when it was expected, if
    /// it's overdue), standing for that occurrence so it comes off the forecast. Nil for one that can't be marked.
    public static func entry(for it: ProjectedItem, in data: AppData, today: Day) -> Entry? {
        guard canConfirm(it) else { return nil }
        let fulfils: Fulfilment? = switch it.source {
        case .rule(let id): .init(key: id, nominal: it.nominal)
        case .mortgageExtra(let id): .init(key: id, nominal: it.nominal)
        case .mortgagePayment: data.mortgage.map { .init(key: $0.paymentRuleID, nominal: it.nominal) }
        case .cardPayment, .interest, .retirement, .budget: nil // worked out from the balance or the plan, not a schedule
        }
        let kind: Kind = it.toAccountID != nil ? .transfer : it.amount > 0 ? .income : .spending
        // A card payment is worked out from what's owed now, so one marked paid late goes through today.
        let backdated: Bool = if case .cardPayment = it.source { false } else { it.isLate }
        return Entry(kind: kind, accountID: it.accountID, toAccountID: it.toAccountID, amount: abs(it.amount),
                     date: backdated ? min(it.expectedOn, today) : today, payee: it.name, categoryID: it.categoryID,
                     fulfils: fulfils, lines: kind == .transfer ? [] : (it.lines ?? []))
    }

    /// What marking an item shown in a list records (`entry(for:in:today:)`), the side a transfer arrives on marking the
    /// transfer. Nil when it's no longer expected or can't be marked.
    public static func entry(forShown id: String, in p: Projection, data: AppData) -> (item: ProjectedItem, entry: Entry)? {
        guard let it = p.items.first(where: { $0.id == ProjectedItem.movementID(id) }), let e = entry(for: it, in: data, today: p.today) else { return nil }
        return (it, e)
    }

    /// Why a scheduled item wasn't marked as happened.
    public enum MarkRefusal: Error, Equatable, Sendable {
        /// The payroll RRSP contribution stands for its pay: marking it would mark the whole pay.
        case comesWithPay
        /// Interest or growth, or the budget's spending: nothing to mark.
        case notMarkable
        case amountNotPositive
        case dateAfterToday
    }

    /// What marking a scheduled item as happened records, with the amount or date it actually had when given. A
    /// different amount no longer adds up to a bill's lines, so it's recorded whole. Save `entry` from `expected`.
    public static func marked(_ it: ProjectedItem, amount: Cents? = nil, date: Day? = nil, in data: AppData,
                              today: Day) throws(MarkRefusal) -> (expected: Entry, entry: Entry) {
        guard !it.comesWithPay else { throw .comesWithPay }
        guard let expected = entry(for: it, in: data, today: today) else { throw .notMarkable }
        var e = expected
        if let amount {
            guard amount > 0 else { throw .amountNotPositive }
            if amount != e.amount { e.amount = amount; e.lines = [] }
        }
        if let date {
            guard date <= today else { throw .dateAfterToday }
            e.date = date
        }
        return (expected, e)
    }

    /// Scheduled items one occurrence of can be skipped: a recurring item's, not one that's overdue (mark it paid or
    /// change it instead), and not what the app works out (a card payment, the mortgage, interest, the budget).
    public static func canSkip(_ it: ProjectedItem) -> Bool {
        guard canConfirm(it), case .rule = it.source else { return false }
        return !it.isLate
    }

    /// Skips a payment due on `nominal`: one of them, when there are two on that date.
    public static func skip(rule: UUID, nominal: Day, in data: inout AppData) {
        guard let i = data.rules.firstIndex(where: { $0.id == rule }) else { return }
        var s = data.rules[i].skipped ?? []
        if s.filter({ $0 == nominal }).count < max(1, unrecorded(data.rules[i], nominal, data)) {
            s.append(nominal); s.sort()
            data.dropMove(rule: i, nominal: nominal)
        }
        data.rules[i].setSkipped(s)
    }

    /// Puts back a skipped payment due on `nominal`: one of them, when two on that date are skipped.
    public static func unskip(rule: UUID, nominal: Day, in data: inout AppData) {
        guard let i = data.rules.firstIndex(where: { $0.id == rule }), let s = data.rules[i].skipped else { return }
        // A skip the schedule has no payment left for, since the item was changed or the payment recorded, goes too.
        let left = min(s.filter { $0 == nominal }.count, unrecorded(data.rules[i], nominal, data)) - 1
        let kept = (s.filter { $0 != nominal } + Array(repeating: nominal, count: max(0, left))).sorted()
        data.rules[i].setSkipped(kept.isEmpty ? nil : kept)
    }

    /// How many payments the item has on a scheduled date that no transaction stands for.
    private static func unrecorded(_ r: RecurringRule, _ nominal: Day, _ data: AppData) -> Int {
        let cal = BusinessCalendar(years: (nominal.year - 1)...(nominal.year + 1), settings: data.settings)
        return r.schedule.payments(on: nominal, calendar: cal)
            - Settlements(data.transactions).matches(r.id, on: nominal)
    }

    static func defaultPayee(_ e: Entry, _ data: AppData) -> String {
        switch e.kind {
        case .transfer: "Transfer to \(data.account(e.toAccountID)?.name ?? "another account")"
        case .income: "Money in"
        case .spending: data.category(e.categoryID)?.name ?? "Spending"
        }
    }
}
