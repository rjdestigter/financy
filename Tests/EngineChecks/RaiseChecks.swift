import Foundation
import FinanceCore

/// Raises you record on Pay: the gross a pay from the day each takes effect, kept until a statement from then on takes
/// over. Made-up figures throughout (the jobs built here).
struct RaiseChecks {
    let today = Day(2026, 12, 5)
    let employer = "Harbour Design"

    func statement(_ day: Day, gross: Cents) -> PayStatement {
        var s = PayStatement(payDate: day, items: [PayItem(name: "Regular", kind: .earning, amount: gross),
                                                   PayItem(name: "Income tax", kind: .incomeTax, amount: gross * 15 / 100),
                                                   PayItem(name: "CPP", kind: .cpp, amount: gross * 5 / 100),
                                                   PayItem(name: "EI", kind: .ei, amount: gross * 16 / 1000)], net: 0)
        s.net = s.computedNet
        return s
    }

    /// A job paid twice a month, with a Nov 30 statement at $4,000 and a 3% raise expected each January.
    func household() -> AppData {
        var d = Seed.blank(today: today)
        d.settings.home = .alberta
        let rule = RecurringRule(name: employer, direction: .income, amount: .fixed(300_000),
                                 schedule: Schedule(.twiceMonthly(.day(15), .last), start: Day(2026, 1, 1)), accountID: d.accounts[0].id)
        d.rules.append(rule)
        var job = PayrollProfile(employer: employer, ruleID: rule.id, periodsPerYear: 24, statements: [statement(Day(2026, 11, 30), gross: 400_000)])
        job.learn()
        job.yearlyRaise = 0.03
        d.addJob(job)
        return d
    }

    /// The forecast pay's gross on or just after a pay day (one on a weekend moves).
    func gross(_ d: AppData, near day: Day) -> Cents? {
        d.allPays(of: d.payroll!, through: day.adding(days: 10)).filter { !$0.isStatement && abs($0.pay.payDate.days(until: day)) <= 3 }.first?.pay.gross
    }

    /// A raise is from a day after the newest statement, at a gross above nothing; one on the same day is replaced.
    func recordsOnlyAfterTheStatements() {
        var d = household()
        var results: [Bool] = []
        d.updateJob(0) { p in
            results = [p.recordRaise(from: Day(2026, 11, 30), gross: 420_000), p.recordRaise(from: Day(2026, 11, 1), gross: 420_000),
                       p.recordRaise(from: Day(2027, 3, 1), gross: 0), p.recordRaise(from: Day(2027, 3, 1), gross: 415_000),
                       p.recordRaise(from: Day(2027, 3, 1), gross: 420_000)]
        }
        expect(results == [false, false, false, true, true], "refused on or before the statement, or at nothing: \(results)")
        var huge = false
        d.updateJob(0) { huge = $0.recordRaise(from: Day(2027, 4, 1), gross: PayrollProfile.largestRaisedGross + 1) }
        expect(!huge, "past the most a pay can be: refused")
        expect(d.payroll!.raises == [SalaryStep(from: Day(2027, 3, 1), gross: 420_000)], "one raise, the second replacing the first: \(d.payroll!.raises)")
    }

    /// Before the raise, pays stay at the statement's gross: the raise takes the place of January's expected one. From it,
    /// its gross; the January after, the yearly raise on it.
    func forecastFromTheRaise() {
        var d = household()
        expect(gross(d, near: Day(2027, 1, 15)) == 412_000, "without a raise recorded, January's expected one")
        d.updateJob(0) { $0.recordRaise(from: Day(2027, 3, 1), gross: 420_000) }
        expect(gross(d, near: Day(2027, 1, 15)) == 400_000 && gross(d, near: Day(2027, 2, 26)) == 400_000, "before the raise: the statement's gross")
        expect(gross(d, near: Day(2027, 3, 15)) == 420_000 && gross(d, near: Day(2027, 12, 31)) == 420_000, "from the raise: its gross")
        let story = d.payStory(of: d.payroll!, scheduled: Day(2027, 3, 15))
        expect(story?.changes.contains { $0.label == "The raise you recorded from Mar 1, 2027" && $0.amount == 20_000 } == true,
               "the stub names it: \(story?.changes.map(\.label) ?? [])")
        expect(gross(d, near: Day(2028, 1, 14)) == 432_600, "the January after: 3% on it, \(gross(d, near: Day(2028, 1, 14)) ?? 0)")
        let w = d.payWorking(of: d.payroll!, scheduled: Day(2027, 3, 15))
        expect(w?.lines.first { $0.kind == .earning }?.note == "the raise you recorded from Mar 1, 2027", w?.lines.first { $0.kind == .earning }?.note ?? "no stub")
        d.updateJob(0) { $0.removeRaise(from: Day(2027, 3, 1)) }
        expect(d.payroll!.raises.isEmpty && gross(d, near: Day(2027, 3, 15)) == 412_000, "removed: back to the expected raise")
    }

