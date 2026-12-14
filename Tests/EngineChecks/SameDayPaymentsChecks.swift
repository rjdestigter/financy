import Foundation
import FinanceCore

/// "Twice a month" on the 30th and the last day puts both payments on one date in a month of 30 days. They're two
/// payments: each is marked as paid, skipped, recorded by itself or matched to a statement on its own.
struct SameDayPaymentsChecks {
    let due = Day(2027, 4, 30)

    /// A chequing account with $5,000, and a sitter paid $160 twice a month.
    func household() -> (data: AppData, chequing: UUID, sitter: UUID) {
        var d = AppData()
        let chequing = Account(name: "Chequing", kind: .chequing, balance: 500_000, balanceDate: Day(2027, 4, 28))
        d.accounts = [chequing]
        let sitter = RecurringRule(name: "Babysitter", direction: .expense, amount: .fixed(16_000),
                                   schedule: Schedule(.twiceMonthly(.day(30), .last), start: Day(2027, 4, 1)),
                                   accountID: chequing.id, matchText: ["babysitter"])
        d.rules = [sitter]
        return (d, chequing.id, sitter.id)
    }

    func forecast(_ d: AppData, _ today: Day) -> Projection { ProjectionEngine.project(d, today: today, months: 3) }
    func onTheDay(_ items: [ProjectedItem]) -> [ProjectedItem] { items.filter { $0.name == "Babysitter" && $0.nominal == due } }

    func markPaid(_ it: ProjectedItem, _ d: inout AppData, today: Day) {
        guard let e = Manual.entry(for: it, in: d, today: today) else { expect(false, "can't be marked"); return }
        Manual.record(e, in: &d)
    }

    func markedOneAtATime() {
        var (d, chequing, _) = household()
        let before = forecast(d, due)
        let both = onTheDay(before.items)
        expect(both.count == 2 && Set(both.map(\.id)).count == 2, "two payments, told apart: \(both.map(\.id))")
        expect(before.balance(chequing, on: due) == 468_000)
        guard let last = both.last else { return }
        markPaid(last, &d, today: due)
        let one = forecast(d, due)
        expect(onTheDay(one.items).count == 1, "\(onTheDay(one.items).count) left after marking one")
        expect(one.balance(chequing, on: due) == 468_000, "the balance counts both: \(one.balance(chequing, on: due) ?? 0)")
        expect(one.balance(chequing, on: due.adding(days: 45)) == before.balance(chequing, on: due.adding(days: 45)))
        if let left = onTheDay(one.items).first { markPaid(left, &d, today: due) }
        let none = forecast(d, due)
        expect(onTheDay(none.items).isEmpty && d.transactions.count == 2 && none.balance(chequing, on: due) == 468_000)
        // Both paid for what was scheduled: neither counts as over.
        expect(BudgetEngine.billsOver(d, month: due).isEmpty, "\(BudgetEngine.billsOver(d, month: due))")
        // February has both on its last day, and a month of 31 days has one on each.
        let ahead = ProjectionEngine.project(d, today: due, months: 12).items
        expect(ahead.filter { $0.nominal == Day(2028, 2, 29) }.count == 2)
        expect(ahead.filter { $0.nominal == Day(2027, 5, 30) }.count == 1 && ahead.filter { $0.nominal == Day(2027, 5, 31) }.count == 1)
    }

