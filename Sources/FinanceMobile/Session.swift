import Foundation
import FinanceCore

/// One open household on the phone: its data, the day it is, the forecast worked out from them, and the last change
/// with its Undo. Each call is a thin wrapper over what the Mac app does for the same thing.
final class MobileSession: @unchecked Sendable {
    /// Serialises the calls on this session; the phone may make them from more than one thread.
    let lock = NSLock()
    private(set) var data: AppData
    private(set) var today: Day
    /// The data as last handed out (or opened), for `dirty`.
    private var saved: AppData
    private var cached: Projection?
    /// The last change, as on the Mac: only it can be undone, and only while nothing else has changed the data.
    private var lastChange: (token: String, undo: DataUndo)?
    private var changes = 0

    /// `opened` is the data as read from the file, before it was brought up to date.
    init(opened: AppData, today: Day) {
        var data = opened
        _ = data.bringUpToDate(today: today)
        self.data = data
        self.today = today
        saved = opened
    }

    var dirty: Bool { data != saved }

    var projection: Projection {
        if let cached { return cached }
        let p = ProjectionEngine.project(data, today: today)
        cached = p
        return p
    }

    /// Moves on to a later day, bringing the data up to date for it as the Mac does on opening. Never back.
    func moveOn(to day: Day) {
        guard day > today else { return }
        today = day
        set(data) { _ = $0.bringUpToDate(today: day) }
    }

    /// The bytes to write to the data file, the way the Mac writes it. From now on `dirty` compares with these.
    func bytesToSave() throws -> Data {
        let bytes = try DataFile.encode(data)
        saved = data
        return bytes
    }

    private func set(_ new: AppData, _ change: (inout AppData) -> Void = { _ in }) {
        var copy = new
        change(&copy)
        data = copy
        cached = nil
    }

    /// Makes a change with Undo, as the Mac's banner offers it. Returns the token.
    private func change(_ body: (inout AppData) throws -> Void) rethrows -> String {
        let before = data
        var copy = data
        try body(&copy)
        set(copy)
        changes += 1
        let token = "u\(changes)"
        lastChange = (token, DataUndo(before: before, after: data))
        return token
    }

    // MARK: Reading

    func context() -> ContextResult {
        let p = projection
        return ContextResult(
            today: today,
            accounts: data.accounts.map { a in
                .init(id: a.id, name: a.name, kind: a.kind.rawValue, isDebt: a.kind.isDebt,
                      countsAsCashOnHand: a.countsAsCashOnHand, takesEntries: a.takesTypedEntries,
                      balance: data.balanceToday(a, p, today: today))
            },
            categories: data.categories.map { c in
                .init(id: c.id, name: c.name, path: data.path(of: c.id), parentID: c.parentID, isIncome: c.isIncome,
                      archived: c.isArchived)
            })
    }

    func overview() -> OverviewResult {
        let p = projection
        let s = SafeToSpend.now(data, projection: p, freshness: data.freshness(today: today), today: today)
        return OverviewResult(
            today: today, cashOnHand: data.cashOnHand(p, today: today), cardsOwed: data.cardsOwed(p, today: today),
            netWorth: data.netWorth(p, today: today), safeToSpend: s.amount,
            nextPay: s.nextPay.map { .init(date: $0.day, amount: $0.amount) },
            lookAheadDays: data.settings.lookAheadDays,
            lowPoint: s.lowest.map { .init(accountID: $0.accountID, date: $0.day, balance: $0.balance, alert: $0.alert,
                                           belowAlert: $0.isBelowAlert, tightFrom: $0.tightFrom) },
            belowZero: s.belowZero, toReview: s.toReview)
    }

    func upcoming(days: Int) throws -> UpcomingResult {
        guard days >= 0 else { throw MobileError(.badRequest, "“days” should be zero or more.") }
        let p = projection
        // Clamped before adding, so a huge count can't overflow the day.
        let end = today.adding(days: min(days, today.days(until: p.through)))
        let rows = p.items.filter { $0.date <= end }.map { row($0, skipped: false) }
            + p.skipped.filter { $0.date <= end && $0.date >= today }.map { row($0, skipped: true) }
        return UpcomingResult(today: today, through: end,
                              items: rows.sorted { ($0.date, $0.skipped ? 1 : 0) < ($1.date, $1.skipped ? 1 : 0) })
    }

    private func row(_ it: ProjectedItem, skipped: Bool) -> UpcomingRow {
        let marks = !skipped && Manual.canConfirm(it) && !it.comesWithPay
        return UpcomingRow(
            id: it.id, date: it.date, due: it.expectedOn, name: it.name, detail: it.detail, amount: it.amount,
            accountID: it.accountID, toAccountID: it.toAccountID, categoryID: it.categoryID, source: Self.source(it.source),
            isLate: it.isLate, isEstimate: it.isEstimate, isTransfer: it.isTransfer, skipped: skipped, canMark: marks,
            canSkip: marks && Manual.canSkip(it), verb: Manual.canConfirm(it) ? Manual.verb(for: it, in: data) : nil)
    }

