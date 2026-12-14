import Foundation
import FinanceCore

/// Extra mortgage payments on the Budget (#383): their category is planned by the mortgage, like the regular payment's
/// parts, so it sits under Bills and fixed as "Set by your mortgage" at what the extras take that month. Made-up
/// households from `MortgageChecks`: $200,000.00 owed after the 1 Jan 2027 payment, today 5 Jan 2027.
struct MortgageExtrasPlanChecks {
    let base = MortgageChecks()

    /// The household with an Extra mortgage payments category inside Mortgage, and its id.
    func household(owed: Cents = 20_000_000, payment: Cents = 150_000, tax: Cents = 20_000,
                   extras: [ExtraPaymentPlan]) -> (data: AppData, h: MortgageChecks.Household, extra: UUID) {
        let h = base.household(owed: owed, payment: payment, tax: tax, extras: extras)
        var d = h.data
        var c = FinanceCore.Category(name: CategoryRole.extraMortgage.defaultName, group: "Mortgage")
        c.parentID = d.categoryID(role: .mortgage)
        c.role = .extraMortgage
        d.categories.append(c)
        return (d, h, c.id)
    }

    func monthly(_ amount: Cents, day: Int = 15, from start: Day = Day(2027, 1, 15)) -> ExtraPaymentPlan {
        ExtraPaymentPlan(name: "Monthly extra", amount: .fixed(amount), schedule: Schedule(.monthly(.day(day)), start: start))
    }

    func plan(_ d: AppData, _ month: Day) -> [UUID: Cents] { d.mortgagePlan(from: month, through: month.lastOfMonth) }
    func budget(_ d: AppData, _ month: Day) -> BudgetMonth {
        BudgetEngine.month(d, projection: base.forecast(d), month: month)
    }

    /// A $500.00 extra on the 15th of each month: February's Budget has the category under Bills and fixed, planned
    /// at $500.00 by the mortgage, and the payment listed there.
    func monthlyExtraIsFixed() {
        let (d, _, extra) = household(extras: [monthly(50_000)])
        let b = budget(d, Day(2027, 2, 1))
        let node = b.allNodes.first { $0.id == extra }
        expect(node?.kind == .fixed && node?.auto == .mortgage && node?.ownPlanned == 50_000,
               "\(String(describing: node?.kind)) \(String(describing: node?.auto)) \(String(describing: node?.ownPlanned))")
        expect(b.fixedCategories.contains(extra) && !b.inBudget.contains { $0.categories.contains(extra) }, "not day to day")
        let paid = BudgetEngine.fixedPayments(d, projection: base.forecast(d), in: b).map { "\($0.date) \($0.amount)" }
        expect(paid.contains("2027-02-15 50000"), "\(paid)")
    }

    /// A one-time $10,000.00 lump sum on 10 Mar 2027 plans $10,000.00 in March only. Turned off, it plans nothing.
    func lumpSumInItsMonthOnly() {
        let lump = base.extra("Lump sum", 1_000_000, on: [Day(2027, 3, 10)])
        let (d, _, extra) = household(extras: [lump])
        expect(plan(d, Day(2027, 3, 1))[extra] == 1_000_000, "\(plan(d, Day(2027, 3, 1)))")
        for m in [Day(2027, 2, 1), Day(2027, 4, 1)] { expect(plan(d, m)[extra] == nil, "\(m): \(plan(d, m))") }
        var off = d
        off.mortgage?.extras[0].enabled = false
        expect(plan(off, Day(2027, 3, 1))[extra] == nil, "turned off: \(plan(off, Day(2027, 3, 1)))")
        let node = budget(off, Day(2027, 3, 1)).allNodes.first { $0.id == extra }
        expect(node?.ownPlanned == 0 && node?.isPlanned == false, "\(String(describing: node?.ownPlanned))")
    }

    /// A $10,000.00 lump sum due 3 Jan 2027 that went through at $9,500.00 counts at what it took, also once the plan is
    /// turned off.
    func recordedCountsAtWhatItTook() {
        let lump = base.extra("Lump sum", 1_000_000, on: [Day(2027, 1, 3)])
        var (d, h, extra) = household(extras: [lump])
        Manual.record(.init(kind: .transfer, accountID: h.chequing, toAccountID: h.config.accountID, amount: 950_000, date: Day(2027, 1, 3),
                            payee: "Mortgage", fulfils: .init(key: lump.id, nominal: Day(2027, 1, 3))), in: &d)
        expect(plan(d, Day(2027, 1, 1))[extra] == 950_000, "\(plan(d, Day(2027, 1, 1)))")
        // It went through, so turning the plan off afterwards keeps it planned.
        d.mortgage?.extras[0].enabled = false
        expect(plan(d, Day(2027, 1, 1))[extra] == 950_000, "turned off after: \(plan(d, Day(2027, 1, 1)))")
    }

