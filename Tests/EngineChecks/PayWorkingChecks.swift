import Foundation
import FinanceCore

/// The projected pay stub: a forecast pay with how each line was worked out. It has to be the very pay the Pay screen's
/// row shows, and its notes have to add up to it. Made-up figures throughout (the demo household and jobs built here).
struct PayWorkingChecks {
    let today = Day(2026, 12, 5)

    func same(_ a: PayStatement, _ b: PayStatement) -> Bool {
        a.payDate == b.payDate && a.net == b.net
            && a.items.map { "\($0.name)|\($0.kind)|\($0.amount)" } == b.items.map { "\($0.name)|\($0.kind)|\($0.amount)" }
    }

    /// The stub for a coming pay the way the Pay screen opens it: by the day it's scheduled for.
    func stub(_ d: AppData, _ p: PayrollProfile, _ row: PayStatement) -> ForecastWorking? {
        let days = d.pays(of: p, through: row.payDate.adding(days: 10)).filter { !$0.value.isStatement && $0.value.pay.payDate == row.payDate }.map(\.key)
        expect(days.count == 1, "one pay scheduled for the row paid \(row.payDate)")
        return days.first.flatMap { d.payWorking(of: p, scheduled: $0) }
    }

    func forecasts(_ d: AppData, _ p: PayrollProfile, through: Day) -> [PayStatement] {
        d.allPays(of: p, through: through).filter { !$0.isStatement && $0.pay.payDate >= today }.map(\.pay).sorted { $0.payDate < $1.payDate }
    }

    /// Every coming pay's stub is the row's pay, found by the date the row shows, a pay moved off a weekend included;
    /// its lines are the pay's, each explained, and the net is what's left of gross.
    func matchesTheRows() {
        let d = Demo.make(today: today)
        let p = d.payroll!
        let rows = forecasts(d, p, through: Day(2027, 12, 31))
        expect(rows.count >= 20, "a year of forecast pays: \(rows.count)")
        for row in rows {
            guard let w = stub(d, p, row) else { expect(false, "a stub for \(row.payDate)"); continue }
            expect(same(w.pay, row), "the stub is the row's pay on \(row.payDate)")
            expect(w.pay.net == w.pay.gross - w.pay.deductions, "net is gross less what's taken off")
            expect(w.lines.allSatisfy { !$0.note.isEmpty }, "every line explained on \(row.payDate): \(w.lines.filter { $0.note.isEmpty }.map(\.name))")
            let shown = w.lines.filter { $0.amount != 0 }.map { "\($0.name)|\($0.kind)|\($0.amount)" }
            expect(shown == w.pay.items.filter { $0.amount != 0 }.map { "\($0.name)|\($0.kind)|\($0.amount)" }, "the lines are the pay's on \(row.payDate)")
            expect(w.lines.contains { $0.kind == .cpp } && w.lines.contains { $0.kind == .ei } && w.lines.contains { $0.kind == .incomeTax },
                   "CPP, EI and income tax are always there")
        }
        // Some pay day falls on a weekend and is paid the business day before: the row shows that day.
        let scheduled = d.pays(of: p, through: Day(2027, 12, 31)).filter { !$0.value.isStatement && $0.key >= today }
        let moved = scheduled.filter { $0.key != $0.value.pay.payDate }
        expect(!moved.isEmpty, "the demo has a pay moved off a weekend")
        for m in moved {
            expect(d.payWorking(of: p, scheduled: m.key)?.pay.payDate == m.value.pay.payDate, "a moved pay's stub, paid \(m.value.pay.payDate)")
        }
        expect(d.payWorking(of: p, scheduled: Day(2027, 1, 3)) == nil, "no stub on a day without a pay")
        let statement = p.statements.max { $0.payDate < $1.payDate }!
        expect(d.payWorking(of: p, scheduled: statement.payDate) == nil, "no projected stub for a pay with its statement")
    }

