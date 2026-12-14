import Foundation
import FinanceCore

/// How a scheduled payment ends today: matched to a transaction, skipped, or recorded by the app (issue #148).
/// These write down the engine as it is, so the next change here can tell what it moved. Made-up households only.
///
/// Kept steady: `today` is always passed in, every entry is recorded at one fixed time, nothing compares or prints an
/// item's id (it holds ids made at run time), the replay's randomness is seeded, and money is compared in cents.
///
/// Rules already pinned elsewhere, so not copied here:
/// - Rule 2, how many payments a date has: `SameDayPaymentsChecks.markedOneAtATime`, `SkippedBillChecks.sameDayPayments`.
/// - Rule 5, never more skips than payments, and once on a date with one: `SameDayPaymentsChecks.skippedOneAtATime`.
/// - Rule 8, the second way (same item and date, any amount): `BillFileTests.statementReplacesAnEstimatedPayment`.
/// - Rule 10, two payments on one date both recorded by the app: `SameDayPaymentsChecks.recordedAutomatically`.
/// - Rule 11, a bill that arrives corrects an app-recorded payment's amount: `BillFileTests` in `Checks.swift`.
/// - Rule 12, skips travel with the item, so the retirement trial's "Put It Back" undoes one: no check. That's in
///   the app target (`Store.swift`, `PlayPlan.swift`), which these checks can't reach.
/// - Rule 13, the mortgage set-up clears the links of the item it replaces:
///   `MortgageSetUpChecks.replacesItsScheduledPayment`. The rest of rule 13 is #144, #145 and #147: not pinned.
/// - A skipped as-needed or whole-balance transfer (#42): `ScheduledMovesChecks.skippedAsNeeded`, `.skippedWholeBalance`.
/// - A skipped pay adds no payroll RRSP row (#41): `RetirementChecks.skippedPayAddsNoRRSP`.
struct SettlementChecks {
    /// When every entry here is recorded: a fixed time, so a balance set "now" never lands either side of it by chance.
    static let at = Date(timeIntervalSince1970: 1_796_000_000)

    // MARK: - Reading and doing

    func forecast(_ d: AppData, _ today: Day, months: Int = 3) -> Projection { ProjectionEngine.project(d, today: today, months: months) }

    @discardableResult
    func record(_ e: Manual.Entry, _ d: inout AppData) -> UUID { Manual.record(e, in: &d, recordedAt: Self.at)[0] }

    /// Marks a forecast item as paid, as the app's button does.
    @discardableResult
    func markPaid(_ it: ProjectedItem?, _ d: inout AppData, today: Day) -> UUID? {
        guard let it, let e = Manual.entry(for: it, in: d, today: today) else { expect(false, "nothing to mark paid"); return nil }
        return record(e, &d)
    }

    /// A transaction typed in with no link: matched the way the app matches one.
    @discardableResult
    func typeIn(_ d: inout AppData, _ account: UUID, _ amount: Cents, on day: Day, _ payee: String, memo: String = "") -> UUID {
        record(.init(kind: amount > 0 ? .income : .spending, accountID: account, amount: abs(amount), date: day, payee: payee, memo: memo), &d)
    }

    func row(_ day: Day, _ text: String, _ amount: Cents, key: String = "cheq-0", index: Int = 0) -> ParsedRow {
        ParsedRow(accountText: key, date: day, description: text, amount: amount, index: index)
    }

    @discardableResult
    func importRows(_ rows: [ParsedRow], _ d: inout AppData, today: Day, file: String = "made-up.csv") -> ImportRecord {
        Importer.apply(rows, fileName: file, to: &d, today: today).record
    }

    /// Which payment of its date an item is: 1, or 2 for the second. The id ends in `|2` for a second one.
    func turn(_ it: ProjectedItem) -> Int { it.id.split(separator: "|").last.flatMap { Int($0) } ?? 1 }

    /// An item by what it is, never by its id.
    func seen(_ it: ProjectedItem) -> String { "\(it.name) \(it.nominal) on \(it.date) \(it.amount)\(it.isLate ? " late" : "")" }
    func seen(_ items: [ProjectedItem]) -> [String] { items.map(seen).sorted() }
    func seen(_ t: Transaction) -> String {
        "\(t.date) \(t.payee) \(t.amount) \(t.isManual ? "typed in" : "statement") fulfils \(t.fulfills.map { "\($0)" } ?? "-")"
    }
    func seen(_ ts: [Transaction]) -> [String] { ts.map(seen).sorted() }

    /// Every account's end-of-day balance, by account name, each day from `first` through `last`.
    func balances(_ p: Projection, _ d: AppData, from first: Day, through last: Day) -> [String] {
        var out: [String] = []
        for a in d.accounts.sorted(by: { $0.name < $1.name }) {
            var day = first
            while day <= last { out.append("\(a.name) \(day) \(p.balance(a.id, on: day) ?? 0)"); day = day.adding(days: 1) }
        }
        return out
    }

    /// The sum of every account, each day from `first` through `last`.
    func sums(_ p: Projection, _ d: AppData, from first: Day, through last: Day) -> [Cents] {
        var out: [Cents] = [], day = first
        while day <= last { out.append(d.accounts.reduce(0) { $0 + (p.balance($1.id, on: day) ?? 0) }); day = day.adding(days: 1) }
        return out
    }

    /// The forecast as the checks compare it: what's expected, what's skipped, and every balance for 90 days.
    func picture(_ d: AppData, _ today: Day) -> [String] {
        let p = forecast(d, today)
        return seen(p.items).map { "expected " + $0 } + seen(p.skipped).map { "skipped " + $0 }
            + balances(p, d, from: today, through: today.adding(days: 90))
    }

    /// The bill plan by category name, for the 90 days from `today`.
    func billPlan(_ d: AppData, _ today: Day) -> [String] {
        d.billPlan(from: today, through: today.adding(days: 90)).map { "\(d.category($0.key)?.name ?? "?") \($0.value)" }.sorted()
    }

    // MARK: - Households

    /// Chequing with $3,000 as of 6 Dec 2026, and Internet $90 on the 15th of each month.
    func internet() -> (data: AppData, chequing: UUID, rule: UUID) {
        let c = Account(name: "Chequing", kind: .chequing, balance: 300_000, balanceDate: Day(2026, 12, 6), importKey: "cheq-0")
        let r = RecurringRule(name: "Internet", direction: .expense, amount: .fixed(9_000),
                              schedule: Schedule(.monthly(.day(15)), start: Day(2026, 1, 1)), accountID: c.id, matchText: ["internet"])
        return (AppData(accounts: [c], rules: [r]), c.id, r.id)
    }

    /// Chequing with $5,000 as of 10 Apr 2027, and a sitter paid $160 twice a month on the 30th and the last day:
    /// two payments on 30 Apr, one on 30 May and one on 31 May.
    func sitter() -> (data: AppData, chequing: UUID, rule: UUID) {
        let c = Account(name: "Chequing", kind: .chequing, balance: 500_000, balanceDate: Day(2027, 4, 10), importKey: "cheq-0")
        let r = RecurringRule(name: "Babysitter", direction: .expense, amount: .fixed(16_000),
                              schedule: Schedule(.twiceMonthly(.day(30), .last), start: Day(2027, 4, 1)), accountID: c.id,
                              matchText: ["babysitter"])
        return (AppData(accounts: [c], rules: [r]), c.id, r.id)
    }