    static func source(_ s: ProjectedItem.Source) -> String {
        switch s {
        case .rule: "rule"
        case .mortgagePayment: "mortgagePayment"
        case .mortgageExtra: "mortgageExtra"
        case .cardPayment: "cardPayment"
        case .interest: "interest"
        case .retirement: "retirement"
        case .budget: "budget"
        }
    }

    func ledger(_ r: LedgerRequest) throws -> LedgerResult {
        guard data.account(r.account) != nil else { throw MobileError(.notFound, "There's no account with that id.") }
        guard r.from <= r.through else { throw MobileError(.badRequest, "“from” is after “through”.") }
        let p = projection
        let past = r.from <= today ? data.ledgerPast(r.account, from: r.from, through: min(r.through, today), showTransfers: true) : []
        let ahead = r.through >= today
            ? data.ledgerAhead(r.account, p, through: r.through, showTransfers: true).filter { $0.date >= r.from } : []
        let rows = (past + ahead).map { x in
            LedgerResult.Row(id: x.id, date: x.date, name: x.name, detail: x.detail, amount: x.amount, balance: x.balance,
                             status: Self.status(x.status), categoryID: x.categoryID, isTransfer: x.isTransfer,
                             transactionID: x.transactionID, itemID: x.item?.id, skipped: x.skipped, isManual: x.isManual)
        }
        return LedgerResult(account: r.account, from: r.from, through: r.through, forecastThrough: p.through, rows: rows)
    }

    static func status(_ s: CashFlowLedger.Status) -> String {
        switch s {
        case .cleared: "cleared"
        case .needsCategory: "needsCategory"
        case .scheduled: "scheduled"
        case .estimate: "estimate"
        }
    }

    func budget(month text: String?) throws -> BudgetResult {
        let month: Day
        if let text {
            guard text.count == 7, let d = Day(iso: text + "-01") else {
                throw MobileError(.badRequest, "“month” should be a month like 2026-12.")
            }
            month = d
        } else {
            month = today.firstOfMonth
        }
        let p = projection
        let b = BudgetEngine.month(data, projection: p, month: month)
        let pace = BudgetEngine.pace(b, today: today)
        let until = BudgetEngine.untilPayday(data, projection: p, in: b, today: today)
        return BudgetResult(
            month: AppData.monthKey(month), income: b.income, budgeted: b.budgeted, spent: b.spent, scheduled: b.scheduled,
            yoursToSpend: b.yoursToSpend, left: b.left,
            pace: .init(status: PaceStatus(status: pace.status), expectedByToday: pace.expectedByToday, daysLeft: pace.daysLeft,
                        perWeek: pace.perWeek, dayOfMonth: pace.dayOfMonth),
            untilPayday: until.map { u in
                .init(payday: u.payday, pay: u.pay, days: u.days, toSpend: u.toSpend, perDay: u.perDay, toSavings: u.toSavings,
                      goingOut: u.goingOut.map { .init(id: $0.id, date: $0.date, name: $0.name, amount: $0.amount, isPaid: $0.isPaid) })
            },
            pots: BudgetEngine.pots(data, projection: p, month: month).map { x in
                .init(categoryID: x.category.id, name: x.category.name, path: x.path, monthly: x.monthly, balance: x.balance,
                      spentThisMonth: x.spentThisMonth, target: x.target, due: x.due, short: x.short,
                      neededMonthly: x.neededMonthly, onTrack: x.onTrack)
            })
    }

    // MARK: Changing

    /// The expected item an id names, as `upcoming` or `ledger` listed it.
    private func expected(_ id: String) throws -> ProjectedItem {
        let p = projection
        let base = ProjectedItem.movementID(id)
        if let it = p.items.first(where: { $0.id == base }) { return it }
        if p.skipped.contains(where: { $0.id == base }) {
            throw MobileError(.notAllowed, "That one is skipped. Put it back first.")
        }
        throw MobileError(.notFound, "Nothing expected has that id. It may have been recorded or changed since.")
    }

    func markPaid(_ r: MarkPaidRequest) throws -> ChangeResult {
        let it = try expected(r.itemID)
        if let a = r.amount { try Self.withinLargest(a) }
        let marked: (expected: Manual.Entry, entry: Manual.Entry)
        do { marked = try Manual.marked(it, amount: r.amount, date: r.date, in: data, today: today) } catch {
            switch error {
            case .comesWithPay: throw MobileError(.notAllowed, "The RRSP contribution comes with the pay: mark the pay itself.")
            case .notMarkable: throw MobileError(.notAllowed, "\(it.name) arrives with the statement and can't be marked.")
            case .amountNotPositive: throw MobileError(.invalid, "The amount should be more than zero.")
            case .dateAfterToday: throw MobileError(.invalid, "The date is after today.")
            }
        }
        var ids: [UUID] = []
        let token = change { ids = Manual.save(marked.entry, from: .init(entry: marked.expected), in: &$0) }
        return ChangeResult(undo: token, dirty: dirty, transactionIDs: ids, date: marked.entry.date, amount: marked.entry.amount)
    }

