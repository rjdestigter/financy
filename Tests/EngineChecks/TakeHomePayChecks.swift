import Foundation
import FinanceCore

/// Alberta's tax tables for 2026, which these checks' figures were worked out with.
private let ab = PayrollTables.year(2026, .alberta)

/// Pay that's only a deposit found in a statement, with no job behind it on the Pay screen: what first-run setup
/// leaves a new household with. Made-up figures throughout.
struct TakeHomePayChecks {
    let today = Day(2026, 12, 7)

    /// Born Jan 1, 1970, so 56 today; stops working at 60, on Jan 1, 2030. No growth, inflation, CPP or OAS, so every
    /// amount can be checked by hand.
    func household() -> (data: AppData, chq: UUID, savings: UUID) {
        var d = Seed.blank(today: today)
        let chq = d.accounts[0].id
        d.accounts[0].balance = 500_000
        let savings = Account(name: "Savings", kind: .savings, balance: 2_000_000, balanceDate: today)
        d.accounts.append(savings)
        return (d, chq, savings.id)
    }

    func income(_ name: String, _ amount: Cents, _ recurrence: Recurrence, into account: UUID, category: UUID? = nil) -> RecurringRule {
        RecurringRule(name: name, direction: .income, amount: .fixed(amount), schedule: Schedule(recurrence, start: today),
                      accountID: account, categoryID: category)
    }

    /// What the "Start My Plan" button does; with `endPay` off, the pay is then kept for life, as you can on Scheduled.
    /// Returns the pay that was ended.
    func start(_ d: inout AppData, endPay: Bool, oasStartAge: Int = 70, yearsInCanada: Int = 0) -> [String] {
        var plan = RetirementPlan(birth: Day(1970, 1, 1), retireAge: 60, lifeExpectancy: 90, cppAt65: 0, cppStartAge: 70, oasStartAge: oasStartAge,
                                  yearsInCanada: yearsInCanada)
        plan.inflation = 0
        let before = d.rules
        d.startPlan(plan, today: today)
        let ended = before.filter { r in r.direction == .income && d.rule(r.id)?.schedule.end != r.schedule.end }
        guard !endPay else { return ended.map(\.name) }
        for r in ended { d.rules[d.rules.firstIndex { $0.id == r.id }!].schedule.end = r.schedule.end }
        d.suggestTransfers(today: today)
        return []
    }

    func run(_ d: AppData) -> (plan: RetirementPlan, p: Projection, f: RetirementForecast) {
        let plan = d.resolvedRetirement!
        let p = ProjectionEngine.project(d, today: today, months: d.retirementProjectionMonths(plan, today: today), scenario: .expected)
        return (plan, p, d.retirementForecast(plan, today: today, projection: p, scenario: .expected))
    }

    /// Which income is taken for take-home pay.
    func recognising() {
        var (d, chq, savings) = household()
        var tfsa = Account(name: "TFSA savings", kind: .savings, balance: 0, balanceDate: today)
        tfsa.registration = .tfsa
        d.accounts.append(tfsa)
        let friday = today.adding(days: 4)
        expect(d.isTakeHomePay(income("Northwind Logistics", 248_012, .weekly(weeks: 2, anchor: friday), into: chq)), "every two weeks is pay, whatever it's called")
        expect(d.isTakeHomePay(income("Northwind Logistics", 250_000, .twiceMonthly(.day(15), .lastBusinessDay), into: chq)), "twice a month is pay")
        expect(d.isTakeHomePay(income("Payroll Northwind", 500_000, .monthly(.day(15)), into: chq)), "monthly, and its name says payroll")
        expect(d.isTakeHomePay(income("NORTHWIND PAY", 500_000, .monthly(.day(15)), into: chq)), "the word on its own, in capitals")
        expect(!d.isTakeHomePay(income("Interest Paid", 2_100, .monthly(.day(28)), into: savings)), "'paid' isn't 'pay': interest isn't pay")
        expect(!d.isTakeHomePay(income("Maple Court tenant", 120_000, .monthly(.day(1)), into: chq)), "monthly with another name could be rent")
        // A new data file has a Salary category that no job has given its role yet.
        let salary = d.categories.first { $0.isIncome && $0.name == "Salary" }?.id
        let other = d.categories.first { $0.isIncome && $0.name == "Other income" }?.id
        expect(salary != nil && other != nil, "a new data file has Salary and Other income")
        expect(d.isTakeHomePay(income("Northwind Logistics", 500_000, .monthly(.day(15)), into: chq, category: salary)), "monthly, filed under Salary")
        expect(!d.isTakeHomePay(income("Northwind Logistics", 500_000, .monthly(.day(15)), into: chq, category: other)), "monthly, filed under other income")
        expect(!d.isTakeHomePay(income("Weekly saving", 5_000, .weekly(weeks: 1, anchor: friday), into: tfsa.id)), "into a TFSA is saving, not pay")
        var expense = income("Payroll service", 5_000, .weekly(weeks: 1, anchor: friday), into: chq)
        expense.direction = .expense
        expect(!d.isTakeHomePay(expense), "an expense isn't pay")
        // A job set up on the Pay screen has its own last day and its own tax.
        let withJob = Demo.make(today: today)
        if let job = withJob.payrollRule {
            expect(!withJob.isTakeHomePay(job), "a job's pay isn't a bare deposit")
            expect(withJob.categoryID(role: .salary) == job.categoryID, "though it's filed under Salary")
        } else {
            expect(false, "the demo household has a job")
        }
    }