    /// How many payments the sitter's schedule makes on a date: two on the 30th of a 30-day month.
    func sitterPayments(_ day: Day) -> Int {
        let last = Day.daysIn(day.year, day.month)
        if day.day == last { return last == 30 ? 2 : 1 }
        return day.day == 30 ? 1 : 0
    }

    /// A $250,000 mortgage paid $1,600 on the 1st from chequing, $250 of it property tax; savings beside it.
    func mortgage() -> (data: AppData, chequing: UUID, savings: UUID, config: MortgageConfig) {
        let cheq = Account(name: "Chequing", kind: .chequing, balance: 600_000, balanceDate: Day(2026, 11, 28), importKey: "cheq-0")
        let sav = Account(name: "Savings", kind: .savings, balance: 900_000, balanceDate: Day(2026, 11, 28))
        let mort = Account(name: "Mortgage", kind: .mortgage, balance: -15_000_000, balanceDate: Day(2026, 11, 1), includeInCash: false)
        let cfg = MortgageConfig(accountID: mort.id, payFromAccountID: cheq.id, balance: 15_000_000, balanceDate: Day(2026, 11, 1),
                                 annualRate: 0.045, payments: [PaymentChange(from: Day(2024, 8, 1), amount: 160_000, taxPortion: 25_000)],
                                 paymentSchedule: Schedule(.monthly(.day(1)), start: Day(2024, 8, 1)), originalAmount: 25_000_000,
                                 termName: "5-year closed", termStart: Day(2026, 8, 20), renewalDate: Day(2031, 8, 20),
                                 paymentMatchText: ["transfer out to loan"])
        var d = AppData(accounts: [cheq, sav, mort],
                        categories: [FinanceCore.Category(name: "Mortgage", group: "Mortgage", monthlyBudget: 160_000)], mortgage: cfg)
        // An older file's mortgage gets its interest, principal and property tax categories this way.
        d.version = 1
        d.migrate()
        return (d, cheq.id, sav.id, cfg)
    }

    // MARK: - 1. One check per rule

    /// Rule 1: a turn is a rank counted again on every read. Matches come first, in file order, then skips; removing a
    /// match moves everything behind it down.
    func turnsCloseUp() {
        // The app takes no typed-in date after today, so it's typed in the day before it's due.
        let today = Day(2026, 12, 14), due = Day(2026, 12, 15)
        var (d, chequing, rule) = internet()
        func internetOn(_ items: [ProjectedItem]) -> [ProjectedItem] { items.filter { $0.name == "Internet" && $0.nominal == due } }
        Manual.skip(rule: rule, nominal: due, in: &d)
        var p = forecast(d, today)
        expect(internetOn(p.items).isEmpty && internetOn(p.skipped).count == 1, "skipped: \(seen(p.skipped))")
        // A $90 payment typed in is matched to the 15th: the skip slides behind it, to a turn the schedule doesn't make.
        let paid = typeIn(&d, chequing, -9_000, on: today, "Internet")
        expect(d.transactions.first?.ruleID == rule && d.transactions.first?.fulfills == due, "\(seen(d.transactions))")
        p = forecast(d, today)
        expect(internetOn(p.items).isEmpty && internetOn(p.skipped).isEmpty, "matched: \(seen(p.items)) skipped \(seen(p.skipped))")
        expect(p.balance(chequing, on: due.adding(days: 1)) == 291_000, "\(p.balance(chequing, on: due.adding(days: 1)) ?? 0)")
        expect(d.rule(rule)?.skipped == [due], "the skip is still saved")
        // Deleted, the skip is the 15th's again.
        Manual.delete(paid, in: &d)
        p = forecast(d, today)
        expect(internetOn(p.items).isEmpty && internetOn(p.skipped).count == 1, "skipped again: \(seen(p.skipped))")
        expect(p.balance(chequing, on: due.adding(days: 1)) == 300_000, "\(p.balance(chequing, on: due.adding(days: 1)) ?? 0)")

        // Two payments on a date, both marked paid, the first deleted: the second is now turn 1, and the open one is turn 2.
        var (s, _, sitter) = self.sitter()
        let sitterDay = Day(2027, 4, 30), sitterToday = Day(2027, 4, 20)
        func open(_ s: AppData) -> [ProjectedItem] { forecast(s, sitterToday).items.filter { $0.source == .rule(sitter) && $0.nominal == sitterDay } }
        let first = markPaid(open(s).first, &s, today: sitterToday)
        markPaid(open(s).first, &s, today: sitterToday)
        expect(open(s).isEmpty)
        if let first { Manual.delete(first, in: &s) }
        expect(open(s).map(turn) == [2], "the one left open is the second: \(open(s).map(turn))")
        // A skip then takes the second's place, behind the one match left.
        Manual.skip(rule: sitter, nominal: sitterDay, in: &s)
        let skipped = forecast(s, sitterToday).skipped.filter { $0.nominal == sitterDay }
        expect(open(s).isEmpty && skipped.map(turn) == [2], "skipped: \(skipped.map(turn))")
    }

    /// Rule 2: for the forecast and the bill plan, payments on one date are alike: which is "first" changes no balance.
    /// A statement's row that replaces a typed-in entry goes to the end of the file, so it's the last match on its date.
    func turnsAreAlike() {
        let today = Day(2027, 4, 20), due = Day(2027, 4, 30)
        let (start, _, rule) = sitter()
        func open(_ d: AppData) -> [ProjectedItem] { forecast(d, today).items.filter { $0.source == .rule(rule) && $0.nominal == due } }
        // Marking the first or the second paid comes to the same forecast.
        var a = start, b = start
        markPaid(open(a).first, &a, today: today)
        markPaid(open(b).last, &b, today: today)
        expect(picture(a, today) == picture(b, today), "the first or the second paid")
        // The same for skipping, from either order of a match and a skip.
        var c = start, e = start
        Manual.skip(rule: rule, nominal: due, in: &c)
        markPaid(open(c).first, &c, today: today)
        markPaid(open(e).first, &e, today: today)
        Manual.skip(rule: rule, nominal: due, in: &e)
        expect(picture(c, today) == picture(e, today), "a skip and a payment, either order")

        // Both typed in, then a statement row for the first: the row is last in the file, and nothing else changes.
        var f = start
        let one = typeIn(&f, f.accounts[0].id, -16_000, on: due, "Babysitter", memo: "first")
        typeIn(&f, f.accounts[0].id, -16_000, on: due, "Babysitter", memo: "second")
        let before = picture(f, due)
        importRows([row(due, "BABYSITTER E-TRANSFER", -16_000)], &f, today: due)
        let mine = f.transactions.filter { $0.ruleID == rule && $0.fulfills == due }
        expect(mine.count == 2 && !f.transactions.contains { $0.id == one }, "the first is replaced: \(seen(f.transactions))")
        expect(mine.map(\.memo) == ["second", "first"] && mine.last?.isManual == false, "the row is last: \(mine.map(\.memo))")
        expect(picture(f, due) == before, "the forecast is as it was")

        // The bill plan: one of two bill payments on a date marked paid, the first or the second, plans the same.
        let billToday = Day(2026, 12, 7)
        var demo = Demo.make(today: billToday)
        guard let i = demo.rules.firstIndex(where: { $0.name == "Enmax" }) else { return expect(false, "the demo has a bill") }
        demo.rules[i].schedule = Schedule(.twiceMonthly(.day(30), .last), start: Day(2027, 4, 1))
        let enmax = demo.rules[i].id
        func enmaxOpen(_ d: AppData) -> [ProjectedItem] {
            forecast(d, billToday, months: 6).items.filter { $0.source == .rule(enmax) && $0.nominal == due }
        }
        expect(enmaxOpen(demo).count == 2, "two bill payments on \(due)")
        var g = demo, h = demo
        Manual.skip(rule: enmax, nominal: due, in: &g)
        markPaid(enmaxOpen(h).first, &h, today: billToday)
        Manual.skip(rule: enmax, nominal: due, in: &h)
        var k = demo
        markPaid(enmaxOpen(k).last, &k, today: billToday)
        Manual.skip(rule: enmax, nominal: due, in: &k)
        func plan(_ d: AppData) -> [String] {
            d.billPlan(from: due, through: due).map { "\(d.category($0.key)?.name ?? "?") \($0.value)" }.sorted()
        }
        expect(plan(h) == plan(k) && plan(h) == plan(g), "one skipped plans one, whichever was paid: \(plan(g)) \(plan(h)) \(plan(k))")
        expect(!plan(g).isEmpty)
    }