    /// A $500.00 extra due 1 Mar 2027 paid early, on 26 Feb, counts in February, the month it went through, and not
    /// again in March.
    func paidEarlyCountsOnce() {
        let lump = base.extra("Lump sum", 50_000, on: [Day(2027, 3, 1)])
        var (d, h, extra) = household(extras: [lump])
        Manual.record(.init(kind: .transfer, accountID: h.chequing, toAccountID: h.config.accountID, amount: 50_000, date: Day(2027, 2, 26),
                            payee: "Mortgage", fulfils: .init(key: lump.id, nominal: Day(2027, 3, 1))), in: &d)
        expect(plan(d, Day(2027, 2, 1))[extra] == 50_000, "February: \(plan(d, Day(2027, 2, 1)))")
        expect(plan(d, Day(2027, 3, 1))[extra] == nil, "March: \(plan(d, Day(2027, 3, 1)))")
    }

    /// Two $500.00 extras due the same day, 10 Mar 2027, one recorded: March plans the recorded one and the one still
    /// to come, $1,000.00, as the forecast still takes the second.
    func twoOnOneDateOneRecorded() {
        let plan2 = ExtraPaymentPlan(name: "Twice", amount: .fixed(50_000),
                                     schedule: Schedule(.dates([Day(2027, 3, 10), Day(2027, 3, 10)]), start: Day(2027, 3, 10)))
        var (d, h, extra) = household(extras: [plan2])
        Manual.record(.init(kind: .transfer, accountID: h.chequing, toAccountID: h.config.accountID, amount: 50_000, date: Day(2027, 3, 10),
                            payee: "Mortgage", fulfils: .init(key: plan2.id, nominal: Day(2027, 3, 10))), in: &d)
        let toCome = base.forecast(d).items.filter { base.isExtra($0.source) }.reduce(0) { $0 - $1.amount }
        expect(toCome == 50_000, "the forecast still takes one: \(toCome)")
        expect(plan(d, Day(2027, 3, 1))[extra] == 100_000, "\(plan(d, Day(2027, 3, 1)))")
    }

    /// Each month's extras plan is what the forecast takes for extra payments that month, the payoff month included:
    /// $5,000.00 owed, $1,000.00 payments and $1,500.00 extras on the 15th pay it off with a last extra under $1,500.00.
    func planMatchesTheForecast() {
        let (d, _, extra) = household(owed: 500_000, payment: 100_000, tax: 10_000, extras: [monthly(150_000)])
        let p = base.forecast(d, months: 6)
        let extras = p.items.filter { base.isExtra($0.source) }
        expect(extras.last.map { -$0.amount } ?? 0 < 150_000, "the payoff caps the last one: \(extras.map(\.amount))")
        var month = Day(2027, 2, 1)
        while month <= Day(2027, 6, 1) {
            let forecast = extras.filter { $0.date.firstOfMonth == month }.reduce(0) { $0 - $1.amount }
            expect((plan(d, month)[extra] ?? 0) == forecast, "\(month): plan \(plan(d, month)[extra] ?? 0), forecast \(forecast)")
            month = month.adding(months: 1)
        }
    }
}

extension MortgageExtrasPlanChecks: CheckList {
    static var checks: [Check] {
        [
            ("monthlyExtraIsFixed", { MortgageExtrasPlanChecks().monthlyExtraIsFixed() }),
            ("lumpSumInItsMonthOnly", { MortgageExtrasPlanChecks().lumpSumInItsMonthOnly() }),
            ("recordedCountsAtWhatItTook", { MortgageExtrasPlanChecks().recordedCountsAtWhatItTook() }),
            ("paidEarlyCountsOnce", { MortgageExtrasPlanChecks().paidEarlyCountsOnce() }),
            ("twoOnOneDateOneRecorded", { MortgageExtrasPlanChecks().twoOnOneDateOneRecorded() }),
            ("planMatchesTheForecast", { MortgageExtrasPlanChecks().planMatchesTheForecast() }),
        ]
    }
}
