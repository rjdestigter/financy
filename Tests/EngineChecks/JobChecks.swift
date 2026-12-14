import Foundation
import FinanceCore

/// Recurring amounts that rise each year, and more than one job on Pay.
struct JobChecks {
    let today = Day(2026, 12, 5)

    /// A rising item grows each January 1 in the forecast; a fixed one doesn't; a bill that's arrived keeps its amount.
    func risingAmounts() {
        var d = Demo.make(today: today)
        // The spending estimate is forecast only while there's no day-to-day budget: the budget stands in for it.
        for i in d.categories.indices { d.categories[i].monthlyBudget = 0; d.categories[i].monthPlans = nil }
        let spend = d.rules.first { $0.name == "Day-to-day spending" }!
        let netflix = d.rules.first { $0.name == "Netflix" }!
        expect(spend.rises != nil && netflix.rises == nil, "demo: spending rises, Netflix doesn't")
        let p = ProjectionEngine.project(d, today: today, months: 12 * 11)
        func amount(_ id: UUID, _ year: Int) -> Cents? { p.items.first { $0.source == .rule(id) && $0.date.year == year }.map { -$0.amount } }
        let base = spend.amount.amount(on: today)
        expect(amount(spend.id, 2026) == base, "this year: \(String(describing: amount(spend.id, 2026)))")
        let in2036 = Double(amount(spend.id, 2036) ?? 0)
        expect(abs(in2036 - Double(base) * pow(1.021, 10)) < 1, "ten years of inflation: \(in2036)")
        expect(amount(netflix.id, 2036) == netflix.amount.amount(on: today), "Netflix stays")
        // Its own rate.
        let i = d.rules.firstIndex { $0.id == spend.id }!
        d.rules[i].rises = AmountRise(rate: 0.05, from: today)
        let p5 = ProjectionEngine.project(d, today: today, months: 12 * 3)
        let in2029 = Double(p5.items.first { $0.source == .rule(spend.id) && $0.date.year == 2029 }.map { -$0.amount } ?? 0)
        expect(abs(in2029 - Double(base) * pow(1.05, 3)) < 1, "5% a year: \(in2029)")
        // Inflation follows the retirement plan.
        d.rules[i].rises = AmountRise(from: today)
        d.retirement!.inflation = 0.03
        let p3 = ProjectionEngine.project(d, today: today, months: 12 * 2)
        let in2028 = Double(p3.items.first { $0.source == .rule(spend.id) && $0.date.year == 2028 }.map { -$0.amount } ?? 0)
        expect(abs(in2028 - Double(base) * 1.03 * 1.03) < 1, "plan inflation 3%: \(in2028)")
        // A utility bill's estimate rises line by line and still adds up.
        let enmax = d.rules.first { $0.name == "Enmax" }!
        let later = p3.items.filter { $0.source == .rule(enmax.id) && $0.date.year == 2028 }
        expect(!later.isEmpty && later.allSatisfy { it in (it.lines ?? []).reduce(0) { $0 + $1.amount } == -it.amount }, "Enmax lines add up")
        let plain = enmax.expectedPayment(on: Day(2028, 1, 20), received: [:])
        let risen = enmax.expectedPayment(on: Day(2028, 1, 20), received: [:], inflation: 0.03)
        expect(abs(Double(risen.amount) / Double(plain.amount) - 1.0609) < 0.002, "Enmax rises: \(plain.amount) → \(risen.amount)")
        // Saves and loads.
        let back = try? JSONDecoder.dataFile().decode(AppData.self, from: JSONEncoder().encode(d))
        expect(back?.rules.first { $0.id == spend.id }?.rises == d.rules[i].rises, "round trip")
    }