    /// Rule 3: the mortgage counts its own turns, among money leaving the pay-from account for that date. The first
    /// carries the interest.
    func mortgageCountsItsOwn() {
        let today = Day(2026, 12, 1), due = Day(2026, 12, 1)
        var (d, chequing, savings, cfg) = mortgage()
        // Marked paid from savings: "From" changed in the sheet, which keeps the link.
        guard let it = forecast(d, today).items.first(where: { $0.source == .mortgagePayment && $0.nominal == due }),
              var e = Manual.entry(for: it, in: d, today: today) else { return expect(false, "a payment due \(due)") }
        e.accountID = savings
        record(e, &d)
        // The chequing statement brings the bank's own row: matched to the 1st as well (rule 7).
        let out = importRows([row(due, "TRANSFER OUT TO LOAN", -160_000)], &d, today: today)
        expect(out.matched == 1 && out.replacedManual == 0, "matched \(out.matched), replaced \(out.replacedManual ?? -1)")
        let mine = d.transactions.filter { $0.ruleID == cfg.paymentRuleID && $0.fulfills == due }
        expect(mine.map { d.account($0.accountID)?.name ?? "?" } == ["Savings", "Chequing"], "\(seen(mine))")
        // The row is second in the file, but the first leaving chequing: it carries the interest.
        guard let fromChequing = mine.first(where: { $0.accountID == chequing }) else { return }
        let lines = (fromChequing.lines ?? []).map { "\($0.name) \($0.amount)" }
        expect(lines == ["Interest 54868", "Principal 80132", "Property tax 25000"], "\(lines)")
        // The one from savings isn't split.
        expect(mine.first?.lines == nil, "\(String(describing: mine.first?.lines))")
        // Asked as the first of the date it carries the interest; as the second, which counting among all matches
        // would make it, none.
        let cal = BusinessCalendar(years: 2023...2028, settings: d.settings)
        let splitter = MortgageSplitter(d.mortgage!, transactions: d.transactions, calendar: cal, through: due)
        let interest = [1, 2].map { splitter.split(nominal: due, turn: $0, amount: 160_000, paid: due)?.interest }
        expect(interest == [54_868, 0], "\(interest)")
    }

    /// Rule 4: a payment that arrives for a skipped occurrence wins: it's matched and the skip sits behind it. With no
    /// payment left for it, the skip does nothing, and putting it back removes it.
    func paymentBeatsSkip() {
        let today = Day(2026, 12, 16), due = Day(2026, 12, 15)
        let (start, chequing, rule) = internet()
        func on(_ items: [ProjectedItem]) -> [ProjectedItem] { items.filter { $0.source == .rule(rule) && $0.nominal == due } }
        // Typed in.
        var d = start
        Manual.skip(rule: rule, nominal: due, in: &d)
        typeIn(&d, chequing, -9_000, on: Day(2026, 12, 14), "Internet")
        var p = forecast(d, today)
        expect(d.transactions.first?.fulfills == due && on(p.items).isEmpty && on(p.skipped).isEmpty, "\(seen(p.skipped))")
        // Skipping again adds nothing: there's no payment left.
        Manual.skip(rule: rule, nominal: due, in: &d)
        expect(d.rule(rule)?.skipped == [due], "\(d.rule(rule)?.skipped ?? [])")
        Manual.unskip(rule: rule, nominal: due, in: &d)
        expect(d.rule(rule)?.skipped == nil, "put back, the skip is gone: \(d.rule(rule)?.skipped ?? [])")
        p = forecast(d, today)
        expect(on(p.items).isEmpty && on(p.skipped).isEmpty)

        // A statement's row, the same.
        var s = start
        Manual.skip(rule: rule, nominal: due, in: &s)
        importRows([row(Day(2026, 12, 16), "INTERNET CO", -9_000)], &s, today: today)
        p = forecast(s, today)
        expect(s.transactions.first?.fulfills == due && on(p.items).isEmpty && on(p.skipped).isEmpty, "\(seen(s.transactions))")
        Manual.unskip(rule: rule, nominal: due, in: &s)
        expect(s.rule(rule)?.skipped == nil)
        // The match stays when the skip goes: the 15th is still paid.
        expect(on(forecast(s, today).items).isEmpty)
    }

    /// Rule 5: a date takes at most as many skips as it has payments left, and at least one.
    /// (Never more than it has at all: `SameDayPaymentsChecks.skippedOneAtATime`.)
    func skipsUpToWhatsLeft() {
        let today = Day(2027, 4, 20), due = Day(2027, 4, 30)
        var (d, _, rule) = sitter()
        func open(_ d: AppData) -> [ProjectedItem] { forecast(d, today).items.filter { $0.source == .rule(rule) && $0.nominal == due } }
        let start = d
        markPaid(open(d).first, &d, today: today)
        Manual.skip(rule: rule, nominal: due, in: &d)
        Manual.skip(rule: rule, nominal: due, in: &d)
        expect(d.rule(rule)?.skipped == [due], "one paid, one left to skip: \(d.rule(rule)?.skipped ?? [])")
        // Both paid: still one skip is taken, and it does nothing.
        var both = start
        markPaid(open(both).first, &both, today: today)
        markPaid(open(both).first, &both, today: today)
        let before = picture(both, today)
        Manual.skip(rule: rule, nominal: due, in: &both)
        Manual.skip(rule: rule, nominal: due, in: &both)
        expect(both.rule(rule)?.skipped == [due], "at least one: \(both.rule(rule)?.skipped ?? [])")
        expect(picture(both, today) == before, "and it changes nothing")
    }

