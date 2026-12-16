import Foundation
import FinanceCore

/// Where it went over a run of days (`SpendingPeriod.days`): the last 30 or 90 days, year to date, or chosen dates,
/// counted the same way as a month and set against as many days. Made-up household and amounts.
struct WhereItWentRangeChecks {
    let base = WhereItWentChecks()

    /// The month checks' household, plus a January grocery run, so a range can cross the year end.
    func household() -> AppData {
        var d = base.household()
        d.transactions.append(base.tx(Day(2026, 1, 3), "Corner Grocer", -2_000, base.groceries))
        return d
    }

    func food(_ w: WhereItWent) -> WhereItWent.Row? { w.out.first { $0.name == "Food" } }

    /// Year to date on Dec 15 is Jan 1 to Dec 15 exactly: the same rows as those dates chosen, and the same totals as
    /// the eleven months before plus Dec 1 to 15.
    func yearToDate() {
        let today = Day(2026, 12, 15)
        let d = Demo.make(today: today)
        let ytd = SpendingPeriod.yearToDate(today)
        expect(ytd.first == Day(2026, 1, 1) && ytd.last == today && ytd.days == 349 && ytd.kind == .days, "\(ytd)")
        let w = WhereItWent(d, period: ytd, comparedWith: nil)
        let chosen = WhereItWent(d, period: SpendingPeriod(from: today, through: Day(2026, 1, 1)), comparedWith: nil)
        expect(w.out.map(\.id) == chosen.out.map(\.id) && w.out.map(\.amount) == chosen.out.map(\.amount))
        let parts = (1...11).map { SpendingPeriod(.month, containing: Day(2026, $0, 1)) }
            + [SpendingPeriod(from: Day(2026, 12, 1), through: today)]
        let pieces = parts.map { WhereItWent(d, period: $0, comparedWith: nil) }
        expect(w.moneyOut.amount > 0 && w.moneyOut.amount == pieces.reduce(0) { $0 + $1.moneyOut.amount }, "\(w.moneyOut.amount)")
        expect(w.moneyIn.amount > 0 && w.moneyIn.amount == pieces.reduce(0) { $0 + $1.moneyIn.amount }, "\(w.moneyIn.amount)")
    }

    /// Nov 25 to Dec 5 counts the end of November and the start of December, and nothing either side.
    func acrossMonthEnd() {
        let p = SpendingPeriod(from: Day(2026, 11, 25), through: Day(2026, 12, 5))
        let w = WhereItWent(household(), period: p, comparedWith: nil)
        let f = food(w)
        expect(f?.children.map(\.amount) == [15_000 + 12_000 + 6_500 - 1_000, 4_500], "\(String(describing: f?.children.map(\.amount)))")
        expect(w.moneyIn.amount == 300_000 && !w.out.contains { $0.isNotFiled }, "\(w.moneyIn.amount)")
        expect(p.name == "Nov 25 – Dec 5, 2026" && p.days == 11, p.name)
    }

    /// Dec 20, 2025 to Jan 5, 2026 counts both sides of the year end.
    func acrossYearEnd() {
        let p = SpendingPeriod(from: Day(2025, 12, 20), through: Day(2026, 1, 5))
        let w = WhereItWent(household(), period: p, comparedWith: nil)
        expect(food(w)?.amount == 11_000 + 2_000 && w.moneyOut.amount == 13_000, "\(w.moneyOut.amount)")
        expect(WhereItWent.entries(household(), period: p, row: food(w)!, moneyIn: false).map(\.date)
               == [Day(2026, 1, 3), Day(2025, 12, 20)])
        expect(p.name == "Dec 20, 2025 – Jan 5, 2026", p.name)
    }

    /// One day holds only that day's spending and is set against the day before.
    func oneDay() {
        let d = household()
        let p = SpendingPeriod(from: Day(2026, 12, 4), through: Day(2026, 12, 4))
        expect(p == SpendingPeriod(.days, containing: Day(2026, 12, 4)) && p.days == 1 && p.name == "Dec 4, 2026", p.name)
        let before = Comparison.previous.period(for: p)
        expect(before?.first == Day(2026, 12, 3) && before?.last == Day(2026, 12, 3), "\(String(describing: before))")
        let w = WhereItWent(d, period: p, comparedWith: before)
        expect(w.moneyOut.amount == 4_500 && w.moneyOut.compared == 6_500 + 2_500, "\(w.moneyOut)")
        expect(food(w)?.children.map(\.name) == ["Takeout", "Groceries"] && food(w)?.children.map(\.amount) == [4_500, 0])
    }