    /// The income tax note's parts give the taxable income it says, and its two taxes give the line.
    func taxAddsUp() {
        let d = Demo.make(today: today)
        let p = d.payroll!
        for row in forecasts(d, p, through: Day(2027, 6, 30)) {
            guard let w = stub(d, p, row) else { continue }
            let s = w.statutory
            func sum(_ f: (ForecastWorking.Line) -> Bool) -> Double { Double(w.lines.filter(f).reduce(0) { $0 + $1.amount }) / 100 }
            let gross = sum { $0.kind == .earning }, benefits = sum { $0.kind == .benefit }
            let rrsp = sum { $0.kind == .rrsp } + sum { $0.kind == .benefit && $0.name.lowercased().contains("rrsp") }
            expect(abs(s.pensionable - (gross + benefits)) < 0.005, "pensionable is pay and benefits")
            expect(abs(s.rrsp - rrsp) < 0.005, "RRSP off taxable income is yours and the match: \(s.rrsp) for \(rrsp)")
            let taxable = Double(s.periods) * (gross + benefits - rrsp - s.enhancedCPP)
            expect(abs(s.taxable - taxable) < 0.01, "taxable from the parts shown: \(s.taxable) for \(taxable)")
            let tax = w.lines.first { $0.kind == .incomeTax }!
            expect(tax.amount == PayrollEngine.c(s.federal / Double(s.periods)) + PayrollEngine.c(s.provincial / Double(s.periods)),
                   "the line is each year's tax over the pays")
            expect(tax.note == "federal and Alberta", tax.note)
            // Each sum on the stub adds up: base, less any exemption, at its rate, is the amount.
            for l in w.lines {
                guard let base = l.base, let rate = l.rate, rate.hasSuffix("%"), let r = Double(rate.dropLast()) else { continue }
                let worked = PayrollEngine.c(Double(base - (l.less ?? 0)) / 100 * r / 100)
                expect(worked == l.amount, "\(l.name): \(base) less \(l.less ?? 0) × \(rate) = \(worked), shown \(l.amount)")
            }
            expect(w.lines.contains { $0.kind == .cpp && $0.base != nil } || w.lines.contains { $0.kind == .cpp && $0.amount == 0 }, "CPP is a sum until its maximum")
            // The brackets cut the year's taxable income without gaps, and come to the tax on the brackets within a dollar.
            let t = PayrollTables.withholding(on: row.payDate, .alberta)
            for (b, th, rates, k) in [(w.federal, t.fedThresholds, t.fedRates, t.fedK), (w.provincial, t.provincial.thresholds, t.provincial.rates, t.provincial.k)] {
                expect(b.slices.first?.from == 0 && b.slices.last?.to == s.taxable && zip(b.slices, b.slices.dropFirst()).allSatisfy { $0.to == $1.from }, "slices cover the year")
                let i = th.lastIndex { s.taxable >= $0 }!
                expect(abs(b.onBrackets - (rates[i] * s.taxable - k[i])) < 1, "on the brackets \(b.onBrackets) for \(rates[i] * s.taxable - k[i])")
                expect(b.topRate == rates[i] && b.tax < b.onBrackets && !b.ownRules, "the next dollar's bracket; credits bring it down")
                expect(abs(b.marginal - b.topRate) < 0.0001, "mid-bracket in Alberta, the next dollar is taxed at its bracket's rate: \(b.marginal)")
            }
            expect(w.federal.tax == s.federal && w.provincial.tax == s.provincial && w.provincial.province == .alberta, "the exact taxes")
            if row.payDate.day > 20, let ded = w.lines.first(where: { $0.kind == .deduction }) {
                expect(ded.note.contains("month-end"), "a month-end pay's deduction is from a month-end statement: \(ded.note)")
            }
        }
    }

    /// EI stops at the year's maximum: the pay that reaches it takes what's left, and after it EI is there at nothing,
    /// saying why. CPP does the same.
    func stopsAtTheMaximum() {
        let d = Demo.make(today: today)
        let p = d.payroll!
        let year = forecasts(d, p, through: Day(2027, 12, 31)).filter { $0.payDate.year == 2027 }
        let stubs = year.compactMap { stub(d, p, $0) }
        expect(stubs.count == year.count, "a stub for each 2027 pay")
        for (kind, label) in [(PayItemKind.ei, "EI"), (.cpp, "CPP")] {
            guard let i = stubs.firstIndex(where: { $0.lines.first { $0.kind == kind }?.amount == 0 }), i > 0 else {
                expect(false, "\(label) reaches its maximum in 2027"); continue
            }
            let after = stubs[i].lines.first { $0.kind == kind }!
            expect(after.note.contains("maximum") && after.note.contains("is paid"), after.note)
            let reaching = stubs[i - 1].lines.first { $0.kind == kind }!
            let left = kind == .ei ? stubs[i - 1].statutory.eiLeft : stubs[i - 1].statutory.cppLeft
            expect(reaching.amount == PayrollEngine.c(left) && reaching.note.hasPrefix("the rest of this year's") && reaching.base == nil, "\(reaching.amount): \(reaching.note)")
            let max = kind == .ei ? stubs[0].statutory.eiMax : stubs[0].statutory.cppMax
            expect(stubs.reduce(0) { $0 + ($1.lines.first { $0.kind == kind }?.amount ?? 0) } == PayrollEngine.c(max), "\(label): the year's maximum in all")
        }
    }