    /// Rule 6: as-needed and whole-balance transfers go by the day. A match never takes one off the forecast: what's
    /// left is worked out from the balances. A skip counts for the date whatever its turn.
    func dayTransfersGoByDate() {
        let today = Day(2026, 12, 5), day = Day(2027, 1, 15)
        let a = Account(name: "Old savings", kind: .savings, balance: 500_000, balanceDate: Day(2026, 12, 4))
        let b = Account(name: "New savings", kind: .savings, balance: 0, balanceDate: Day(2026, 12, 4))
        var d = AppData(accounts: [a, b])
        let r = d.lumpTransfer(from: a, to: b, on: day, amount: nil, today: today)
        d.rules = [r]
        let after = day.adding(days: 1)
        func both(_ p: Projection) -> [Cents] { [p.balance(a.id, on: after) ?? -1, p.balance(b.id, on: after) ?? -1] }
        expect(both(forecast(d, today)) == [0, 500_000], "everything moves: \(both(forecast(d, today)))")
        // $3,000 of it marked done early: matched to the 15th, and the forecast still moves the other $2,000 then.
        guard let it = forecast(d, today).items.first(where: { $0.source == .rule(r.id) }),
              var e = Manual.entry(for: it, in: d, today: today) else { return expect(false, "the transfer is forecast") }
        e.amount = 300_000
        record(e, &d)
        expect(d.transactions.first?.fulfills == day, "\(seen(d.transactions))")
        var p = forecast(d, today)
        expect(p.items.filter { $0.source == .rule(r.id) }.map(\.amount) == [-200_000], "\(seen(p.items))")
        expect(both(p) == [0, 500_000], "\(both(p))")
        // Skipped: by counting, the skip is the date's second turn, which the schedule doesn't make. It counts anyway.
        Manual.skip(rule: r.id, nominal: day, in: &d)
        p = forecast(d, today)
        expect(!p.items.contains { $0.source == .rule(r.id) } && p.skipped.filter { $0.source == .rule(r.id) }.count == 1, "\(seen(p.skipped))")
        expect(both(p) == [200_000, 300_000], "nothing more moves: \(both(p))")
        Manual.unskip(rule: r.id, nominal: day, in: &d)
        expect(both(forecast(d, today)) == [0, 500_000], "put back")

        // An as-needed top-up: chequing $3,000 with a $3,000 cushion, $10,000 of bills on 20 Jan, and savings that top
        // it up on 4 Jan.
        var n = Seed.blank(today: today)
        let chq = n.accounts[0].id
        n.accounts[0].balance = 300_000
        n.accounts[0].balanceDate = today.adding(days: -1)
        n.accounts[0].interestRate = 0
        var sav = Account(name: "Savings", kind: .savings, balance: 5_000_000, balanceDate: today.adding(days: -1))
        sav.interestRate = 0
        n.accounts.append(sav)
        let jan = Schedule(.monthly(.day(4)), start: Day(2027, 1, 1), end: .on(Day(2027, 1, 31)))
        n.rules.append(RecurringRule(name: "Bills", direction: .expense, amount: .fixed(1_000_000),
                                     schedule: Schedule(.monthly(.day(20)), start: Day(2027, 1, 1), end: .on(Day(2027, 1, 31))), accountID: chq))
        var top = RecurringRule(name: "Top up", direction: .transfer, amount: .fixed(0), schedule: jan, accountID: sav.id, toAccountID: chq)
        top.asNeeded = true
        n.rules.append(top)
        var plan = RetirementPlan(birth: Day(1970, 1, 1), retireAge: 60, lifeExpectancy: 90, cppAt65: 0, cppStartAge: 70, oasStartAge: 70,
                                  yearsInCanada: 0)
        plan.inflation = 0
        plan.moves = AutoMoves(cushion: 300_000, extraInto: sav.id)
        n.retirement = plan
        let topDay = Day(2027, 1, 4), afterBills = Day(2027, 1, 21)
        func topUps(_ items: [ProjectedItem]) -> [Cents] { items.filter { $0.source == .rule(top.id) && $0.nominal == topDay }.map(\.amount) }
        p = forecast(n, today, months: 2)
        expect(topUps(p.items) == [-1_000_000] && p.balance(chq, on: afterBills) == 300_000,
               "it tops up $10,000: \(topUps(p.items)), chequing \(p.balance(chq, on: afterBills) ?? 0)")
        // $4,000 of it moved early: matched to the 4th, and the forecast still moves the other $6,000 then.
        guard let it = p.items.first(where: { $0.source == .rule(top.id) }), var early = Manual.entry(for: it, in: n, today: today)
        else { return expect(false, "the top-up is forecast") }
        early.amount = 400_000
        record(early, &n)
        expect(n.transactions.first?.fulfills == topDay, "\(seen(n.transactions))")
        p = forecast(n, today, months: 2)
        expect(topUps(p.items) == [-600_000] && p.balance(chq, on: afterBills) == 300_000,
               "matched, still forecast: \(topUps(p.items)), chequing \(p.balance(chq, on: afterBills) ?? 0)")
        // Skipped, though the match holds the date's first turn: nothing more moves.
        Manual.skip(rule: top.id, nominal: topDay, in: &n)
        p = forecast(n, today, months: 2)
        expect(topUps(p.items).isEmpty && topUps(p.skipped).count == 1 && p.balance(chq, on: afterBills) == -300_000,
               "skipped: \(topUps(p.items)) \(topUps(p.skipped)), chequing \(p.balance(chq, on: afterBills) ?? 0)")
    }

    /// Rule 7: a typed-in transaction is matched against every transaction; a statement's row only against statement
    /// rows, so an occurrence held by a typed-in or app-recorded entry counts as free to it.
    func importSeesPastTypedIn() {
        let due = Day(2026, 12, 15)
        var (d, chequing, rule) = internet()
        d.rules[0].autoRecordFrom = Day(2026, 12, 1)
        let done = Manual.recordDue(in: &d, today: due, now: Self.at)
        expect(done.count == 1 && d.transactions.first?.fulfills == due && d.transactions.first?.isManual == true, "\(seen(d.transactions))")
        // Typed in, $91 the next day finds the 15th taken: no match.
        var typed = d
        let t = typeIn(&typed, chequing, -9_100, on: due.adding(days: 1), "Internet")
        expect(typed.transactions.first { $0.id == t }?.ruleID == nil, "\(seen(typed.transactions))")
        // A statement's row of $91 the next day is matched to the 15th, past the app's entry, and so replaces it (rule 8).
        importRows([row(due.adding(days: 1), "INTERNET CO", -9_100)], &d, today: due.adding(days: 2))
        expect(d.transactions.count == 1 && d.transactions[0].ruleID == rule && d.transactions[0].fulfills == due
               && !d.transactions[0].isManual && d.transactions[0].amount == -9_100, "\(seen(d.transactions))")
    }

    /// Rule 8, the first way: a statement's row replaces a typed-in entry in the same account, of the same amount,
    /// within 7 days, and takes its filing, match, lines and note. (The second way: `BillFileTests.statementReplacesAnEstimatedPayment`.)
    func rowReplacesTypedIn() {
        let today = Day(2026, 12, 7), due = Day(2026, 12, 15)
        var (d, _, rule) = internet()
        d.categories = [FinanceCore.Category(name: "Phone and internet", group: "Bills")]
        let cat = d.categories[0].id
        markPaid(forecast(d, today).items.first { $0.source == .rule(rule) && $0.nominal == due }, &d, today: today)
        d.transactions[0].memo = "paid early"
        d.transactions[0].categoryID = cat
        d.transactions[0].lines = [LineItem(name: "Plan", amount: 8_000), LineItem(name: "Modem", amount: 1_000)]
        // A week later (the most it can be), the statement's row, with nothing in its words to match it by.
        let out = importRows([row(today.adding(days: 7), "PAYMENT 0042", -9_000)], &d, today: today.adding(days: 7))
        expect(out.replacedManual == 1 && d.transactions.count == 1, "\(seen(d.transactions))")
        let t = d.transactions[0]
        expect(!t.isManual && t.ruleID == rule && t.fulfills == due && t.categoryID == cat && t.memo == "paid early"
               && t.lines?.map(\.amount) == [8_000, 1_000] && t.recordedAt == Self.at, "\(seen(t)) \(t.memo)")
        // Eight days off, or another amount, it's a transaction of its own.
        for (day, amount) in [(today.adding(days: 8), Cents(-9_000)), (today, Cents(-9_001))] {
            var e = internet().data
            typeIn(&e, e.accounts[0].id, -9_000, on: today, "Paid by hand")
            let o = importRows([row(day, "PAYMENT 0042", amount)], &e, today: day)
            expect(o.replacedManual == 0 && e.transactions.count == 2, "\(day) \(amount): \(seen(e.transactions))")
        }
    }