    /// Days with no spending: nothing in, nothing out, no rows; against days that had some, those rows show at $0.
    func noSpending() {
        let d = household()
        let p = SpendingPeriod(from: Day(2026, 12, 10), through: Day(2026, 12, 20))
        let alone = WhereItWent(d, period: p, comparedWith: nil)
        expect(alone.out.isEmpty && alone.in.isEmpty && alone.moneyOut.amount == 0 && alone.moneyIn.amount == 0)
        let against = WhereItWent(d, period: p, comparedWith: Comparison.previous.period(for: p))
        expect(against.compared == SpendingPeriod(from: Day(2026, 11, 29), through: Day(2026, 12, 9)), "\(String(describing: against.compared))")
        expect(against.moneyOut.amount == 0 && against.moneyOut.compared == 15_000 + 12_000 + 9_000 + 4_500 - 1_000 + 700
               && against.out.allSatisfy { $0.amount == 0 }, "\(against.moneyOut)")
    }

    /// The days just before and the same dates a year earlier are as many days long, across a leap day too; the days
    /// just before end the day before.
    func sameLength() {
        let today = Day(2026, 12, 7)
        let ranges = [SpendingPeriod.lastDays(30, endingOn: today), .lastDays(90, endingOn: today), .yearToDate(today),
                      SpendingPeriod(.days, containing: today), SpendingPeriod(from: Day(2028, 2, 15), through: Day(2028, 3, 15)),
                      SpendingPeriod(from: Day(2028, 2, 29), through: Day(2028, 2, 29)),
                      SpendingPeriod(from: Day(2025, 12, 20), through: Day(2026, 1, 5))]
        expect(ranges.map(\.days) == [30, 90, 341, 1, 30, 1, 17], "\(ranges.map(\.days))")
        expect(ranges[0].first == Day(2026, 11, 8) && ranges[1].first == Day(2026, 9, 9) && ranges.allSatisfy { $0.kind == .days })
        for p in ranges {
            guard let before = Comparison.previous.period(for: p), let year = Comparison.yearEarlier.period(for: p) else {
                expect(false, "\(p.name) has no comparison"); continue
            }
            expect(before.days == p.days && before.last == p.first.adding(days: -1), "\(p.name): \(before.name)")
            expect(year.days == p.days && year.first.year == p.first.year - 1, "\(p.name): \(year.name)")
        }
        expect(Comparison.yearEarlier.period(for: ranges[5])?.first == Day(2027, 2, 28))
        expect(Comparison.yearEarlier.period(for: ranges[2]) == SpendingPeriod(from: Day(2025, 1, 1), through: Day(2025, 12, 7)))
    }

    /// Totals are kept: two runs of days side by side add up to the run that covers both, for each category, and the
    /// payee rows still add up to Money out.
    func conserved() {
        let today = Day(2026, 12, 7)
        let d = Demo.make(today: today)
        let whole = SpendingPeriod.lastDays(90, endingOn: today)
        let split = Day(2026, 10, 31)
        let a = WhereItWent(d, period: SpendingPeriod(from: whole.first, through: split), comparedWith: nil)
        let b = WhereItWent(d, period: SpendingPeriod(from: split.adding(days: 1), through: today), comparedWith: nil)
        let w = WhereItWent(d, period: whole, comparedWith: Comparison.yearEarlier.period(for: whole))
        expect(w.moneyOut.amount > 0 && w.moneyOut.amount == a.moneyOut.amount + b.moneyOut.amount && w.moneyIn.amount == a.moneyIn.amount + b.moneyIn.amount)
        for r in w.out {
            let sum = (a.out.first { $0.id == r.id }?.amount ?? 0) + (b.out.first { $0.id == r.id }?.amount ?? 0)
            expect(r.amount == sum, "\(r.name): \(r.amount) vs \(sum)")
        }
        let payees = w.payees(d, moneyIn: false)
        expect(payees.reduce(0) { $0 + $1.amount } == w.moneyOut.amount
               && payees.reduce(0) { $0 + ($1.compared ?? 0) } == w.moneyOut.compared, "\(w.moneyOut)")
    }
}

extension WhereItWentRangeChecks: CheckList {
    static var checks: [Check] {
        [
            ("yearToDate", { WhereItWentRangeChecks().yearToDate() }),
            ("acrossMonthEnd", { WhereItWentRangeChecks().acrossMonthEnd() }),
            ("acrossYearEnd", { WhereItWentRangeChecks().acrossYearEnd() }),
            ("oneDay", { WhereItWentRangeChecks().oneDay() }),
            ("noSpending", { WhereItWentRangeChecks().noSpending() }),
            ("sameLength", { WhereItWentRangeChecks().sameLength() }),
            ("conserved", { WhereItWentRangeChecks().conserved() }),
        ]
    }
}