    func skippedOneAtATime() {
        let today = Day(2027, 4, 29)
        var (d, chequing, sitter) = household()
        func state(_ d: AppData) -> [Int] { let p = forecast(d, today); return [onTheDay(p.items).count, onTheDay(p.skipped).count] }
        Manual.skip(rule: sitter, nominal: due, in: &d)
        expect(state(d) == [1, 1], "skipping one leaves the other: \(state(d))")
        expect(forecast(d, today).balance(chequing, on: due) == 484_000)
        // One skipped and the other paid.
        var paid = d
        if let it = onTheDay(forecast(d, today).items).first { markPaid(it, &paid, today: today) }
        expect(state(paid) == [0, 1], "the skipped one stays skipped: \(state(paid))")
        Manual.unskip(rule: sitter, nominal: due, in: &paid)
        expect(state(paid) == [1, 0], "and can be put back: \(state(paid))")
        Manual.skip(rule: sitter, nominal: due, in: &d)
        Manual.skip(rule: sitter, nominal: due, in: &d)
        expect(state(d) == [0, 2] && d.rule(sitter)?.skipped == [due, due], "no more are skipped than there are: \(state(d))")
        Manual.unskip(rule: sitter, nominal: due, in: &d)
        expect(state(d) == [1, 1], "putting one back: \(state(d))")
        Manual.unskip(rule: sitter, nominal: due, in: &d)
        expect(state(d) == [2, 0] && d.rule(sitter)?.skipped == nil)
        // A date with one payment is skipped once, however often it's asked.
        let may = Day(2027, 5, 30)
        Manual.skip(rule: sitter, nominal: may, in: &d)
        Manual.skip(rule: sitter, nominal: may, in: &d)
        expect(d.rule(sitter)?.skipped == [may])
    }

    func recordedAutomatically() {
        var (d, _, sitter) = household()
        d.rules[0].autoRecordFrom = Day(2027, 4, 1)
        // One was paid the day before by hand: only the other records itself.
        var early = d
        let eve = Day(2027, 4, 29)
        if let it = onTheDay(forecast(early, eve).items).first { markPaid(it, &early, today: eve) }
        expect(Manual.autoRecord(in: &early, projection: forecast(early, due), today: due).count == 1 && early.transactions.count == 2)

        let done = Manual.autoRecord(in: &d, projection: forecast(d, due), today: due)
        expect(done.count == 2 && d.transactions.count == 2, "\(done.count) recorded")
        expect(onTheDay(forecast(d, due).items).isEmpty)
        expect(Manual.autoRecord(in: &d, projection: forecast(d, due), today: due).isEmpty, "recorded once")
        // One you delete isn't recorded again.
        Manual.delete(d.transactions[0].id, in: &d)
        expect(Manual.autoRecord(in: &d, projection: forecast(d, due), today: due).isEmpty && d.transactions.count == 1, "deleted stays deleted")
        expect(d.rule(sitter)?.autoRecorded?.contains(due) == true)
    }

    /// Two payments in a statement answer one each.
    func matchedToAStatement() throws {
        var (d, chequing, sitter) = household()
        for _ in 0..<2 {
            Manual.record(.init(kind: .spending, accountID: chequing, amount: 16_000, date: due, payee: "Babysitter"), in: &d)
        }
        expect(d.transactions.allSatisfy { $0.ruleID == sitter && $0.fulfills == due }, "\(d.transactions.map(\.fulfills))")
        Manual.record(.init(kind: .spending, accountID: chequing, amount: 16_000, date: due, payee: "Babysitter"), in: &d)
        expect(d.transactions.last?.fulfills != due, "a third isn't one of them")
    }

    /// Files saved before payments on one date were told apart: what's recorded or skipped counts for one payment.
    func savedFilesReadTheSame() throws {
        var (d, _, sitter) = household()
        Manual.skip(rule: sitter, nominal: Day(2027, 6, 30), in: &d)
        if let it = onTheDay(forecast(d, due).items).first { markPaid(it, &d, today: due) }
        let back = try JSONDecoder.dataFile().decode(AppData.self, from: JSONEncoder().encode(d))
        let p = forecast(back, due)
        expect(back.rule(sitter)?.skipped == [Day(2027, 6, 30)] && onTheDay(p.items).count == 1)
        expect(p.skipped.count == 1 && p.items.filter { $0.nominal == Day(2027, 6, 30) }.count == 1, "\(p.skipped.count) skipped")
    }