    /// A statement from before the raise's day leaves it, whatever its gross; one from on or after it takes over, at the
    /// gross it shows.
    func statementsTakeOver() throws {
        var d = household()
        d.updateJob(0) { $0.recordRaise(from: Day(2027, 3, 1), gross: 420_000) }
        try d.filePayStatement(statement(Day(2026, 12, 15), gross: 400_000), employer: employer)
        expect(d.payroll!.raises.map(\.from) == [Day(2027, 3, 1)], "a statement the same as before leaves it")
        try d.filePayStatement(statement(Day(2026, 12, 31), gross: 405_000), employer: employer)
        expect(d.payroll!.raises.map(\.from) == [Day(2027, 3, 1)] && gross(d, near: Day(2027, 1, 15)) == 405_000,
               "a new gross before the raise leaves it: \(d.payroll!.salary)")
        expect(gross(d, near: Day(2027, 3, 15)) == 420_000, "and the raise still sets the pays from its day")
        try d.filePayStatement(statement(Day(2027, 3, 15), gross: 418_000), employer: employer)
        expect(d.payroll!.raises.isEmpty && d.payroll!.gross(on: Day(2027, 3, 15)) == 418_000, "the statement on the raise's pay takes over")
        expect(gross(d, near: Day(2027, 3, 31)) == 418_000, "the pays after it at the statement's gross")
    }

    /// A statement after the raise, at the raise's gross, takes over too: the yearly raise counts from it, not the raise.
    func sameGrossTakesOver() throws {
        var d = household()
        d.updateJob(0) { $0.recordRaise(from: Day(2027, 3, 1), gross: 420_000) }
        try d.filePayStatement(statement(Day(2028, 1, 14), gross: 420_000), employer: employer)
        expect(d.payroll!.raises.isEmpty, "the raise is known now")
        expect(gross(d, near: Day(2028, 2, 15)) == 420_000, "no January raise the statement didn't show: \(gross(d, near: Day(2028, 2, 15)) ?? 0)")
        expect(gross(d, near: Day(2029, 1, 15)) == 432_600, "the next January's: \(gross(d, near: Day(2029, 1, 15)) ?? 0)")
    }

    /// A salary step learned from a later statement isn't a raise you've recorded: a pay between statements without
    /// one of its own still gets the yearly raise.
    func statementStepsDontHoldRaises() throws {
        var d = household()
        try d.filePayStatement(statement(Day(2027, 3, 15), gross: 430_000), employer: employer)
        expect(d.payroll!.raises.isEmpty, "a statement's salary isn't a recorded raise")
        expect(gross(d, near: Day(2027, 1, 15)) == 412_000, "January's raise before it: \(gross(d, near: Day(2027, 1, 15)) ?? 0)")
    }

    /// The gross set for a job before its first statement isn't a raise: a statement from before that day takes over
    /// from it, and raises recorded on top of it stay.
    func firstStatementReplacesTheGrossSet() throws {
        var d = Seed.blank(today: today)
        let rule = RecurringRule(name: employer, direction: .income, amount: .fixed(300_000),
                                 schedule: Schedule(.twiceMonthly(.day(15), .last), start: Day(2026, 1, 1)), accountID: d.accounts[0].id)
        d.rules.append(rule)
        d.addJob(PayrollProfile(employer: employer, ruleID: rule.id, periodsPerYear: 24, salary: [SalaryStep(from: today, gross: 400_000)]))
        d.updateJob(0) { $0.recordRaise(from: Day(2027, 6, 1), gross: 450_000) }
        try d.filePayStatement(statement(Day(2026, 11, 30), gross: 430_000), employer: employer)
        let p = d.payroll!
        expect(p.raises == [SalaryStep(from: Day(2027, 6, 1), gross: 450_000)], "only the raise you recorded: \(p.raises)")
        expect(gross(d, near: Day(2026, 12, 15)) == 430_000 && gross(d, near: Day(2027, 6, 15)) == 450_000, "the statement's gross, then the raise: \(p.salary)")
    }