    /// Starting a plan ends pay when work stops, and leaves other income for you to decide.
    func endsWithWork() {
        var (d, chq, savings) = household()
        let pay = income("Payroll Northwind", 500_000, .monthly(.day(15)), into: chq)
        let interest = income("Interest Paid", 2_100, .monthly(.day(28)), into: savings)
        var contract = income("Weekly contract", 40_000, .weekly(weeks: 1, anchor: today.adding(days: 4)), into: chq)
        contract.schedule.end = .on(Day(2027, 6, 30))
        d.rules += [pay, interest, contract]
        d.rules.append(RecurringRule(name: "Rent", direction: .expense, amount: .fixed(165_000), schedule: Schedule(.monthly(.day(1)), start: today), accountID: chq))

        // Left alone, the deposit is paid for life: what a new household got before.
        var forLife = d
        _ = start(&forLife, endPay: false)
        let before = run(forLife)
        expect(before.p.items.contains { $0.name == pay.name && $0.date > Day(2050, 1, 1) }, "with no end date, pay runs for life")
        expect(forLife.openEndedIncome(before.plan, today: today).map(\.name) == [pay.name, interest.name], "both are flagged, the larger first")

        let ended = start(&d, endPay: true)
        expect(ended == [pay.name], "only the pay with no end date is ended, got \(ended)")
        let r = run(d)
        expect(d.rules.first { $0.id == pay.id }?.schedule.end == .on(Day(2029, 12, 31)), "the day before the 60th birthday")
        expect(d.rules.first { $0.id == contract.id }?.schedule.end == .on(Day(2027, 6, 30)), "an end date of its own is kept")
        expect(d.rules.first { $0.id == interest.id }?.schedule.end == .never, "interest isn't ended")
        let last = r.p.items.filter { $0.name == pay.name }.map(\.date).max()
        expect(last == Day(2029, 12, 14) || last == Day(2029, 12, 15), "the last pay is December 2029, got \(String(describing: last))")
        expect(r.f.years.first { $0.age == 61 }?.work == 2_100 * 12, "at 61 only the interest comes in")
        expect(d.openEndedIncome(r.plan, today: today).map(\.name) == [interest.name], "interest is still to decide")
        if let i = d.rules.firstIndex(where: { $0.id == interest.id }) { d.rules[i].runsForLife = true }
        expect(d.openEndedIncome(r.plan, today: today).isEmpty, "answered 'for life', it isn't flagged again")

        // Nothing to end once that birthday has passed.
        var late = household().data
        late.rules.append(income("Payroll Northwind", 500_000, .monthly(.day(15)), into: late.accounts[0].id))
        let old = RetirementPlan(birth: Day(1960, 1, 1), retireAge: 65)
        expect(late.endTakeHomePay(before: 65, plan: old, today: today).isEmpty && late.rules.last?.schedule.end == .never, "a stop age already behind you ends nothing")

        // A stop age that comes tomorrow: today is the last day of work, so the pay ends today.
        var tomorrow = late
        let turning = RetirementPlan(birth: Day(1961, 12, 8), retireAge: 65)
        expect(tomorrow.endTakeHomePay(before: 65, plan: turning, today: today) == ["Payroll Northwind"] && tomorrow.rules.last?.schedule.end == .on(today),
               "a birthday tomorrow ends the pay today")

        // Pay you've said runs for life isn't ended by starting another plan.
        var kept = household().data
        var keptPay = income("Payroll Northwind", 500_000, .monthly(.day(15)), into: kept.accounts[0].id)
        keptPay.runsForLife = true
        kept.rules.append(keptPay)
        let again = RetirementPlan(birth: Day(1970, 1, 1), retireAge: 60)
        expect(kept.endTakeHomePay(before: 60, plan: again, today: today).isEmpty && kept.rules.last?.schedule.end == .never, "kept for life stays for life")
    }