    /// Rule 9: card payments, interest, the budget's spending and the retirement plan's money are never matched by key.
    /// Marking a card payment paid records a plain transaction, which goes through the usual matching.
    func workedOutItemsHaveNoKey() {
        let today = Day(2026, 12, 7)
        let demo = Demo.make(today: today)
        let p = forecast(demo, today, months: 6)
        func first(_ match: (ProjectedItem.Source) -> Bool) -> ProjectedItem? { p.items.first { match($0.source) } }
        guard let card = first({ if case .cardPayment = $0 { true } else { false } }) else { return expect(false, "the demo pays a card") }
        expect(Manual.entry(for: card, in: demo, today: today)?.fulfils == nil, "a card payment has no key")
        if let interest = first({ if case .interest = $0 { true } else { false } }) {
            expect(Manual.entry(for: interest, in: demo, today: today) == nil, "interest can't be marked")
        } else { expect(false, "the demo earns interest") }
        if let budget = first({ $0 == .budget }) {
            expect(Manual.entry(for: budget, in: demo, today: today) == nil, "the budget's spending can't be marked")
        } else { expect(false, "the demo spends from its budget") }
        // The plan's money starts when the demo household stops working, years from now.
        if let plan = forecast(demo, today, months: 12 * 30).items.first(where: { $0.source.retirement != nil }) {
            expect(Manual.entry(for: plan, in: demo, today: today)?.fulfils == nil, "the plan's money has no key")
        } else { expect(false, "the demo has a retirement plan") }
        // Marked paid, the card payment goes through matching: with nothing scheduled like it, it's linked to nothing.
        var d = demo
        let id = markPaid(card, &d, today: today)
        expect(d.transactions.first { $0.id == id }?.ruleID == nil, "the card payment isn't matched")
        // The payroll RRSP row has no key of its own: it carries its pay's item and date.
        guard let rrsp = p.items.first(where: { $0.id.hasPrefix("payrollRRSP") }), case .rule(let pay) = rrsp.source
        else { return expect(false, "the demo puts part of its pay in an RRSP") }
        let e = Manual.entry(for: rrsp, in: demo, today: today)
        expect(e?.fulfils?.key == pay && e?.fulfils?.nominal == rrsp.nominal && pay == demo.payroll?.ruleID, "\(String(describing: e?.fulfils))")
    }

    /// Rule 10: "recorded by the app" is by item and scheduled date, not turn. Only the newest 60 per item are kept.
    /// (Two payments on one date both recorded: `SameDayPaymentsChecks.recordedAutomatically`.)
    func marksAreByDate() {
        let due = Day(2026, 12, 15)
        var (d, _, rule) = internet()
        d.rules[0].autoRecordFrom = Day(2026, 1, 1)
        let old = (1...60).map { Day(2021, 1, 1).adding(days: $0 * 30) }
        for day in old { d.noteRecordedByApp(rule: rule, nominal: day) }
        let done = Manual.autoRecord(in: &d, projection: forecast(d, due), today: due, now: Self.at)
        let marks = d.rule(rule)?.autoRecorded ?? []
        expect(done.count == 1 && marks.count == 60 && marks.last == due && !marks.contains(old[0]) && marks.first == old[1],
               "\(done.count) recorded, \(marks.count) kept, from \(marks.first.map { "\($0)" } ?? "-")")
        // The mark is the date, so the app's mark for the second of two payments is the first's too.
        var (s, _, sitter) = self.sitter()
        let twice = Day(2027, 4, 30)
        s.rules[0].autoRecordFrom = Day(2027, 4, 1)
        s.noteRecordedByApp(rule: sitter, nominal: twice)
        expect(Manual.autoRecord(in: &s, projection: forecast(s, twice), today: twice, now: Self.at).isEmpty, "a marked date records neither")
        expect(forecast(s, twice).items.filter { $0.source == .rule(sitter) && $0.nominal == twice }.count == 2, "and both are still expected")
    }

    /// Rule 11: the mark outlives its transaction. Delete an app-recorded payment and it's late, not recorded again.
    func deletedStaysDeleted() {
        let due = Day(2026, 12, 15)
        var (d, chequing, rule) = internet()
        d.rules[0].autoRecordFrom = Day(2026, 12, 1)
        Manual.recordDue(in: &d, today: due, now: Self.at)
        expect(d.transactions.count == 1 && d.transactions[0].memo == "Recorded automatically")
        Manual.delete(d.transactions[0].id, in: &d)
        let later = Day(2026, 12, 17)
        expect(Manual.recordDue(in: &d, today: later, now: Self.at).isEmpty && d.transactions.isEmpty, "not recorded again")
        let late = forecast(d, later).items.filter { $0.source == .rule(rule) && $0.nominal == due }
        expect(late.map { "\($0.date) \($0.isLate)" } == ["\(later) true"], "late, on today: \(seen(late))")
        expect(forecast(d, later).balance(chequing, on: later) == 291_000)
        // Six days late it's still expected; seven, it's gone (rule 14).
        expect(forecast(d, due.adding(days: 6)).items.contains { $0.source == .rule(rule) && $0.nominal == due })
        expect(!forecast(d, due.adding(days: 7)).items.contains { $0.source == .rule(rule) && $0.nominal == due })
    }