    /// A raise on a bonus statement's day at its whole gross would look like the step an older Financy left when it took
    /// the bonus for salary, which opening the file takes out: it isn't recorded. One at another gross is, and opening
    /// the file keeps it.
    func notWhereABonusWas() throws {
        var d = household()
        var bonus = PayStatement(payDate: Day(2026, 12, 15), items: [PayItem(name: "Bonus", kind: .earning, amount: 420_000),
                                                                     PayItem(name: "Income tax", kind: .incomeTax, amount: 120_000)], net: 0)
        bonus.net = bonus.computedNet
        try d.filePayStatement(bonus, employer: employer)
        var results: [Bool] = []
        d.updateJob(0) { results = [$0.recordRaise(from: Day(2026, 12, 15), gross: 420_000), $0.recordRaise(from: Day(2026, 12, 15), gross: 421_000)] }
        expect(results == [false, true] && d.payroll!.oneTimePayClash(from: Day(2026, 12, 15), gross: 420_000) != nil, "the bonus's gross refused: \(results)")
        _ = d.bringUpToDate(today: today)
        expect(d.payroll!.raises == [SalaryStep(from: Day(2026, 12, 15), gross: 421_000)], "kept on opening: \(d.payroll!.raises)")
    }

    /// A bonus statement filed after a raise, on its day at its gross, from after an older Financy stopped taking bonuses
    /// for salary: opening the file keeps the raise.
    func bonusAfterARaise() throws {
        var d = household()
        d.updateJob(0) { $0.recordRaise(from: Day(2027, 1, 15), gross: 420_000) }
        var bonus = PayStatement(payDate: Day(2027, 1, 15), items: [PayItem(name: "Bonus", kind: .earning, amount: 420_000),
                                                                    PayItem(name: "Income tax", kind: .incomeTax, amount: 120_000)], net: 0)
        bonus.net = bonus.computedNet
        try d.filePayStatement(bonus, employer: employer)
        _ = d.bringUpToDate(today: today)
        expect(d.payroll!.raises == [SalaryStep(from: Day(2027, 1, 15), gross: 420_000)], "kept on opening: \(d.payroll!.salary)")
    }

    /// A first statement at a recorded raise's gross still gets its own salary step: the raise, removed later, leaves the
    /// statement's gross, not nothing.
    func statementStepUnderARaise() throws {
        var d = Seed.blank(today: today)
        let rule = RecurringRule(name: employer, direction: .income, amount: .fixed(300_000),
                                 schedule: Schedule(.twiceMonthly(.day(15), .last), start: Day(2026, 1, 1)), accountID: d.accounts[0].id)
        d.rules.append(rule)
        d.addJob(PayrollProfile(employer: employer, ruleID: rule.id, periodsPerYear: 24, salary: [SalaryStep(from: today, gross: 400_000)]))
        d.updateJob(0) { $0.recordRaise(from: Day(2027, 6, 1), gross: 450_000) }
        try d.filePayStatement(statement(Day(2026, 11, 30), gross: 450_000), employer: employer)
        d.updateJob(0) { $0.removeRaise(from: Day(2027, 6, 1)) }
        expect(d.payroll!.salary == [SalaryStep(from: Day(2026, 11, 30), gross: 450_000)] && gross(d, near: Day(2026, 12, 15)) == 450_000,
               "the statement's own step: \(d.payroll!.salary)")
    }

