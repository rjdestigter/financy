import Foundation
import FinanceCore

/// How the investments themselves did, leaving out what was put in (`InvestmentMath.timeWeighted`): each week's return
/// from one weekly point to the next, chained. A week with a deposit and no market move counts as no change, a loss
/// stays a loss even when a later deposit grows, a missing week is one longer step, and no history, or a week the
/// weekly estimate can't price, gives no figure.
/// Every week, account and amount is made up.
struct TimeWeightedReturnChecks {
    func week(_ m: Int, _ d: Int, _ value: Cents, _ put: Cents) -> WSHistoryPoint {
        WSHistoryPoint(date: Day(2026, m, d), value: value, netDeposits: put)
    }
    func close(_ a: Double?, _ b: Double) -> Bool { a.map { abs($0 - b) < 1e-9 } ?? false }
    func seen(_ x: Double?) -> String { x.map { String($0) } ?? "no figure" }

    /// $1,000.00 grows 10% to $1,100.00; then $5,000.00 goes in and the market doesn't move ($6,100.00); then 10% again
    /// ($6,710.00). The investments did 1.1 × 1.0 × 1.1 − 1 = 21%. The page's other return over the same weeks weighs the
    /// $5,000.00: $710.00 against $1,000.00 plus half of $5,000.00, 710 / 3,500. The deposit week on its own is 0%.
    func depositWeekIsNotGrowth() {
        let weeks = [week(1, 2, 100_000, 100_000), week(1, 9, 110_000, 100_000), week(1, 16, 610_000, 600_000),
                     week(1, 23, 671_000, 600_000)]
        let r = InvestmentMath.period(weeks, from: Day(2026, 1, 1), to: Day(2026, 1, 24))
        expect(close(r?.timeWeighted, 0.21), seen(r?.timeWeighted))
        expect(r?.gain == 71_000 && close(r?.rate, 710.0 / 3_500.0), seen(r?.rate))
        expect(InvestmentMath.timeWeighted(Array(weeks[1...2])) == 0, seen(InvestmentMath.timeWeighted(Array(weeks[1...2]))))
    }

    /// $1,000.00 falls 10% to $900.00; then $1,000.00 goes in ($1,900.00) and it rises 10% ($2,090.00). The investments
    /// lost: 0.9 × 1.1 − 1 = −1%. What was earned on the money is $90.00, against $1,000.00 plus half of $1,000.00: +6%.
    func aLoss() {
        let weeks = [week(1, 2, 100_000, 100_000), week(1, 9, 90_000, 100_000), week(1, 16, 190_000, 200_000),
                     week(1, 23, 209_000, 200_000)]
        let r = InvestmentMath.period(weeks, from: Day(2026, 1, 2), to: Day(2026, 1, 23))
        expect(close(r?.timeWeighted, -0.01), seen(r?.timeWeighted))
        expect(r?.gain == 9_000 && close(r?.rate, 0.06), seen(r?.rate))
    }

    /// January 16th is missing. Without money moving, $1,000.00 → $1,100.00 → $1,210.00 is still 21%. With $500.00 put
    /// in across the gap ($1,100.00 → $1,700.00), that step is $100.00 against $1,100.00 plus half of $500.00.
    func aGapInTheWeeks() {
        let still = [week(1, 2, 100_000, 100_000), week(1, 9, 110_000, 100_000), week(1, 23, 121_000, 100_000)]
        expect(close(InvestmentMath.timeWeighted(still), 0.21), seen(InvestmentMath.timeWeighted(still)))
        let put = [week(1, 2, 100_000, 100_000), week(1, 9, 110_000, 100_000), week(1, 23, 170_000, 150_000)]
        expect(close(InvestmentMath.timeWeighted(put), 1.1 * (1 + 100.0 / 1_350.0) - 1), seen(InvestmentMath.timeWeighted(put)))
    }

    /// No weeks, one week, or only weeks with nothing in the account: no figure, rather than 0%.
    func noHistoryNoFigure() {
        expect(InvestmentMath.timeWeighted([]) == nil)
        expect(InvestmentMath.timeWeighted([week(1, 2, 100_000, 100_000)]) == nil)
        expect(InvestmentMath.timeWeighted([week(1, 2, 0, 0), week(1, 9, 0, 0)]) == nil)
        expect(InvestmentMath.period([], from: Day(2026, 1, 1), to: Day(2026, 1, 31)) == nil)
    }

