import Foundation
import FinanceCore

/// The plain projected pay stub: what changed from the pay before, where each dollar goes, the year's tax as steps and
/// the rest of the year's pays. Its parts have to add up to the pay to the cent. Made-up figures throughout (the demo
/// household, and jobs built here).
struct PayStoryChecks {
    let today = Day(2026, 12, 5)

    func story(_ d: AppData, paid: Day) -> PayStory? {
        let p = d.payroll!
        guard let day = d.pays(of: p, through: paid.adding(days: 10)).first(where: { !$0.value.isStatement && $0.value.pay.payDate == paid })?.key
        else { return nil }
        return d.payStory(of: p, scheduled: day)
    }

    /// Every coming pay: the changes add up to the change in net, the dollars to $100, the tax steps to the year's tax.
    func addsUp() {
        let d = Demo.make(today: today)
        let p = d.payroll!
        let days = d.pays(of: p, through: Day(2027, 12, 31)).filter { !$0.value.isStatement }.map(\.key)
        expect(days.count >= 20, "a year of forecast pays: \(days.count)")
        for day in days {
            guard let s = d.payStory(of: p, scheduled: day), let before = s.previous else { expect(false, "a story for \(day)"); continue }
            let pay = s.working.pay
            expect(s.changes.reduce(0) { $0 + $1.amount } == pay.net - before.net, "\(day): changes \(s.changes) add to \(pay.net - before.net)")
            expect(s.changes.allSatisfy { $0.amount != 0 }, "no change of nothing on \(day)")
            expect(s.perHundred.reduce(0, +) == 10_000, "\(day): \(s.perHundred) of every $100")
            let year = s.working.statutory.federal + s.working.statutory.provincial
            expect(abs(s.taxSteps.reduce(0) { $0 + $1.tax } - year) < 0.02, "\(day): steps \(s.taxSteps.reduce(0) { $0 + $1.tax }) for \(year)")
            expect(zip(s.taxSteps, s.taxSteps.dropFirst()).allSatisfy { $0.to == $1.from && $0.rate != $1.rate }, "\(day): steps meet, each its own rate")
            expect(s.taxSteps.first?.from == 0 && s.taxSteps.last?.to == s.working.statutory.taxable, "\(day): steps cover the taxable year")
            expect(s.year.contains { $0.scheduled == day } && s.year.allSatisfy { $0.pay.payDate.year == pay.payDate.year }, "\(day): the year's pays")
        }
    }

    /// The first pay of 2027 in the demo, as the mockup tells it: CPP and EI start again, the raise, and its tax and
    /// RRSP; the year's tax with nothing on its first $23,057; the RRSP's effect on tax; CPP2 for this salary.
    func firstPayOfTheYear() {
        let d = Demo.make(today: today)
        guard let s = story(d, paid: Day(2027, 1, 15)) else { return expect(false, "a story for Jan 15") }
        expect(s.previous?.payDate == Day(2026, 12, 31) && s.previousIsEstimate, "the pay before: \(String(describing: s.previous?.payDate))")
        let labels = s.changes.map(\.label)
        expect(labels.first == "CPP and EI start again each January" && labels.contains("Your 2.5% raise") && labels.contains("Income tax and RRSP"),
               "\(s.changes)")
        expect(s.basedOn == Day(2026, 11, 30), "from the newest statement: \(String(describing: s.basedOn))")
        let steps = s.taxSteps
        expect(steps.first?.rate == 0 && abs((steps.first?.to ?? 0) - 23_057) < 2, "no tax on the first $23,057: \(String(describing: steps.first))")
        expect(steps.last?.rate == 0.305, "the top dollars at 30.5¢: \(String(describing: steps.last))")
        expect(abs(s.notTaxedYear - 4_710) < 1, "about $4,700 a year isn't taxed: \(s.notTaxedYear)")
        expect(s.rrspTaxSaving == 4_950 || s.rrspTaxSaving == 4_949 || s.rrspTaxSaving == 4_951, "RRSP saves about $49.50: \(s.rrspTaxSaving)")
        expect(s.hundredMoreRRSPCosts >= 6_949 && s.hundredMoreRRSPCosts <= 6_951, "$100 more costs $69.50: \(s.hundredMoreRRSPCosts)")
        expect(s.finishes(.ei) == Day(2027, 9, 15) && s.finishes(.cpp) == Day(2027, 9, 29), "EI and CPP finish in September: \(String(describing: s.finishes(.ei))) \(String(describing: s.finishes(.cpp)))")
        expect(s.paying(.cpp2).map(\.pay.payDate) == [Day(2027, 10, 15), Day(2027, 10, 29), Day(2027, 11, 15)], "the second CPP amount: \(s.paying(.cpp2).map(\.pay.payDate))")
        expect(s.doneForTheYear?.pay.payDate == Day(2027, 11, 30), "all done from Nov 30: \(String(describing: s.doneForTheYear?.pay.payDate))")
        expect(s.nextYear?.pay.payDate.year == 2028, "the first pay of 2028")
        expect(s.perHundred == [6_920, 400, 1_810, 750, 120], "\(s.perHundred)")
    }

    /// Pays later in the year say what finishes, in plain words.
    func finishingPays() {
        let d = Demo.make(today: today)
        let labels = { (day: Day) in self.story(d, paid: day)?.changes.map(\.label) ?? [] }
        expect(labels(Day(2027, 9, 15)).contains("EI finishes this pay"), "\(labels(Day(2027, 9, 15)))")
        expect(labels(Day(2027, 9, 29)).contains("EI done for the year") && labels(Day(2027, 9, 29)).contains("CPP finishes this pay"), "\(labels(Day(2027, 9, 29)))")
        expect(labels(Day(2027, 10, 15)).contains("CPP done; a second, smaller CPP amount starts"), "\(labels(Day(2027, 10, 15)))")
        expect(labels(Day(2027, 11, 30)).contains("The second CPP amount is done"), "\(labels(Day(2027, 11, 30)))")
        expect(labels(Day(2027, 12, 15)).isEmpty, "nothing changes between two like pays: \(labels(Day(2027, 12, 15)))")
    }

    /// A Quebec employer's pay is withheld with Alberta's rules for now: no tax steps that would claim otherwise.
    func quebecHasNoSteps() {
        var d = Seed.blank(today: today)
        d.settings.home = .ontario
        let rule = RecurringRule(name: "Atelier Nord", direction: .income, amount: .fixed(200_000),
                                 schedule: Schedule(.twiceMonthly(.day(15), .last), start: Day(2026, 1, 1)), accountID: d.accounts[0].id)
        d.rules.append(rule)
        var s = PayStatement(payDate: Day(2026, 11, 30), items: [PayItem(name: "Salaire régulier", kind: .earning, amount: 300_000),
                                                                 PayItem(name: "Impôt fédéral", kind: .incomeTax, amount: 31_000),
                                                                 PayItem(name: "RRQ", kind: .cpp, amount: 18_000),
                                                                 PayItem(name: "AE", kind: .ei, amount: 3_930),
                                                                 PayItem(name: "RQAP", kind: .qpip, amount: 1_290)], net: 0)
        s.net = s.computedNet
        var job = PayrollProfile(employer: "Atelier Nord", ruleID: rule.id, periodsPerYear: 24, statements: [s])
        job.learn()
        d.addJob(job)
        guard let story = d.payStory(of: d.payroll!, scheduled: Day(2027, 3, 15)) else { return expect(false, "a story") }
        expect(story.taxSteps.isEmpty && story.working.employment == .quebec, "no steps for a Quebec employer")
    }
}