    /// A statement from after a raise's day at the old pay took over from it: that's said, until the next statement,
    /// and forgetting it lets the statement stand. One at the raise's pay is no news.
    func replacedRaiseIsSaid() throws {
        var d = household()
        d.updateJob(0) { $0.recordRaise(from: Day(2027, 3, 1), gross: 420_000) }
        expect(d.payroll!.replacedRaise == nil, "nothing replaced yet")
        try d.filePayStatement(statement(Day(2027, 3, 15), gross: 400_000), employer: employer)
        let r = d.payroll!.replacedRaise
        expect(r?.raise == SalaryStep(from: Day(2027, 3, 1), gross: 420_000) && r?.statement.payDate == Day(2027, 3, 15) && d.payroll!.raises.isEmpty,
               "the Mar 15 statement replaced the raise: \(String(describing: r))")
        var later = d
        try later.filePayStatement(statement(Day(2027, 3, 31), gross: 400_000), employer: employer)
        expect(later.payroll!.replacedRaise == nil, "the next statement puts it away")
        var bonusLater = d
        var bonus = PayStatement(payDate: Day(2027, 3, 20), items: [PayItem(name: "Bonus", kind: .earning, amount: 100_000)], net: 0)
        bonus.net = bonus.computedNet
        try bonusLater.filePayStatement(bonus, employer: employer)
        expect(bonusLater.payroll!.replacedRaise == nil, "a bonus statement after it puts it away too")
        d.updateJob(0) { $0.forgetReplacedRaise() }
        expect(d.payroll!.replacedRaise == nil && !d.payroll!.salary.contains { $0.from == Day(2027, 3, 1) } && gross(d, near: Day(2027, 3, 31)) == 400_000,
               "forgotten, the statement stands: \(d.payroll!.salary)")

        // The statement that replaced the raise put right as only a bonus: the raise counts again.
        var refiled = household()
        refiled.updateJob(0) { $0.recordRaise(from: Day(2027, 3, 1), gross: 420_000) }
        try refiled.filePayStatement(statement(Day(2027, 3, 15), gross: 418_000), employer: employer)
        var asBonus = PayStatement(payDate: Day(2027, 3, 15), items: [PayItem(name: "Bonus", kind: .earning, amount: 418_000)], net: 0)
        asBonus.net = asBonus.computedNet
        try refiled.filePayStatement(asBonus, employer: employer)
        expect(refiled.payroll!.raises == [SalaryStep(from: Day(2027, 3, 1), gross: 420_000)] && gross(refiled, near: Day(2027, 3, 31)) == 420_000,
               "refiled as a bonus, the raise is back: \(refiled.payroll!.salary)")

        var same = household()
        same.updateJob(0) { $0.recordRaise(from: Day(2027, 3, 1), gross: 420_000) }
        try same.filePayStatement(statement(Day(2027, 3, 15), gross: 420_000), employer: employer)
        expect(same.payroll!.replacedRaise == nil, "a statement at the raise's pay says nothing")
    }

    /// Salary changes that weren't raises you recorded say nothing: the gross set before a job's first statement, and
    /// the demo's salary history.
    func onlyRecordedRaisesAreSaid() throws {
        var d = Seed.blank(today: today)
        let rule = RecurringRule(name: employer, direction: .income, amount: .fixed(300_000),
                                 schedule: Schedule(.twiceMonthly(.day(15), .last), start: Day(2026, 1, 1)), accountID: d.accounts[0].id)
        d.rules.append(rule)
        d.addJob(PayrollProfile(employer: employer, ruleID: rule.id, periodsPerYear: 24, salary: [SalaryStep(from: today, gross: 400_000)]))
        try d.filePayStatement(statement(Day(2026, 12, 15), gross: 430_000), employer: employer)
        expect(d.payroll!.replacedRaise == nil, "the gross set isn't a raise: \(d.payroll!.salary)")
        expect(Demo.make(today: today).payroll!.replacedRaise == nil, "the demo's April salary isn't one")
        // A raise between statements whose newest statement didn't take over (its pay isn't the salary from its day) isn't
        // said to be replaced: the coming pays still follow the raise.
        let untaken = PayrollProfile(employer: employer, periodsPerYear: 24,
                                     salary: [SalaryStep(from: Day(2026, 11, 13), gross: 400_000), SalaryStep(from: Day(2026, 11, 20), gross: 410_000)],
                                     statements: [statement(Day(2026, 11, 13), gross: 400_000), statement(Day(2026, 11, 30), gross: 400_000)])
        expect(untaken.replacedRaise == nil, "the statement didn't take over")
    }

    /// No salary to raise from (a job whose only statement is a bonus): nothing is recorded.
    func needsASalary() {
        var job = PayrollProfile(employer: employer, periodsPerYear: 24)
        expect(job.salaryKnownOn == nil && !job.recordRaise(from: Day(2027, 3, 1), gross: 420_000) && job.salary.isEmpty, "nothing to raise from")
    }

    /// The gross set for a job without statements is from today: raises recorded for later stay.
    func grossSetKeepsRaises() {
        var d = Seed.blank(today: today)
        let rule = RecurringRule(name: "Northwind Logistics", direction: .income, amount: .fixed(300_000),
                                 schedule: Schedule(.twiceMonthly(.day(15), .last), start: Day(2026, 1, 1)), accountID: d.accounts[0].id)
        d.rules.append(rule)
        d.addJob(PayrollProfile(employer: "Northwind Logistics", ruleID: rule.id, periodsPerYear: 24, salary: [SalaryStep(from: Day(2026, 6, 1), gross: 400_000)]))
        var recorded = false
        d.updateJob(0) { recorded = $0.recordRaise(from: Day(2027, 6, 1), gross: 440_000) }
        d.updateJob(0) { $0.setGross(410_000, today: today) }
        let p = d.payroll!
        expect(recorded && p.raises == [SalaryStep(from: Day(2027, 6, 1), gross: 440_000)], "the raise stays: \(p.salary)")
        expect(p.gross(on: today) == 410_000 && p.salary.count == 2, "the gross set from today, the old one gone: \(p.salary)")
    }