    /// A job with no statements, starting later, with a raise each January: the stub's gross is the row's, and it
    /// says it's from the gross set for the job.
    func fromTheGrossSet() {
        var d = Seed.blank(today: today)
        d.settings.home = .alberta
        let rule = RecurringRule(name: "Northwind Logistics", direction: .income, amount: .fixed(300_000),
                                 schedule: Schedule(.twiceMonthly(.day(15), .last), start: Day(2027, 3, 1)), accountID: d.accounts[0].id)
        d.rules.append(rule)
        var job = PayrollProfile(employer: "Northwind Logistics", ruleID: rule.id, periodsPerYear: 24, salary: [SalaryStep(from: today, gross: 400_000)])
        job.yearlyRaise = 0.03
        d.addJob(job)
        let p = d.payroll!
        let row = forecasts(d, p, through: Day(2028, 3, 31)).first { $0.payDate == Day(2028, 2, 15) }!
        guard let w = stub(d, p, row) else { return expect(false, "a stub") }
        expect(same(w.pay, row) && row.gross == 412_000, "a raise after the job starts: \(row.gross)")
        let pay = w.lines.first { $0.kind == .earning }!
        expect(pay.note == "the gross set for this job, raised in January" && pay.base == 400_000 && pay.rate == "1.03", "\(pay.note) \(pay.rate ?? "")")
        let first = d.payWorking(of: p, scheduled: Day(2027, 3, 15))
        expect(first?.pay.gross == 400_000 && first?.lines.first { $0.kind == .earning }?.note == "the gross set for this job", "no raise before it starts")
    }

    /// A Quebec employer's pay: withheld with Alberta's rules for now, and the stub says so; QPIP is carried, not
    /// worked out.
    func quebecEmployer() {
        var d = Seed.blank(today: today)
        d.settings.home = .ontario
        let rule = RecurringRule(name: "Atelier Nord", direction: .income, amount: .fixed(200_000),
                                 schedule: Schedule(.twiceMonthly(.day(15), .last), start: Day(2026, 1, 1)), accountID: d.accounts[0].id)
        d.rules.append(rule)
        var s = PayStatement(payDate: Day(2026, 11, 30), items: [PayItem(name: "Salaire régulier", kind: .earning, amount: 300_000),
                                                                 PayItem(name: "Impôt fédéral", kind: .incomeTax, amount: 31_000),
                                                                 PayItem(name: "RRQ", kind: .cpp, amount: 18_000),
                                                                 PayItem(name: "AE", kind: .ei, amount: 3_930),
                                                                 PayItem(name: "RQAP", kind: .qpip, amount: 1_482)], net: 0)
        s.net = s.computedNet
        var job = PayrollProfile(employer: "Atelier Nord", ruleID: rule.id, periodsPerYear: 24, statements: [s])
        job.learn()
        d.addJob(job)
        guard let w = d.payWorking(of: d.payroll!, scheduled: Day(2027, 1, 15)) else { return expect(false, "a stub") }
        let tax = w.lines.first { $0.kind == .incomeTax }!
        expect(w.employment == .quebec && tax.note == "federal and Alberta's: Quebec's own aren't built yet", tax.note)
        let qpip = w.lines.first { $0.kind == .qpip }
        expect(qpip?.amount == 1_482 && qpip?.note.contains("carried") == true, qpip?.note ?? "no QPIP line")
        expect(w.lines.first { $0.kind == .earning }?.note == "salary on your Nov 30, 2026 statement", "the salary's statement")
    }

    /// A small pay: CPP is nothing because it's under the exemption, and EI rounds to nothing, with nothing paid yet
    /// this year. Neither says the year's maximum is paid.
    func smallPay() {
        var d = Seed.blank(today: today)
        let rule = RecurringRule(name: "Corner Bakery", direction: .income, amount: .fixed(25),
                                 schedule: Schedule(.twiceMonthly(.day(15), .last), start: Day(2026, 1, 1)), accountID: d.accounts[0].id)
        d.rules.append(rule)
        d.addJob(PayrollProfile(employer: "Corner Bakery", ruleID: rule.id, periodsPerYear: 24, salary: [SalaryStep(from: Day(2026, 1, 1), gross: 25)]))
        guard let w = d.payWorking(of: d.payroll!, scheduled: Day(2027, 1, 15)) else { return expect(false, "a stub") }
        let cpp = w.lines.first { $0.kind == .cpp }!, ei = w.lines.first { $0.kind == .ei }!
        expect(cpp.amount == 0 && cpp.note.contains("under the") && !cpp.note.contains("maximum") && cpp.base == nil && cpp.rate == nil,
               "no sum that isn't true: \(cpp.note)")
        expect(ei.amount == 0 && !ei.note.contains("maximum") && ei.base == 25, ei.note)
        expect(w.statutory.cppLeft > 0 && w.statutory.eiLeft > 0, "nothing paid yet this year")
    }