    /// Rule 14: the forecast tests in this order. Matched: out. On or before its account's balance date: out. Late and an
    /// estimate: out. Late and skipped: out, and not listed as skipped either. Otherwise forecast, on today if late. Late
    /// means up to 6 days. A job's pay is never an estimate, even when its item is.
    func orderOfTests() {
        let due = Day(2026, 12, 15)
        for kind in ["firm", "estimate", "skipped"] {
            for late in [0, 1, 6, 7] {
                for balanceAfter in [false, true] {
                    var (d, _, rule) = internet()
                    let today = due.adding(days: late)
                    d.accounts[0].balanceDate = balanceAfter ? due : due.adding(days: -1)
                    if kind == "estimate" { d.rules[0].isEstimate = true }
                    if kind == "skipped" { Manual.skip(rule: rule, nominal: due, in: &d) }
                    let p = forecast(d, today)
                    let items = p.items.filter { $0.source == .rule(rule) && $0.nominal == due }
                    let skipped = p.skipped.filter { $0.source == .rule(rule) && $0.nominal == due }
                    let got = items.map { "expected on +\(due.days(until: $0.date))\($0.isLate ? " late" : "")" } + skipped.map { _ in "skipped" }
                    let want: [String]
                    if balanceAfter || late > 6 { want = [] }
                    else if late == 0 { want = kind == "skipped" ? ["skipped"] : ["expected on +0"] }
                    else { want = kind == "firm" ? ["expected on +\(late) late"] : [] }
                    expect(got == want, "\(kind), \(late) days on, balance \(balanceAfter ? "as of" : "before") the day: \(got), not \(want)")
                    // Matched is out, whatever else holds.
                    var paid = d
                    var t = Transaction(accountID: d.accounts[0].id, date: due, payee: "Internet", amount: -9_000)
                    t.settle(.init(key: rule, nominal: due))
                    paid.transactions = [t]
                    let after = forecast(paid, today)
                    expect(!(after.items + after.skipped).contains { $0.source == .rule(rule) && $0.nominal == due }, "\(kind), \(late): matched")
                }
            }
        }
        // A pay a day late is forecast even when its item is set as an estimate.
        let today = Day(2026, 12, 5)
        var demo = Demo.make(today: today)
        guard let pay = demo.payroll?.ruleID, let i = demo.rules.firstIndex(where: { $0.id == pay }),
              let next = forecast(demo, today).items.first(where: { $0.source == .rule(pay) && !$0.id.hasPrefix("payrollRRSP") })
        else { return expect(false, "the demo has pay") }
        demo.rules[i].isEstimate = true
        for a in demo.accounts.indices where demo.accounts[a].id == next.accountID { demo.accounts[a].balanceDate = next.date.adding(days: -1) }
        let lateBy1 = forecast(demo, next.date.adding(days: 1)).items.filter { $0.source == .rule(pay) && $0.nominal == next.nominal && !$0.id.hasPrefix("payrollRRSP") }
        expect(lateBy1.count == 1 && lateBy1.first?.isLate == true && lateBy1.first?.isEstimate == false, "\(seen(lateBy1))")
    }

    // MARK: - 2. Round trips

    /// Households the round trips run on, each with the day to run it and the scheduled items to try.
    func households() -> [(name: String, data: AppData, today: Day)] {
        [("internet", internet().data, Day(2026, 12, 7)),
         ("sitter", sitter().data, Day(2027, 4, 20)),
         ("demo", Demo.make(today: Day(2026, 12, 7)), Day(2026, 12, 7))]
    }

    /// Up to 8 scheduled items in the next 30 days that can be skipped (by item and date), not late.
    func tries(_ d: AppData, _ today: Day) -> [ProjectedItem] {
        let p = forecast(d, today)
        var seenDates = Set<String>()
        return Array(p.items.filter { it in
            guard case .rule(let id) = it.source, !it.id.hasPrefix("payrollRRSP"), !it.isLate, it.date <= today.adding(days: 30),
                  d.rule(id)?.asNeeded != true, d.rule(id)?.wholeBalance != true else { return false }
            return seenDates.insert("\(id)|\(it.nominal)").inserted
        }.prefix(8))
    }

    /// Skip, then put back: the forecast, the skipped list and the bill plan are what they were.
    func skipThenPutBack() {
        for (name, d, today) in households() {
            let before = picture(d, today), plan = billPlan(d, today)
            let all = tries(d, today)
            expect(!all.isEmpty, "\(name) has something to skip")
            for it in all {
                guard case .rule(let id) = it.source else { continue }
                var x = d
                Manual.skip(rule: id, nominal: it.nominal, in: &x)
                expect(picture(x, today) != before, "\(name): skipping \(seen(it)) changes something")
                Manual.unskip(rule: id, nominal: it.nominal, in: &x)
                expect(picture(x, today) == before && billPlan(x, today) == plan, "\(name): \(seen(it)) skipped and put back")
                expect(x.rule(id)?.skipped == d.rule(id)?.skipped, "\(name): its saved skips are as they were")
            }
        }
    }

    /// Mark paid, then delete the payment: the forecast, skipped list, bill plan and every balance are what they were.
    func markPaidThenDelete() {
        for (name, d, today) in households() {
            let before = picture(d, today), plan = billPlan(d, today)
            for it in tries(d, today) {
                var x = d
                guard let t = markPaid(it, &x, today: today) else { continue }
                expect(picture(x, today) != before, "\(name): marking \(seen(it)) paid changes something")
                Manual.delete(t, in: &x)
                expect(picture(x, today) == before && billPlan(x, today) == plan, "\(name): \(seen(it)) marked paid and deleted")
                expect(x.transactions.count == d.transactions.count)
            }
        }
    }

    /// A made-up chequing statement for the sitter and the internet both: some rows match, some don't.
    func statement(_ month: Int, _ prefix: String) -> [ParsedRow] {
        [row(Day(2027, month, 15), "INTERNET CO", -9_000, index: 0),
         row(Day(2027, month, 16), "\(prefix) GROCER", -4_312, index: 1),
         row(Day(2027, month, 28), "BABYSITTER E-TRANSFER", -16_000, index: 2),
         row(Day(2027, month, 28), "BABYSITTER E-TRANSFER", -16_000, index: 3),
         row(Day(2027, month, 20), "\(prefix) PHARMACY", -1_899, index: 4)]
    }

    /// Both items, in one chequing account, from January.
    func both() -> AppData {
        var d = sitter().data
        d.accounts[0].balanceDate = Day(2027, 1, 1)
        d.rules[0].schedule = Schedule(.twiceMonthly(.day(30), .last), start: Day(2027, 1, 1))
        d.rules.append(RecurringRule(name: "Internet", direction: .expense, amount: .fixed(9_000),
                                     schedule: Schedule(.monthly(.day(15)), start: Day(2027, 1, 1)), accountID: d.accounts[0].id,
                                     matchText: ["internet"]))
        return d
    }

    /// Import a file, then import it again: the second time changes nothing.
    func importTwice() {
        let today = Day(2027, 4, 2)
        var d = both()
        let rows = statement(3, "A") + statement(2, "B")
        let first = importRows(rows, &d, today: today)
        expect(first.added == 10 && first.matched == 6, "added \(first.added), matched \(first.matched)")
        let after = d.transactions.map(seen), pictured = picture(d, today)
        let again = importRows(rows, &d, today: today, file: "made-up-again.csv")
        expect(again.added == 0 && again.duplicates == 10 && again.matched == 0, "again: added \(again.added), duplicates \(again.duplicates)")
        expect(d.transactions.map(seen) == after && picture(d, today) == pictured, "nothing changes the second time")
    }

    /// Import two files in either order: the same matches and the same forecast.
    func importEitherOrder() {
        let today = Day(2027, 4, 2)
        let one = statement(3, "A"), two = statement(2, "B")
        var ab = both(), ba = both()
        importRows(one, &ab, today: today, file: "one.csv"); importRows(two, &ab, today: today, file: "two.csv")
        importRows(two, &ba, today: today, file: "two.csv"); importRows(one, &ba, today: today, file: "one.csv")
        expect(seen(ab.transactions) == seen(ba.transactions), "\(seen(ab.transactions))\n\(seen(ba.transactions))")
        expect(picture(ab, today) == picture(ba, today), "the same forecast")
    }

