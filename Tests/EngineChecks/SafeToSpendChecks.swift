import Foundation
import FinanceCore

/// The menu bar's safe-to-spend figure (#267): Budget's "Until payday" figure, or the month's when no pay comes
/// before it ends, with the next pay, the lowest point and what waits. Made-up households only.
struct SafeToSpendChecks {
    func now(_ d: AppData, _ today: Day) -> SafeToSpend {
        let p = ProjectionEngine.project(d, today: today)
        return SafeToSpend.now(d, projection: p, freshness: d.freshness(today: today), today: today)
    }

    /// What Budget's hero shows on that day: "Until payday" when it can, or else the month's money left.
    func budgetFigure(_ d: AppData, _ today: Day) -> Cents {
        let p = ProjectionEngine.project(d, today: today)
        let b = BudgetEngine.month(d, projection: p, month: today.firstOfMonth)
        return BudgetEngine.untilPayday(d, projection: p, in: b, today: today)?.toSpend ?? b.left
    }

    /// Before the 15th's pay it's Budget's share until then; after it, the month's, with the next month's pay next.
    func example() {
        let h = BudgetPlanChecks().household()
        let s = now(h.data, Day(2026, 12, 9))
        guard case .untilPayday(let u) = s.figure else { return expect(false, "\(s.figure)") }
        expect(u.payday == Day(2026, 12, 15) && u.days == 6 && s.amount == 53_347, "\(u)")
        expect(s.nextPay?.day == Day(2026, 12, 15) && s.nextPay?.amount == 300_000)
        expect(s.mainAccount?.name == "Chequing" && s.lowest != nil && s.toReview == 0 && !s.isOver)

        let late = now(h.data, Day(2026, 12, 20))
        guard case .month(let left) = late.figure else { return expect(false, "\(late.figure)") }
        expect(left == late.monthLeft && left == budgetFigure(h.data, Day(2026, 12, 20)), "\(left)")
        expect(late.nextPay?.day == Day(2027, 1, 15) && late.nextPay?.amount == 300_000, "\(String(describing: late.nextPay))")
    }

    /// Every day from late November to early January, both months over plan or not, it's the figure Budget shows.
    func matchesBudgetEveryDay() {
        let h = BudgetPlanChecks().household()
        var over = h.data
        over.transactions.append(Transaction(accountID: over.accounts[0].id, date: Day(2026, 12, 1), payee: "Made-up splurge",
                                             amount: -400_000, categoryID: over.categories.first { $0.name == "Fun" }?.id))
        for d in [h.data, over] {
            var day = Day(2026, 11, 25)
            while day <= Day(2027, 1, 5) {
                let s = now(d, day)
                expect(s.amount == budgetFigure(d, day), "\(day): \(s.amount) vs \(budgetFigure(d, day))")
                // Over plan, the payday share is $0 rather than a negative figure.
                if s.isOver, case .untilPayday = s.figure { expect(s.amount == 0, "\(day)") }
                day = day.adding(days: 1)
            }
        }
        expect(now(over, Day(2026, 12, 9)).isOver && now(over, Day(2026, 12, 20)).title.hasSuffix(" over"))
    }

    /// The menu's lines, in the words people read.
    func wording() {
        var h = BudgetPlanChecks().household()
        let s = now(h.data, Day(2026, 12, 9))
        expect(s.title == "$533", s.title)
        expect(s.heading == "Yours to spend until payday, Tue Dec 15", s.heading)
        expect(s.figureLine == "$533 for 6 days, about $89 a day", s.figureLine)
        expect(s.nextPayLine == "Next pay: $3,000 on Tue Dec 15", s.nextPayLine)
        expect(s.lowestLine?.hasPrefix("Lowest in Chequing: $") == true, "\(String(describing: s.lowestLine))")
        expect(s.reviewLine == nil)
        h.data.transactions.append(Transaction(accountID: h.data.accounts[0].id, date: Day(2026, 12, 8), payee: "Made-up shop",
                                               amount: -2_000, needsReview: true))
        expect(now(h.data, Day(2026, 12, 9)).reviewLine == "1 to review")

        let late = now(h.data, Day(2026, 12, 20))
        expect(late.heading == "Yours to spend in \(Day(2026, 12, 1).monthName)", late.heading)
        expect(late.figureLine.hasSuffix(" left. No pay before Thu Dec 31."), late.figureLine)

        // A card with statements to Oct 28 is late on Dec 7; chequing's are up to date.
        let fresh = AccountFreshnessChecks().household()
        let cards = now(fresh.data, AccountFreshnessChecks().today)
        let lines = cards.statements.map { cards.statementLine($0, accountName: fresh.data.account($0.accountID)?.name ?? "?") }
        expect(lines.contains("Visa: through Oct 28. Time for a new statement.") && lines.contains("Chequing: through Dec 4"),
               "\(lines)")
    }
}

extension SafeToSpendChecks: CheckList {
    static var checks: [Check] {
        [
            ("example", { SafeToSpendChecks().example() }),
            ("matchesBudgetEveryDay", { SafeToSpendChecks().matchesBudgetEveryDay() }),
            ("wording", { SafeToSpendChecks().wording() }),
        ]
    }
}