    /// Take-home pay has its tax off already: no tax figure, no bill. Other income is taxed on top of it.
    func taxedAlready() {
        var (d, chq, _) = household()
        let pay = income("Payroll Northwind", 500_000, .monthly(.day(15)), into: chq)
        d.rules.append(pay)
        d.rules.append(RecurringRule(name: "Rent", direction: .expense, amount: .fixed(165_000), schedule: Schedule(.monthly(.day(1)), start: today), accountID: chq))
        var both = d
        let tenant = income("Maple Court tenant", 100_000, .monthly(.day(1)), into: chq)
        both.rules.append(tenant)

        // Pay alone, kept for life so it's there on both sides of the day work stops.
        _ = start(&d, endPay: false)
        let r = run(d)
        expect(r.f.years.allSatisfy { $0.tax == 0 }, "no year shows tax on take-home pay, got \(r.f.years.filter { $0.tax != 0 }.map { "\($0.age): \($0.tax)" })")
        expect(r.f.years.first { $0.age == 58 }?.work == 6_000_000 && r.f.years.first { $0.age == 66 }?.work == 6_000_000, "the pay still comes in")
        expect(!r.p.items.contains { $0.id.hasPrefix("retire|tax|") }, "and the forecast bills nothing for it")

        // With a tenant's rent as well: that's taxed, in the bracket above the pay.
        _ = start(&both, endPay: false)
        let b = run(both)
        let owed = Money.cents(RetirementRules.tax(taxable: 72_000, pensionIncome: 0, age: 66, in: ab) - RetirementRules.tax(taxable: 60_000, pensionIncome: 0, age: 66, in: ab))
        let shown = b.f.years.first { $0.age == 66 }?.tax ?? 0
        expect(owed > 0 && abs(shown - owed) <= 1, "at 66 the year's tax is the rent's, on top of the pay: \(shown) against \(owed)")
    }

    /// With OAS on top of pay that's kept for life, the forecast bills the tax on the OAS alone.
    func billedOnTop() {
        var (d, chq, _) = household()
        d.rules.append(income("Payroll Northwind", 500_000, .monthly(.day(15)), into: chq))
        _ = start(&d, endPay: false, oasStartAge: 65, yearsInCanada: 40)
        let r = run(d)
        // 2036 is the first whole year of OAS: born Jan 1, so 66 all year.
        let oas = r.p.items.filter { $0.id.hasPrefix("retire|OAS|") && $0.date.year == 2036 }.reduce(0) { $0 + $1.amount }
        expect(oas > 500_000, "a year of OAS, got \(oas)")
        let held = r.p.items.filter { $0.id.hasPrefix("retire|held|") && $0.date.year == 2036 }.reduce(0) { $0 - $1.amount }
        let owed = Money.cents(RetirementRules.tax(taxable: 60_000 + Double(oas) / 100, pensionIncome: 0, age: 66, in: ab)
                               - RetirementRules.tax(taxable: 60_000, pensionIncome: 0, age: 66, in: ab)) - held
        let bill = r.p.items.first { $0.id == "retire|tax|2036" }
        expect(owed > 0 && bill.map { abs(-$0.amount - owed) <= 2 } ?? false, "billed for 2036: \(String(describing: bill?.amount)) against \(owed)")
        let whole = Money.cents(RetirementRules.tax(taxable: 60_000 + Double(oas) / 100, pensionIncome: 0, age: 66, in: ab))
        expect(bill.map { -$0.amount < whole / 2 } ?? false, "well under the tax on the pay and the OAS together (\(whole))")
        expect(!r.p.items.contains { $0.id == "retire|tax|2028" }, "nothing is billed for a year before work stops")
    }
    /// Retired on a tenant's rent alone, with no CPP, OAS, pension or withdrawal yet: that rent is still taxed, and each
    /// retired year's tax is billed on April 30 as the year-by-year table shows it (#221).
    func otherIncomeAlone() {
        var (d, chq, _) = household()
        d.rules.append(income("Maple Court tenant", 400_000, .monthly(.day(1)), into: chq))
        _ = start(&d, endPay: true)
        let r = run(d)
        for age in [60, 61, 64] {
            let year = 1970 + age, shown = r.f.years.first { $0.age == age }?.tax ?? 0
            let bill = r.p.items.first { $0.id == "retire|tax|\(year)" }
            expect(shown > 0 && bill.map { abs(-$0.amount - shown) <= 2 } ?? false,
                   "billed for \(year), at \(age): \(String(describing: bill?.amount)) against \(shown) on the table")
        }
        expect(!r.p.items.contains { $0.id == "retire|tax|2028" }, "nothing is billed for a year before you retire")
    }
}

extension TakeHomePayChecks: CheckList {
    static var checks: [Check] {
        [
            ("recognising", { TakeHomePayChecks().recognising() }),
            ("endsWithWork", { TakeHomePayChecks().endsWithWork() }),
            ("taxedAlready", { TakeHomePayChecks().taxedAlready() }),
            ("billedOnTop", { TakeHomePayChecks().billedOnTop() }),
            ("otherIncomeAlone", { TakeHomePayChecks().otherIncomeAlone() }),
        ]
    }
}