    /// A job that starts in a few years pays the gross you set when it starts, with raises only after that,
    /// and isn't in this year's tax.
    func futureJobStartsAtItsGross() {
        let (d, ruleID) = withSecondJob(gross: 150_000, from: Day(2030, 9, 30))
        guard let job = d.jobs.first(where: { $0.ruleID == ruleID }) else { expect(false, "job"); return }
        let pays = d.pays(of: job, through: Day(2032, 12, 31)).values.map(\.pay).sorted { $0.payDate < $1.payDate }
        expect(pays.first?.payDate.year == 2030, "first pay in 2030: \(String(describing: pays.first?.payDate))")
        expect(pays.first?.gross == 150_000, "first pay at the gross set: \(String(describing: pays.first?.gross))")
        expect(pays.first { $0.payDate.year == 2031 }?.gross == 153_000, "one raise by 2031")
        expect(pays.first { $0.payDate.year == 2032 }?.gross == 156_060, "two raises by 2032")
        expect(d.taxEstimate(year: today.year)?.jobs == 1, "not in this year's tax")
        expect((d.taxEstimate(year: 2030)?.jobs ?? 0) == 2, "in the tax the year it starts")
        // A job that's already going still grows from the day its gross was set.
        let (now, nowRule) = withSecondJob(gross: 150_000, from: Day(2026, 12, 31))
        let going = now.jobs.first { $0.ruleID == nowRule }!
        let later = now.pays(of: going, through: Day(2028, 12, 31)).values.map(\.pay).filter { $0.payDate.year == 2028 }
        expect(later.first?.gross == 156_060, "raises from today for a job starting now: \(String(describing: later.first?.gross))")
    }

    /// Demo data with a second job: a monthly weekend job with no statements.
    func withSecondJob(gross: Cents = 150_000, from start: Day = Day(2027, 1, 31), end: Day? = nil) -> (AppData, UUID) {
        var d = Demo.make(today: today)
        let chequing = d.accounts.first { $0.kind == .chequing }!
        var s = Schedule(.monthly(.last), start: start)
        if let end { s.end = .on(end) }
        let r = RecurringRule(name: "Weekend bakery", direction: .income, amount: .fixed(100_000), schedule: s, accountID: chequing.id)
        d.rules.append(r)
        var job = PayrollProfile(employer: "Corner Bakery", ruleID: r.id, periodsPerYear: 12, salary: [SalaryStep(from: today, gross: gross)])
        job.yearlyRaise = 0.02
        let i = d.addJob(job)
        expect(i == 1 && d.jobs.count == 2, "added as the second job")
        return (d, r.id)
    }

    /// A second job's pays are worked out from its gross, deposited net of tax, CPP and EI, with raises; the year's tax
    /// counts both jobs.
    func secondJobPays() {
        let (d, ruleID) = withSecondJob()
        let job = d.jobs[1]
        let pays = d.pays(of: job, through: Day(2028, 12, 31)).values.map(\.pay).sorted { $0.payDate < $1.payDate }
        expect(pays.count == 24, "two years of monthly pays: \(pays.count)")
        let jan = pays.first!
        // It starts on Jan 31, 2027 at the gross set; the first raise is the next January.
        expect(jan.gross == 150_000, "starts at the gross set: \(jan.gross)")
        expect(pays.first { $0.payDate.year == 2028 }?.gross == 153_000, "a raise on Jan 1, 2028")
        // $18,000 a year is under the basic personal amounts, so no tax comes off; CPP and EI do.
        expect(jan.total(.cpp) > 0 && jan.total(.ei) > 0 && jan.total(.incomeTax) == 0, "deductions taken")
        expect(jan.net == jan.gross - jan.deductions, "net")
        // The forecast deposits the net, split into lines.
        let p = ProjectionEngine.project(d, today: today, months: 18)
        let item = p.items.first { $0.source == .rule(ruleID) && $0.date.year == 2027 }
        expect(item?.amount == jan.net, "deposit \(String(describing: item?.amount)) vs net \(jan.net)")
        expect((item?.lines ?? []).reduce(0) { $0 + $1.amount } == jan.net, "lines add up")
        // The year's tax: both jobs' pay, both jobs' withholding.
        let both = d.taxEstimate(year: 2027)!
        var alone = d
        alone.removeJob(1)
        let one = alone.taxEstimate(year: 2027)!
        let second = pays.filter { $0.payDate.year == 2027 }
        expect(both.employment - one.employment == second.reduce(0) { $0 + $1.gross + $1.benefits }, "employment adds the second job")
        expect(both.withheld - one.withheld == second.reduce(0) { $0 + $1.total(.incomeTax) }, "withholding adds up")
        expect(both.jobs == 2 && one.jobs == 1, "jobs counted")
        // Each employer withholds as if it were the only job, so the year comes out owing more.
        expect(both.refund < one.refund, "owing more with two: \(one.refund) → \(both.refund)")
        // Both max out CPP and EI: the extra comes back.
        expect(both.overpaid > 0, "CPP and EI over the maximum with the main job maxing out: \(both.overpaid)")
        expect(both.cpp <= PayrollEngine.c(PayrollTables.year(2027, .alberta).cppMax), "CPP credit capped")
        // Budget plans both jobs' deductions.
        let plan = d.payrollPlan(from: Day(2027, 1, 1), through: Day(2027, 1, 31))
        let planOne = alone.payrollPlan(from: Day(2027, 1, 1), through: Day(2027, 1, 31))
        expect(plan.values.reduce(0, +) > planOne.values.reduce(0, +), "budget counts both")
    }

