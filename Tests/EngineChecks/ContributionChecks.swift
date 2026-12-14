import Foundation
import FinanceCore

/// "Show the math" for CPP, CPP2 and EI: each sum true to the cent, the year against its maximum, and the pays that
/// don't follow the usual sum. Made-up figures: the demo household and a job built here.
struct ContributionChecks {
    let p = PayStoryChecks()

    /// The first pay of 2027: the whole sums, CPP's two parts, nothing paid yet, and when each maximum is reached.
    func firstPayOfTheYear() {
        let d = Demo.make(today: p.today)
        guard let s = p.story(d, paid: Day(2027, 1, 15)), let cpp = s.contribution(.cpp), let ei = s.contribution(.ei),
              let cpp2 = s.contribution(.cpp2) else { return expect(false, "Jan 15's CPP, CPP2 and EI") }
        expect(cpp.how == .sum && PayrollEngine.c((cpp.base - cpp.less) * cpp.rate) == cpp.amount && cpp.amount == s.working.pay.total(.cpp),
               "CPP: (\(cpp.base) − \(cpp.less)) × \(cpp.rate) = \(cpp.amount)")
        expect(cpp.parts.count == 2 && cpp.parts.reduce(0) { $0 + $1.amount } == cpp.amount && cpp.parts[1].enhanced
               && abs(cpp.parts.reduce(0) { $0 + $1.rate } - cpp.rate) < 1e-12, "CPP's parts add up: \(cpp.parts)")
        expect(abs(cpp.yearExemption / Double(cpp.periods) - cpp.less) < 1e-9, "the part of each pay CPP skips: \(cpp.less)")
        expect(ei.how == .sum && PayrollEngine.c(ei.base * ei.rate) == ei.amount && ei.parts.isEmpty, "EI: \(ei.base) × \(ei.rate) = \(ei.amount)")
        expect(cpp.before == 0 && ei.before == 0, "nothing paid before the first pay of the year")
        expect(cpp.reachesMax == s.finishes(.cpp) && ei.reachesMax == s.finishes(.ei) && cpp.reachesMax != nil && ei.reachesMax != nil,
               "maximums reached: CPP \(String(describing: cpp.reachesMax)), EI \(String(describing: ei.reachesMax))")
        expect(cpp2.how == .nothing && cpp2.amount == 0 && cpp2.starts != nil && cpp2.starts! > Day(2027, 1, 15)
               && cpp2.floor < cpp2.ceiling, "CPP2 starts later: \(String(describing: cpp2.starts))")
    }

    /// The pay that reaches a maximum takes what was left; the pays after it take nothing, and say the maximum is paid.
    func reachingTheMaximum() {
        let d = Demo.make(today: p.today)
        guard let first = p.story(d, paid: Day(2027, 1, 15)), let day = first.contribution(.ei)?.reachesMax,
              let s = p.story(d, paid: day), let ei = s.contribution(.ei) else { return expect(false, "the pay that reaches EI's maximum") }
        expect(ei.how == .rest && ei.amount == PayrollEngine.c(ei.left) && PayrollEngine.c(ei.uncapped) > ei.amount
               && abs(ei.before + ei.left - ei.max) < 0.01, "\(day): only what was left, \(ei.left) of \(ei.max)")
        let after = first.year.first { $0.pay.payDate > day && !$0.isStatement }.flatMap { p.story(d, paid: $0.pay.payDate) }
        guard let done = after?.contribution(.ei) else { return expect(false, "a pay after EI's maximum") }
        expect(done.how == .done && done.amount == 0 && abs(done.before - done.max) < 0.01, "after it: \(done.how), \(done.before)")
        if let cppDay = first.contribution(.cpp)?.reachesMax, let c = p.story(d, paid: cppDay)?.contribution(.cpp) {
            expect(c.how == .rest && c.parts.reduce(0) { $0 + $1.amount } == c.amount, "\(cppDay): CPP's parts add up to what was left")
        } else { expect(false, "the pay that reaches CPP's maximum") }
    }

    /// The year before a pay, split between statements and forecasts, adds up to what payroll counts before it.
    func statementsAndForecasts() {
        let d = Demo.make(today: p.today)
        guard let s = p.story(d, paid: Day(2026, 12, 31)), let ei = s.contribution(.ei), let cpp = s.contribution(.cpp)
        else { return expect(false, "Dec 31, 2026's EI and CPP") }
        expect(ei.fromStatements > 0 && abs(ei.before - PayrollEngine.d(s.working.yearToDate.ei)) < 0.005
               && abs(cpp.before - PayrollEngine.d(s.working.yearToDate.cpp)) < 0.005,
               "before Dec 31: EI \(ei.fromStatements) on statements, \(ei.fromForecasts) forecast")
    }