    /// A raise each year far past any real one stops at the most a pay can be, instead of stopping the app (#349):
    /// $4,000 a pay with 500% a year would pass the whole cents there are by 2041. Pays forecast to 2060 stay at most
    /// $10 million.
    func hugeYearlyRaiseStops() {
        var d = household()
        d.updateJob(0) { $0.yearlyRaise = 5 }
        // allPays is in no order (it's for adding up), so by date.
        let pays = d.allPays(of: d.payroll!, through: Day(2060, 12, 31)).filter { !$0.isStatement }.map(\.pay)
            .sorted { $0.payDate < $1.payDate }
        let newest = pays.suffix(3).map { "\($0.payDate) \($0.gross)" }
        expect(pays.last?.gross == PayrollProfile.largestRaisedGross && pays.map(\.gross).max() == PayrollProfile.largestRaisedGross,
               "\(newest)")
        expect(d.payroll!.forecastGross(on: Day(2070, 6, 1)) == PayrollProfile.largestRaisedGross, "a forecast far ahead")
        // A pay's stub too, with a raise so large its first year passes the whole cents there are: no factor shown.
        d.updateJob(0) { $0.yearlyRaise = 1e15 }
        let stub = d.payWorking(of: d.payroll!, scheduled: Day(2027, 1, 15))
        let regular = stub?.lines.first { $0.kind == .earning }
        expect(regular?.amount == PayrollProfile.largestRaisedGross && regular?.rate == nil, "\(String(describing: regular))")
        // A cut of all of it or more leaves nothing, every year after: never a pay again.
        d.updateJob(0) { $0.yearlyRaise = -3 }
        let cut = (1...30).map { d.payroll!.forecastGross(on: Day(2026 + $0, 6, 1)) }
        expect(cut.allSatisfy { $0 == 0 }, "\(cut.prefix(4))")
    }

    /// For any gross and raise, after any number of years, a pay stays between nothing and the most a pay can be (or
    /// its own gross, if that's more), and a raise above nothing never lowers it from one year to the next.
    func raisedStaysInRange() {
        for base: Cents in [0, 400_000, PayrollProfile.largestRaisedGross, PayrollProfile.largestRaisedGross * 2, .max] {
            for raise in [-3.0, -1.0, -0.5, 0.02, 1.0, 5.0, 1e300, .infinity] {
                var last: Cents = 0
                for n in [0, 1, 13, 34, 200, 5_000] {
                    let g = PayrollProfile.raised(base, by: raise, times: n)
                    expect(g >= 0 && g <= max(base, PayrollProfile.largestRaisedGross), "\(base) \(raise) \(n): \(g)")
                    if raise > 0 { expect(g >= last, "\(base) \(raise) \(n): \(g) after \(last)"); last = g }
                    if raise <= -1 && n > 0 { expect(g == 0, "\(base) \(raise) \(n): a cut of it all leaves nothing, not \(g)") }
                }
            }
        }
    }
}

extension RaiseChecks: CheckList {
    static var checks: [Check] {
        [
            ("recordsOnlyAfterTheStatements", { RaiseChecks().recordsOnlyAfterTheStatements() }),
            ("forecastFromTheRaise", { RaiseChecks().forecastFromTheRaise() }),
            ("statementsTakeOver", { try RaiseChecks().statementsTakeOver() }),
            ("grossSetKeepsRaises", { RaiseChecks().grossSetKeepsRaises() }),
            ("sameGrossTakesOver", { try RaiseChecks().sameGrossTakesOver() }),
            ("statementStepsDontHoldRaises", { try RaiseChecks().statementStepsDontHoldRaises() }),
            ("needsASalary", { RaiseChecks().needsASalary() }),
            ("firstStatementReplacesTheGrossSet", { try RaiseChecks().firstStatementReplacesTheGrossSet() }),
            ("notWhereABonusWas", { try RaiseChecks().notWhereABonusWas() }),
            ("bonusAfterARaise", { try RaiseChecks().bonusAfterARaise() }),
            ("statementStepUnderARaise", { try RaiseChecks().statementStepUnderARaise() }),
            ("replacedRaiseIsSaid", { try RaiseChecks().replacedRaiseIsSaid() }),
            ("onlyRecordedRaisesAreSaid", { try RaiseChecks().onlyRecordedRaisesAreSaid() }),
            ("hugeYearlyRaiseStops", { RaiseChecks().hugeYearlyRaiseStops() }),
            ("raisedStaysInRange", { RaiseChecks().raisedStaysInRange() }),
        ]
    }
}