    func skip(_ r: ItemRequest) throws -> ChangeResult {
        let it = try expected(r.itemID)
        guard !it.comesWithPay, Manual.canSkip(it), case .rule(let rule) = it.source else {
            throw MobileError(.notAllowed, it.isLate ? "\(it.name) is overdue: mark it paid instead."
                                                     : "Only one occurrence of a scheduled item can be skipped.")
        }
        let token = change { Manual.skip(rule: rule, nominal: it.nominal, in: &$0) }
        return ChangeResult(undo: token, dirty: dirty)
    }

    func unskip(_ r: ItemRequest) throws -> ChangeResult {
        let base = ProjectedItem.movementID(r.itemID)
        guard let it = projection.skipped.first(where: { $0.id == base }), case .rule(let rule) = it.source else {
            throw MobileError(.notFound, "Nothing skipped has that id.")
        }
        let token = change { Manual.unskip(rule: rule, nominal: it.nominal, in: &$0) }
        return ChangeResult(undo: token, dirty: dirty)
    }

    func record(_ r: RecordRequest) throws -> ChangeResult {
        guard let from = data.account(r.accountID) else { throw MobileError(.notFound, "There's no account with that id.") }
        guard from.takesTypedEntries else { throw Self.mortgageRefusal(from) }
        guard r.amount > 0 else { throw MobileError(.invalid, "The amount should be more than zero.") }
        try Self.withinLargest(r.amount)
        guard r.date <= today else {
            throw MobileError(.invalid, "The date is after today. Something coming up belongs in Scheduled.")
        }
        if r.kind == .transfer {
            guard let to = r.toAccountID, let dest = data.account(to) else {
                throw MobileError(.invalid, "A transfer needs the account it goes to.")
            }
            guard dest.takesTypedEntries else { throw Self.mortgageRefusal(dest) }
            guard to != r.accountID else { throw MobileError(.invalid, "A transfer goes to another account.") }
        }
        if let c = r.categoryID {
            guard let cat = data.category(c) else { throw MobileError(.notFound, "There's no category with that id.") }
            guard !cat.isArchived else { throw MobileError(.invalid, "\(cat.name) is archived.") }
        }
        let e = Manual.Entry(kind: r.kind, accountID: r.accountID, toAccountID: r.kind == .transfer ? r.toAccountID : nil,
                             amount: r.amount, date: r.date, payee: r.payee, categoryID: r.categoryID, memo: r.memo ?? "")
        var ids: [UUID] = []
        let token = change { ids = Manual.save(e, from: nil, in: &$0) }
        return ChangeResult(undo: token, dirty: dirty, transactionIDs: ids)
    }

    private static func mortgageRefusal(_ a: Account) -> MobileError {
        MobileError(.notAllowed, "\(a.name) is the mortgage: mark the mortgage payment as paid instead.")
    }

    /// A figure the app can hold, as the assistant's and the receipt reader's are checked.
    private static func withinLargest(_ amount: Cents) throws {
        guard Money.isWithinLargest(amount) else {
            throw MobileError(.invalid, "The amount is past \(Money.format(Money.cents(Money.largestDollars), decimals: false)).")
        }
    }

    func addReceipt(_ raw: Data) throws -> ChangeResult {
        let receipt: Receipt
        do { receipt = try Receipts.read(raw) } catch { throw MobileError(.invalid, error.localizedDescription) }
        var outcome = ReceiptOutcome.waiting
        let token = change { outcome = $0.addReceipt(receipt, fileName: MobileContract.receiptFileName) }
        return ChangeResult(undo: token, dirty: dirty, receipt: ReceiptOutcomeRow(outcome))
    }

    /// Records the items set to record themselves that came due, as the Mac does when it opens. No Undo, as on the Mac.
    func recordDue() -> ChangeResult {
        var copy = data
        let done = Manual.recordDue(in: &copy, today: today)
        set(copy)
        return ChangeResult(undo: nil, dirty: dirty,
                            recorded: done.map { .init(itemID: $0.id, name: $0.name, date: $0.date, amount: $0.amount) })
    }

    func undo(_ token: String) throws -> ChangeResult {
        guard let last = lastChange, last.token == token, last.undo.isSafe(on: data) else {
            throw MobileError(.undoStale, "That can't be undone any more: something else has changed since.")
        }
        set(last.undo.before)
        lastChange = nil
        return ChangeResult(undo: nil, dirty: dirty)
    }
}