    /// A statement's own year-to-date figures count for the year, not just its amounts: $2,000 of CPP on a statement
    /// that took $150 of it is $2,000 on statements, none forecast.
    func statementsYearToDate() throws {
        let o = OneTimePayChecks()
        var d = try o.filed()
        var nov = o.pay(Day(2026, 11, 13), [("Regular", 300_000)], tax: 60_000)
        nov.items += [PayItem(name: "CPP", kind: .cpp, amount: 15_000, yearToDate: 200_000),
                      PayItem(name: "EI", kind: .ei, amount: 4_900, yearToDate: 60_000)]
        nov.net -= 19_900
        try o.file(nov, in: &d)
        guard let s = p.story(d, paid: Day(2026, 11, 30)), let cpp = s.contribution(.cpp), let ei = s.contribution(.ei)
        else { return expect(false, "Nov 30's CPP and EI") }
        expect(cpp.fromStatements == 2_000 && cpp.fromForecasts == 0 && ei.fromStatements == 600,
               "the statement's year to date: CPP \(cpp.fromStatements) + \(cpp.fromForecasts), EI \(ei.fromStatements)")
        expect(cpp.yearTotal >= 2_000 + PayrollEngine.d(cpp.amount), "the year counts from the statement's figure: \(cpp.yearTotal)")
    }

    /// A statement without a year-to-date figure counts its own amount as on statements, and nothing forecast with it.
    func statementWithoutYearToDate() throws {
        let o = OneTimePayChecks()
        var d = try o.filed()
        var nov = o.pay(Day(2026, 11, 13), [("Regular", 300_000)], tax: 60_000)
        nov.items += [PayItem(name: "CPP", kind: .cpp, amount: 15_000), PayItem(name: "EI", kind: .ei, amount: 4_900)]
        nov.net -= 19_900
        try o.file(nov, in: &d)
        guard let s = p.story(d, paid: Day(2026, 11, 30)), let cpp = s.contribution(.cpp) else { return expect(false, "Nov 30's CPP") }
        expect(cpp.fromStatements == 150 && abs(cpp.before - PayrollEngine.d(s.working.yearToDate.cpp)) < 0.005,
               "on statements \(cpp.fromStatements), forecast \(cpp.fromForecasts)")
    }

    /// Before CPP2 starts, "Show the math" has its line at nothing, after CPP's, so its box can say when it starts.
    func cpp2LineBeforeItStarts() {
        let d = Demo.make(today: p.today)
        guard let s = p.story(d, paid: Day(2027, 1, 15)) else { return expect(false, "Jan 15's story") }
        let kinds = s.mathLines.map(\.kind)
        expect(!s.working.lines.contains { $0.kind == .cpp2 } && kinds.firstIndex(of: .cpp2) == kinds.firstIndex(of: .cpp).map { $0 + 1 }
               && s.mathLines.first { $0.kind == .cpp2 }?.amount == 0, "a CPP2 line after CPP's: \(kinds)")
    }

    /// Pay under the part of each pay CPP skips takes no CPP, and says why.
    func underTheExemption() {
        let d = p.plainJob([SalaryStep(from: Day(2026, 1, 1), gross: 12_000)])
        guard let s = p.story(d, paid: Day(2027, 1, 15)), let cpp = s.contribution(.cpp) else { return expect(false, "a $120 pay's CPP") }
        expect(cpp.how == .nothing && cpp.amount == 0 && cpp.base < cpp.less, "$120 a pay: \(cpp.how), under \(cpp.less)")
        expect(s.contribution(.qpip) == nil && s.contribution(.incomeTax) == nil, "only CPP, CPP2 and EI")
    }
}

extension ContributionChecks: CheckList {
    static var checks: [Check] {
        [
            ("firstPayOfTheYear", { ContributionChecks().firstPayOfTheYear() }),
            ("reachingTheMaximum", { ContributionChecks().reachingTheMaximum() }),
            ("statementsAndForecasts", { ContributionChecks().statementsAndForecasts() }),
            ("underTheExemption", { ContributionChecks().underTheExemption() }),
            ("statementsYearToDate", { try ContributionChecks().statementsYearToDate() }),
            ("statementWithoutYearToDate", { try ContributionChecks().statementWithoutYearToDate() }),
            ("cpp2LineBeforeItStarts", { ContributionChecks().cpp2LineBeforeItStarts() }),
        ]
    }
}