    /// Two properties on the sum of all accounts, on a household with no interest-bearing account and no card paid from
    /// its balance. Matching an open occurrence with its exact transaction, on its day, changes nothing after its date:
    /// balances, the budget month's totals, or Cash flow's month totals. Skipping one changes the sum on later days by
    /// exactly its amount, and its month's bill plan by its amount.
    func sumOfAccounts() {
        let asOf = Day(2026, 12, 17), today = Day(2026, 12, 18)
        let cheq = Account(name: "Chequing", kind: .chequing, balance: 400_000, balanceDate: asOf)
        let sav = Account(name: "Savings", kind: .savings, balance: 1_000_000, balanceDate: asOf)
        let util = FinanceCore.Category(name: "Utilities", group: "Bills"), rent = FinanceCore.Category(name: "Rent", group: "Housing")
        let salary = FinanceCore.Category(name: "Salary", group: "Income", isIncome: true)
        func monthly(_ day: Int) -> Schedule { Schedule(.monthly(.day(day)), start: Day(2026, 1, 1)) }
        var hydro = RecurringRule(name: "Hydro", direction: .expense, amount: .fixed(11_000), schedule: monthly(28), accountID: cheq.id,
                                  categoryID: util.id)
        hydro.bill = BillTemplate(lines: [BillLine(name: "Energy", basis: .fixed, categoryID: util.id, fixed: 8_000),
                                          BillLine(name: "Delivery", basis: .fixed, categoryID: util.id, fixed: 3_000)])
        let d = AppData(accounts: [cheq, sav], categories: [util, rent, salary], rules: [
            RecurringRule(name: "Pay", direction: .income, amount: .fixed(250_000), schedule: Schedule(.twiceMonthly(.day(15), .last), start: Day(2026, 1, 1)),
                          accountID: cheq.id, categoryID: salary.id),
            RecurringRule(name: "Rent", direction: .expense, amount: .fixed(180_000), schedule: monthly(1), accountID: cheq.id, categoryID: rent.id),
            hydro,
            RecurringRule(name: "To savings", direction: .transfer, amount: .fixed(20_000), schedule: monthly(27), accountID: cheq.id, toAccountID: sav.id),
        ])
        let base = forecast(d, today, months: 4), end = today.adding(days: 100)
        let open = tries(d, today)
        expect(open.count >= 4, "\(seen(open))")
        func month(_ d: AppData, _ p: Projection, _ m: Day) -> [Cents] {
            let b = BudgetEngine.month(d, projection: p, month: m)
            return [b.spent + b.scheduled, b.income]
        }
        func cashFlow(_ d: AppData, _ p: Projection, _ m: Day, today: Day) -> [Cents] {
            let first = Day(m.year, m.month, 1), last = Day(m.year, m.month, Day.daysIn(m.year, m.month))
            return d.accounts.map { a in
                let rows = (d.ledgerPast(a.id, from: first, through: today, showTransfers: true)
                    + d.ledgerAhead(a.id, p, through: last, showTransfers: true)).filter { $0.date >= first && $0.date <= last }
                return CashFlowLedger.MonthTotals(rows).net
            }
        }
        expect(month(d, base, today)[1] > 0, "the budget counts the pay as income")
        for it in open {
            // Matched on its own day, for its own amount.
            let on = it.date
            let was = forecast(d, on, months: 4)
            guard let again = was.items.first(where: { seen($0) == seen(it) }) else { expect(false, "\(seen(it)) on its day"); continue }
            var x = d
            markPaid(again, &x, today: on)
            let now = forecast(x, on, months: 4)
            expect(sums(now, x, from: on.adding(days: 1), through: end) == sums(was, d, from: on.adding(days: 1), through: end),
                   "\(seen(it)) matched: the sum after its day")
            expect(month(x, now, on) == month(d, was, on), "\(seen(it)) matched: its budget month \(month(d, was, on)) \(month(x, now, on))")
            expect(cashFlow(x, now, on, today: on) == cashFlow(d, was, on, today: on), "\(seen(it)) matched: its Cash flow month")

            // Skipped: every later day moves by its amount (nothing, for a move between the two accounts).
            guard case .rule(let id) = it.source else { continue }
            var z = d
            Manual.skip(rule: id, nominal: it.nominal, in: &z)
            let skipped = forecast(z, today, months: 4)
            let by: Cents = it.toAccountID != nil ? 0 : -it.amount
            let want = sums(base, d, from: it.date, through: end).map { $0 + by }
            expect(sums(skipped, z, from: it.date, through: end) == want, "\(seen(it)) skipped: the sum moves by \(by)")
            expect(sums(skipped, z, from: today, through: it.date.adding(days: -1)) == sums(base, d, from: today, through: it.date.adding(days: -1)),
                   "\(seen(it)) skipped: nothing before it")
            let m = Day(it.date.year, it.date.month, 1), mEnd = Day(m.year, m.month, Day.daysIn(m.year, m.month))
            let planned = d.billPlan(from: m, through: mEnd).values.reduce(0, +) - z.billPlan(from: m, through: mEnd).values.reduce(0, +)
            expect(planned == (d.rule(id)?.amountFromBills == true ? -it.amount : 0), "\(seen(it)) skipped: the bill plan moves by \(planned)")
        }
    }

    // MARK: - 3. A replay

    /// A small generator with a seed, so every run makes the same scripts (SplitMix64).
    struct SplitMix64 {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func below(_ n: Int) -> Int { Int(next() % UInt64(n)) }
    }

    /// 500 seeded scripts of 9 actions on the sitter (two payments on 30 Apr): skip, put back, mark paid, type in, edit,
    /// delete, a statement's row that matches, one that replaces, and the app recording by itself across a few days.
    /// After every action: nothing is both matched and expected; on each scheduled date, matched + skipped + expected is
    /// what the schedule makes there; and which turns are open or skipped is what a fresh count gives (rule 1).
    /// Four parts, each with its own seed, make 2,000 scripts; they run side by side, so each stays quick in a debug build.
    func replay(part: Int) {
        let runs = Int(ProcessInfo.processInfo.environment["SETTLEMENT_RUNS"] ?? "") ?? 500, length = 9
        var rng = SplitMix64(state: 20_261_212 + UInt64(part))
        let today = Day(2027, 4, 20)
        let dates = [Day(2027, 4, 30), Day(2027, 5, 30), Day(2027, 5, 31)]
        var steps = 0, firstBad: String?
        for run in 0..<runs {
            var (d, chequing, rule) = sitter()
            var log: [String] = [], n = 0, day = today
            for _ in 0..<length {
                let date = [dates[0], dates[0], dates[1], dates[2]][rng.below(4)]
                let mine = d.transactions.filter { $0.ruleID == rule }
                switch rng.below(10) {
                case 0, 1: Manual.skip(rule: rule, nominal: date, in: &d); log.append("skip \(date)")
                case 2: Manual.unskip(rule: rule, nominal: date, in: &d); log.append("put back \(date)")
                case 3:
                    if let it = forecast(d, day, months: 2).items.first(where: { $0.source == .rule(rule) && $0.nominal == date }),
                       let e = Manual.entry(for: it, in: d, today: day) { record(e, &d); log.append("mark paid \(date)") }
                case 4: typeIn(&d, chequing, -16_000, on: date, "Babysitter"); log.append("type in on \(date)")
                case 5:
                    if !mine.isEmpty { let t = mine[rng.below(mine.count)]; Manual.delete(t.id, in: &d); log.append("delete \(seen(t))") }
                case 6:
                    let typed = mine.filter(\.isManual)
                    if !typed.isEmpty, let o = Manual.opened(typed[rng.below(typed.count)].id, in: d) {
                        var e = o.entry; e.memo = "edited"
                        Manual.save(e, from: o, in: &d, now: Self.at); log.append("edit")
                    }
                case 7:
                    n += 1
                    importRows([row(date, "BABYSITTER E-TRANSFER \(n)", -16_000)], &d, today: day, file: "made-up-\(n).csv")
                    log.append("statement row $160 on \(date)")
                case 8:
                    n += 1
                    let on = date.adding(days: rng.below(3) - 1)
                    importRows([row(on, "BABYSITTER E-TRANSFER \(n)", -16_200)], &d, today: day, file: "made-up-\(n).csv")
                    log.append("statement row $162 on \(on)")
                default:
                    // The app records by itself, a few days on: from today, set to start on the first of the dates.
                    d.rules[0].autoRecordFrom = dates[0]
                    day = min(day.adding(days: 1 + rng.below(4)), dates[0])
                    Manual.recordDue(in: &d, today: day, now: Self.at)
                    log.append("app records through \(day)")
                }
                steps += 1
                if let bad = replayCheck(d, rule: rule, today: day, dates: dates), firstBad == nil {
                    firstBad = "part \(part), script \(run): \(log.joined(separator: "; ")) => \(bad)"
                }
            }
        }
        expect(firstBad == nil, firstBad ?? "")
        expect(steps == runs * length)
    }