    /// The second job carries into retirement: its gross counts as work, its tax is settled with the year's.
    func secondJobInRetirement() {
        let (d, ruleID) = withSecondJob(gross: 120_000, from: Day(2049, 5, 31), end: Day(2054, 4, 30))
        let plan = d.resolvedRetirement!
        let p = ProjectionEngine.project(d, today: today, months: d.retirementProjectionMonths(plan, today: today))
        let f = d.retirementForecast(plan, today: today, projection: p, scenario: .expected)
        let pays = p.items.filter { $0.source == .rule(ruleID) }
        expect(pays.count == 60, "five years of pays: \(pays.count)")
        expect(pays.allSatisfy { $0.amount < Cents(Double(120_000) * pow(1.02, 28)) }, "deposits are net")
        let y = f.years.first { $0.age == 64 }!
        var without = d
        without.removeJob(1)
        without.rules.removeAll { $0.id == ruleID }
        let p0 = ProjectionEngine.project(without, today: today, months: d.retirementProjectionMonths(plan, today: today))
        let f0 = without.retirementForecast(without.resolvedRetirement!, today: today, projection: p0, scenario: .expected)
        let y0 = f0.years.first { $0.age == 64 }!
        // Gross a year at 64, in today's dollars: 12 pays of $1,200 from when it starts in 2049 (raises only after
        // that), worth less after the 2.1% inflation of the years before.
        let extra = Double(y.work - y0.work) / 100

        expect(extra > 8_700 && extra < 9_300, "work at 64 adds the job's gross: \(extra)")
        expect(f.leftAtEnd >= f0.leftAtEnd, "more left with the job")
    }

    /// The Retirement page counts everyday accounts with savings: money runs out when they're overdrawn by more than
    /// the retirement accounts hold, not when the retirement accounts can't pay a withdrawal.
    func everydayAccountsCount() {
        var d = Demo.make(today: today)
        func forecast(_ data: AppData) -> RetirementForecast {
            let plan = data.resolvedRetirement!
            let p = ProjectionEngine.project(data, today: today, months: data.retirementProjectionMonths(plan, today: today))
            return data.retirementForecast(plan, today: today, projection: p, scenario: .expected)
        }
        let f = forecast(d)
        expect(f.cashAccounts.contains("Everyday Chequing"), "everyday accounts: \(f.cashAccounts)")
        expect(f.years.allSatisfy { $0.money == $0.balance + $0.cash }, "money is both")
        expect(f.years.first!.cash != 0, "cash today: \(f.years.first!.cash)")
        expect(f.leftAtEnd == f.years.last!.balance + f.years.last!.cash)
        // Spending far more than comes in once retired: the as-needed transfers empty everything
        // else first, so there's one day it all runs out.
        let chequing = d.accounts.first { $0.kind == .chequing }!
        d.rules.append(RecurringRule(name: "Travel", direction: .expense, amount: .fixed(4_000_000),
                                     schedule: Schedule(.monthly(.day(5)), start: Day(2049, 6, 1)), accountID: chequing.id))
        let g = forecast(d)
        expect(f.runsOut == nil && g.runsOut != nil, "the money's gone: \(String(describing: g.runsOut))")
        let at = g.runsOutAt ?? 0
        expect(at > 62 && g.years.first { $0.age == at + 1 }!.money < 0, "nothing left after \(at)")
    }