    /// $1,000.00 grows to $1,100.00, then all of it is taken out and the account sits empty: the emptying and the empty
    /// week are no change, so the investments did 10%.
    func emptiedAccountKeepsItsReturn() {
        let weeks = [week(1, 2, 100_000, 100_000), week(1, 9, 110_000, 100_000), week(1, 16, 0, -10_000), week(1, 23, 0, -10_000)]
        expect(close(InvestmentMath.timeWeighted(weeks), 0.10), seen(InvestmentMath.timeWeighted(weeks)))
    }

    /// A deposit and a market move in the same week: $1,000.00, $9,000.00 put in, $11,000.00 a week later. The week is
    /// estimated with the deposit at mid-week: $1,000.00 against $1,000.00 plus half of $9,000.00, 1,000 / 5,500.
    func depositAndMoveInOneWeek() {
        let weeks = [week(1, 2, 100_000, 100_000), week(1, 9, 1_100_000, 1_000_000)]
        expect(close(InvestmentMath.timeWeighted(weeks), 1_000.0 / 5_500.0), seen(InvestmentMath.timeWeighted(weeks)))
    }

    /// A week the mid-week estimate can't price gives no figure rather than a wrong one: $1,100.00 grows to $3,000.00 and
    /// is all taken out (no base to grow from), or $10,000.00 goes in and the week ends at $1,000.00 (a loss beyond
    /// everything in it). A later good week doesn't change that.
    func aWeekThatCantBeEstimated() {
        let emptied = [week(1, 2, 100_000, 100_000), week(1, 9, 110_000, 100_000), week(1, 16, 0, -200_000)]
        expect(InvestmentMath.timeWeighted(emptied) == nil, seen(InvestmentMath.timeWeighted(emptied)))
        let lost = [week(1, 2, 100_000, 100_000), week(1, 9, 100_000, 1_100_000), week(1, 16, 110_000, 1_100_000)]
        expect(InvestmentMath.timeWeighted(lost) == nil, seen(InvestmentMath.timeWeighted(lost)))
    }

    /// With no money moved, both returns are the change in value: $1,000.00 → $1,200.00 → $1,080.00 is 8% either way.
    func noMoneyMovedBothAgree() {
        let weeks = [week(1, 2, 100_000, 100_000), week(1, 9, 120_000, 100_000), week(1, 16, 108_000, 100_000)]
        let r = InvestmentMath.period(weeks, from: Day(2026, 1, 2), to: Day(2026, 1, 16))
        expect(close(r?.timeWeighted, 0.08) && close(r?.rate, 0.08), "\(seen(r?.timeWeighted)) \(seen(r?.rate))")
    }

    /// `InvestmentChecks`' household over the last 12 months, all accounts together, from the weekly totals there:
    /// $34,000.00 → $34,500.00 (nothing in), → $37,000.00 with $4,500.00 in, → $40,700.00 with $1,500.00 in.
    /// The existing figures for the same weeks stay as `InvestmentChecks.thisYearAndLastTwelveMonths` has them.
    func allAccountsOverTwelveMonths() {
        let all = InvestmentChecks().household().investmentPerformance(today: InvestmentChecks().today).first { $0.id == "all" }
        let expected = (1 + 500.0 / 34_000.0) * (1 - 2_000.0 / 36_750.0) * (1 + 2_200.0 / 37_750.0) - 1
        expect(all?.lastYear?.from == Day(2025, 12, 5) && close(all?.lastYear?.timeWeighted, expected), seen(all?.lastYear?.timeWeighted))
        expect(all?.lastYear?.gain == 70_000 && close(all?.lastYear?.rate, 700.0 / 37_000.0), seen(all?.lastYear?.rate))
    }
}

extension TimeWeightedReturnChecks: CheckList {
    static var checks: [Check] {
        [
            ("depositWeekIsNotGrowth", { TimeWeightedReturnChecks().depositWeekIsNotGrowth() }),
            ("aLoss", { TimeWeightedReturnChecks().aLoss() }),
            ("aGapInTheWeeks", { TimeWeightedReturnChecks().aGapInTheWeeks() }),
            ("noHistoryNoFigure", { TimeWeightedReturnChecks().noHistoryNoFigure() }),
            ("emptiedAccountKeepsItsReturn", { TimeWeightedReturnChecks().emptiedAccountKeepsItsReturn() }),
            ("depositAndMoveInOneWeek", { TimeWeightedReturnChecks().depositAndMoveInOneWeek() }),
            ("aWeekThatCantBeEstimated", { TimeWeightedReturnChecks().aWeekThatCantBeEstimated() }),
            ("noMoneyMovedBothAgree", { TimeWeightedReturnChecks().noMoneyMovedBothAgree() }),
            ("allAccountsOverTwelveMonths", { TimeWeightedReturnChecks().allAccountsOverTwelveMonths() }),
        ]
    }
}