    /// The RRSP contribution off a pay isn't recorded as the pay: with one of two pays skipped, only the other is
    /// recorded, and one that's deleted is expected again.
    func payWithAnRRSP() {
        let eve = due.adding(days: -1)
        var d = Demo.make(today: eve)
        guard let i = d.rules.firstIndex(where: { $0.id == d.payroll?.ruleID }) else { expect(false, "the demo has a job"); return }
        let pay = d.rules[i].id
        d.rules[i].schedule.recurrence = .twiceMonthly(.day(30), .last)
        d.rules[i].autoRecordFrom = due
        func pays(_ items: [ProjectedItem]) -> Int { items.filter { $0.id.hasPrefix("\(pay)|") && $0.nominal == due }.count }
        let before = ProjectionEngine.project(d, today: due, months: 2)
        expect(pays(before.items) == 2 && before.items.filter { $0.id.hasPrefix("payrollRRSP") && $0.nominal == due }.count == 2)
        Manual.skip(rule: pay, nominal: due, in: &d)
        let done = Manual.autoRecord(in: &d, projection: ProjectionEngine.project(d, today: due, months: 2), today: due)
        expect(done.map(\.name) == [d.rules[i].name], "\(done.map(\.name))")
        let after = ProjectionEngine.project(d, today: due, months: 2)
        expect(pays(after.items) == 0 && pays(after.skipped) == 1, "\(pays(after.skipped)) skipped")
        if let t = d.transactions.last(where: { $0.ruleID == pay && $0.fulfills == due }) { Manual.delete(t.id, in: &d) }
        expect(pays(ProjectionEngine.project(d, today: due, months: 2).items) == 1, "deleted, it's expected again")
    }

    /// Two mortgage payments on one date: the first has the interest since the payment before, the second has none.
    /// That holds before and after they're recorded, and for ones worked back from a later balance.
    func mortgageInterestOnce() {
        var d = Sample.make()
        guard var m = d.mortgage else { expect(false, "the sample has a mortgage"); return }
        m.paymentSchedule = Schedule(.twiceMonthly(.day(30), .last), start: Day(2027, 1, 1))
        m.extras = []
        m.balanceDate = Day(2027, 3, 31)
        d.mortgage = m
        let cal = BusinessCalendar(years: 2026...2028)
        let rows = MortgageEngine.project(m, calendar: cal).rows.filter { $0.date == due }
        expect(rows.count == 2 && rows[0].interest > 0 && rows[1].interest == 0, "\(rows.map(\.interest))")
        let ahead = MortgageSplitter(m, transactions: [], calendar: cal)
        expect([1, 2].map { ahead.split(nominal: due, turn: $0, amount: rows[0].payment)?.interest } == rows.map(\.interest))

        for _ in 0..<2 {
            Manual.record(.init(kind: .transfer, accountID: m.payFromAccountID, toAccountID: m.accountID, amount: rows[0].payment, date: due,
                                payee: "Mortgage", fulfils: .init(key: m.paymentRuleID, nominal: due)), in: &d)
        }
        let interest = d.mortgageSplitCategories.interest
        let recorded = d.transactions.filter { $0.ruleID == m.paymentRuleID && $0.fulfills == due }
            .map { ($0.lines ?? []).filter { $0.categoryID == interest }.reduce(0) { $0 + $1.amount } }
        expect(recorded == rows.map(\.interest), "\(recorded)")
        if let interest {
            expect(d.mortgagePlan(from: due, through: due)[interest] == rows[0].interest, "the month's plan has it once")
        }

        m.balance = rows[1].balance
        m.balanceDate = due
        let back = MortgageSplitter(m, transactions: [], calendar: cal)
        let worked = [1, 2].map { back.split(nominal: due, turn: $0, amount: rows[0].payment)?.interest ?? -1 }
        expect(abs(worked[0] - rows[0].interest) <= 5 && worked[1] == 0, "worked back: \(worked)")
    }
}

extension SameDayPaymentsChecks: CheckList {
    static var checks: [Check] {
        [
            ("markedOneAtATime", { SameDayPaymentsChecks().markedOneAtATime() }),
            ("skippedOneAtATime", { SameDayPaymentsChecks().skippedOneAtATime() }),
            ("recordedAutomatically", { SameDayPaymentsChecks().recordedAutomatically() }),
            ("matchedToAStatement", { try SameDayPaymentsChecks().matchedToAStatement() }),
            ("savedFilesReadTheSame", { try SameDayPaymentsChecks().savedFilesReadTheSame() }),
            ("payWithAnRRSP", { SameDayPaymentsChecks().payWithAnRRSP() }),
            ("mortgageInterestOnce", { SameDayPaymentsChecks().mortgageInterestOnce() }),
        ]
    }
}