    /// Statements go to the job they're from: the main one, another one, or a new one for a new employer.
    func statementsFileToTheirJob() throws {
        var (d, ruleID) = withSecondJob()
        let main = d.payroll!.statements.count
        let s = PayStatement(payDate: Day(2027, 1, 29), items: [PayItem(name: "Regular", kind: .earning, amount: 150_000),
                                                                PayItem(name: "Income tax", kind: .incomeTax, amount: 10_000)], net: 140_000)
        let f = try d.filePayStatement(s, employer: "Corner Bakery Ltd.")
        expect(f.job == 1, "to the bakery: \(f.job)")
        expect(d.jobs[1].statements.count == 1 && d.payroll!.statements.count == main, "main job untouched")
        let pays = d.pays(of: d.jobs[1], through: Day(2027, 3, 31))
        expect(pays.values.contains { $0.isStatement && $0.pay.net == 140_000 }, "the statement replaces the forecast")
        expect(d.job(forRule: ruleID)?.employer == "Corner Bakery", "found by its deposit item")
        // A third employer with its own deposit item becomes a new job.
        let chequing = d.accounts.first { $0.kind == .chequing }!
        d.rules.append(RecurringRule(name: "Lakeside Tutoring", direction: .income, amount: .fixed(50_000),
                                     schedule: Schedule(.monthly(.day(15)), start: Day(2027, 1, 1)), accountID: chequing.id))
        let t = PayStatement(payDate: Day(2027, 1, 15), items: [PayItem(name: "Hours", kind: .earning, amount: 52_000),
                                                                PayItem(name: "CPP", kind: .cpp, amount: 2_000)], net: 50_000)
        let g = try d.filePayStatement(t, employer: "Lakeside Tutoring")
        expect(g.job == 2 && d.jobs.count == 3 && d.jobs[2].periodsPerYear == 12, "new job: \(g.job)")
        // Removing the main job keeps the year-end figures on the next one.
        d.payroll!.otherIncome = 12_345
        d.removeJob(0)
        expect(d.payroll?.employer == "Corner Bakery" && d.payroll?.otherIncome == 12_345 && d.jobs.count == 2, "promoted")
        let back = try JSONDecoder.dataFile().decode(AppData.self, from: JSONEncoder().encode(d))
        expect(back.otherJobs?.first?.employer == "Lakeside Tutoring", "round trip")
    }

    /// Pay worked out on Pay shows its net pay on Scheduled: the deposit the forecast has next, into the account it's
    /// paid into, not the payroll RRSP contribution that comes off the same pay, nor the item's own amount of 0.
    func scheduledPayShowsItsNetPay() {
        let day = Day(2026, 12, 10)
        var d = Demo.make(today: day)
        guard let r = d.payrollRule, let job = d.job(forRule: r.id) else { expect(false, "demo pay"); return }
        expect(r.typicalPayment(from: day) == 0, "its own amount: \(r.typicalPayment(from: day))")
        let p = ProjectionEngine.project(d, today: day, months: 2)
        guard let next = p.next(ofRule: r.id) else { expect(false, "a next deposit"); return }
        expect(next.nominal == Day(2026, 12, 15) && next.accountID == r.accountID,
               "next: \(next.nominal) into \(d.account(next.accountID)?.name ?? "?")")
        expect(p.items.contains { $0.source == .rule(r.id) && $0.date == next.date && $0.accountID == job.rrspAccountID },
               "the RRSP contribution the same day is there too")
        let net = d.netPay(ofRule: r, from: next.nominal)
        expect(net != nil && net! > 0 && net == next.amount, "shown \(String(describing: net)), forecast \(next.amount)")
        expect(net == d.pays(of: job, through: Day(2026, 12, 31))[next.nominal]?.pay.net, "the pay calculator's net")
        expect(d.netPay(ofRule: r, from: day) == net, "from today: the same deposit")
        // After the last pay, that one.
        let i = d.rules.firstIndex { $0.id == r.id }!
        d.rules[i].schedule.end = .on(Day(2026, 12, 31))
        let last = d.pays(of: job, through: Day(2027, 12, 31)).max { $0.key < $1.key }
        expect(last?.key.year == 2026 && d.netPay(ofRule: d.rules[i], from: Day(2027, 3, 1)) == last?.value.pay.net, "the last pay")
        // An item with an amount of its own isn't pay.
        let netflix = d.rules.first { $0.name == "Netflix" }!
        expect(d.netPay(ofRule: netflix, from: day) == nil, "Netflix isn't pay")
    }
}

extension JobChecks: CheckList {
    static var checks: [Check] {
        [
            ("risingAmounts", { JobChecks().risingAmounts() }),
            ("secondJobPays", { JobChecks().secondJobPays() }),
            ("secondJobInRetirement", { JobChecks().secondJobInRetirement() }),
            ("statementsFileToTheirJob", { try JobChecks().statementsFileToTheirJob() }),
            ("everydayAccountsCount", { JobChecks().everydayAccountsCount() }),
            ("futureJobStartsAtItsGross", { JobChecks().futureJobStartsAtItsGross() }),
            ("scheduledPayShowsItsNetPay", { JobChecks().scheduledPayShowsItsNetPay() }),
        ]
    }
}