    /// Rates learned from a statement and a raise with three places: each sum on the stub still gives its amount,
    /// with as many places as that takes.
    func exactRates() {
        var d = Seed.blank(today: today)
        let rule = RecurringRule(name: "Harbour Design", direction: .income, amount: .fixed(300_000),
                                 schedule: Schedule(.twiceMonthly(.day(15), .last), start: Day(2026, 1, 1)), accountID: d.accounts[0].id)
        d.rules.append(rule)
        var s = PayStatement(payDate: Day(2026, 11, 30), items: [PayItem(name: "Regular", kind: .earning, amount: 400_000),
                                                                 PayItem(name: "Income tax", kind: .incomeTax, amount: 60_000),
                                                                 PayItem(name: "Group RRSP", kind: .rrsp, amount: 10_019)], net: 0)
        s.net = s.computedNet
        var job = PayrollProfile(employer: "Harbour Design", ruleID: rule.id, periodsPerYear: 24, statements: [s])
        job.learn()
        job.yearlyRaise = 0.02504
        d.addJob(job)
        guard let w = d.payWorking(of: d.payroll!, scheduled: Day(2027, 1, 15)) else { return expect(false, "a stub") }
        let pay = w.lines.first { $0.kind == .earning }!, rrsp = w.lines.first { $0.kind == .rrsp }!
        expect(pay.amount == 410_016 && pay.rate == "1.02504", "\(pay.amount) from × \(pay.rate ?? "")")
        expect(rrsp.rate == "2.5048%" && PayrollEngine.c(Double(rrsp.base!) / 100 * 2.5048 / 100) == rrsp.amount, "\(rrsp.amount) from × \(rrsp.rate ?? "")")
    }

    /// In Ontario the surtax adds to the next dollar's tax: the marginal rate counts it, where the bracket rate
    /// doesn't, and the stub says Ontario has rules of its own.
    func ontarioSurtax() {
        var d = Seed.blank(today: today)
        d.settings.home = .ontario
        let rule = RecurringRule(name: "Lakeshore Labs", direction: .income, amount: .fixed(300_000),
                                 schedule: Schedule(.twiceMonthly(.day(15), .last), start: Day(2026, 1, 1)), accountID: d.accounts[0].id)
        d.rules.append(rule)
        d.addJob(PayrollProfile(employer: "Lakeshore Labs", ruleID: rule.id, periodsPerYear: 24, salary: [SalaryStep(from: Day(2026, 1, 1), gross: 440_000)]))
        guard let w = d.payWorking(of: d.payroll!, scheduled: Day(2027, 3, 15)) else { return expect(false, "a stub") }
        expect(w.provincial.ownRules && w.provincial.province == .ontario, "Ontario's own rules")
        expect(w.provincial.marginal > w.provincial.topRate + 0.005, "the surtax on the next dollar: \(w.provincial.marginal) for \(w.provincial.topRate)")
        expect(abs(w.federal.marginal - w.federal.topRate) < 0.0001, "federal is its bracket's rate: \(w.federal.marginal)")
    }
}

extension PayWorkingChecks: CheckList {
    static var checks: [Check] {
        [
            ("matchesTheRows", { PayWorkingChecks().matchesTheRows() }),
            ("taxAddsUp", { PayWorkingChecks().taxAddsUp() }),
            ("stopsAtTheMaximum", { PayWorkingChecks().stopsAtTheMaximum() }),
            ("fromTheGrossSet", { PayWorkingChecks().fromTheGrossSet() }),
            ("quebecEmployer", { PayWorkingChecks().quebecEmployer() }),
            ("smallPay", { PayWorkingChecks().smallPay() }),
            ("exactRates", { PayWorkingChecks().exactRates() }),
            ("ontarioSurtax", { PayWorkingChecks().ontarioSurtax() }),
        ]
    }
}