    /// What the replay checks after each action. Nil when it holds.
    func replayCheck(_ d: AppData, rule: UUID, today: Day, dates: [Day]) -> String? {
        let p = forecast(d, today, months: 2)
        let skips = d.rule(rule)?.skipped ?? []
        for date in dates {
            let n = sitterPayments(date)
            let matched = d.transactions.filter { $0.ruleID == rule && $0.fulfills == date }.count
            let open = p.items.filter { $0.source == .rule(rule) && $0.nominal == date }.map(turn).sorted()
            let skipped = p.skipped.filter { $0.source == .rule(rule) && $0.nominal == date }.map(turn).sorted()
            if open.contains(where: { $0 <= matched }) { return "\(date): turn \(open) expected and matched (\(matched))" }
            if matched + skipped.count + open.count != n {
                return "\(date): \(matched) matched + \(skipped.count) skipped + \(open.count) expected, not \(n)"
            }
            // Matches take turns 1…m, skips the next ones, and what's left is open.
            let s = skips.filter { $0 == date }.count
            let wantSkipped = Array(stride(from: matched + 1, through: min(matched + s, n), by: 1))
            let wantOpen = Array(stride(from: matched + s + 1, through: n, by: 1))
            if skipped != wantSkipped || open != wantOpen {
                return "\(date): open \(open), skipped \(skipped); a fresh count gives \(wantOpen), \(wantSkipped)"
            }
        }
        return nil
    }

    // MARK: - 3. One reader

    /// Every place gets one answer from `Settlements`, on each household as it is, with two items paid and with two
    /// skipped. For each payment around today: the forecast leaves a matched one out and lists only a skipped one as
    /// skipped; the count of matches is the transactions that stand for it; a skip goes on only as far as it has room.
    func everyPlaceAgrees() {
        for (name, base, today) in households() {
            let all = tries(base, today)
            var paid = base, skipped = base
            for it in all.prefix(2) { markPaid(it, &paid, today: today) }
            for it in all.dropFirst(2).prefix(2) {
                if case .rule(let id) = it.source { Manual.skip(rule: id, nominal: it.nominal, in: &skipped) }
            }
            for (state, d) in [("as it is", base), ("two paid", paid), ("two skipped", skipped)] {
                let s = d.settlements, p = forecast(d, today)
                let cal = BusinessCalendar(years: (today.year - 1)...(today.year + 1), settings: d.settings)
                var checked = 0
                // As-needed and whole-balance transfers go by the day, not by match (rule 6).
                for r in d.rules where r.isActive && r.asNeeded != true && r.wholeBalance != true {
                    let dates = r.schedule.occurrences(from: today.adding(days: -6), through: today.adding(days: 60), calendar: cal)
                    for o in dates {
                        let here = "\(name), \(state): \(r.name) \(o.nominal) payment \(o.turn)"
                        func mine(_ it: ProjectedItem) -> Bool {
                            it.source == .rule(r.id) && it.nominal == o.nominal && turn(it) == o.turn && !it.id.hasPrefix("payrollRRSP")
                        }
                        let expected = p.items.contains(where: mine), listed = p.skipped.contains(where: mine)
                        if s.isMatched(r.id, o) { expect(!expected && !listed, "\(here): matched, so the forecast leaves it out") }
                        if listed { expect(s.isSkipped(r.id, o) && !s.isMatched(r.id, o), "\(here): listed as skipped") }
                        let standFor = d.transactions.filter { $0.ruleID == r.id && $0.fulfills == o.nominal }.count
                        expect(s.matches(r.id, on: o.nominal) == standFor, "\(here): \(s.matches(r.id, on: o.nominal)) matches, not \(standFor)")
                        // Skipping it once more adds a skip only while the date has a payment no transaction stands for.
                        var x = d
                        let onDate = dates.filter { $0.nominal == o.nominal }.count
                        let before = (d.rule(r.id)?.skipped ?? []).filter { $0 == o.nominal }.count
                        Manual.skip(rule: r.id, nominal: o.nominal, in: &x)
                        let after = (x.rule(r.id)?.skipped ?? []).filter { $0 == o.nominal }.count
                        let room = max(1, onDate - s.matches(r.id, on: o.nominal))
                        expect(after == (before < room ? before + 1 : before), "\(here): \(before) skips, then \(after), room for \(room)")
                        checked += 1
                    }
                }
                expect(checked > 0, "\(name), \(state): has payments to check")
            }
        }
    }
}

extension SettlementChecks: CheckList {
    static var checks: [Check] {
        [
            ("turnsCloseUp", { SettlementChecks().turnsCloseUp() }),
            ("turnsAreAlike", { SettlementChecks().turnsAreAlike() }),
            ("mortgageCountsItsOwn", { SettlementChecks().mortgageCountsItsOwn() }),
            ("paymentBeatsSkip", { SettlementChecks().paymentBeatsSkip() }),
            ("skipsUpToWhatsLeft", { SettlementChecks().skipsUpToWhatsLeft() }),
            ("dayTransfersGoByDate", { SettlementChecks().dayTransfersGoByDate() }),
            ("importSeesPastTypedIn", { SettlementChecks().importSeesPastTypedIn() }),
            ("rowReplacesTypedIn", { SettlementChecks().rowReplacesTypedIn() }),
            ("workedOutItemsHaveNoKey", { SettlementChecks().workedOutItemsHaveNoKey() }),
            ("marksAreByDate", { SettlementChecks().marksAreByDate() }),
            ("deletedStaysDeleted", { SettlementChecks().deletedStaysDeleted() }),
            ("orderOfTests", { SettlementChecks().orderOfTests() }),
            ("skipThenPutBack", { SettlementChecks().skipThenPutBack() }),
            ("markPaidThenDelete", { SettlementChecks().markPaidThenDelete() }),
            ("importTwice", { SettlementChecks().importTwice() }),
            ("importEitherOrder", { SettlementChecks().importEitherOrder() }),
            ("sumOfAccounts", { SettlementChecks().sumOfAccounts() }),
            ("replay1", { SettlementChecks().replay(part: 1) }),
            ("replay2", { SettlementChecks().replay(part: 2) }),
            ("replay3", { SettlementChecks().replay(part: 3) }),
            ("replay4", { SettlementChecks().replay(part: 4) }),
            ("everyPlaceAgrees", { SettlementChecks().everyPlaceAgrees() }),
        ]
    }
}
