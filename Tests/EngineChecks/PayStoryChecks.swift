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
            let area = s.taxSteps.reduce(0) { $0 + $1.rate * ($1.to - $1.from) }
            expect(abs(area - year) < 0.02, "\(day): the steps as drawn hold \(area) of \(year)")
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
        expect(abs((steps.last?.rate ?? 0) - 0.305) < 0.0005, "the top dollars at 30.5¢: \(String(describing: steps.last))")
        expect(abs(s.notTaxedYear - 4_710) < 1, "about $4,700 a year isn't taxed: \(s.notTaxedYear)")
        expect(s.rrspTaxSaving == 4_950 || s.rrspTaxSaving == 4_949 || s.rrspTaxSaving == 4_951, "RRSP saves about $49.50: \(s.rrspTaxSaving)")
        expect(s.hundredMoreRRSPCosts >= 6_949 && s.hundredMoreRRSPCosts <= 6_951, "$100 more costs $69.50: \(s.hundredMoreRRSPCosts)")
        expect(s.finishes(.ei) == Day(2027, 9, 15) && s.finishes(.cpp) == Day(2027, 9, 29), "EI and CPP finish in September: \(String(describing: s.finishes(.ei))) \(String(describing: s.finishes(.cpp)))")
        expect(s.paying(.cpp2).map(\.pay.payDate) == [Day(2027, 10, 15), Day(2027, 10, 29), Day(2027, 11, 15)], "the second CPP amount: \(s.paying(.cpp2).map(\.pay.payDate))")
        expect(s.doneForTheYear?.pay.payDate == Day(2027, 11, 30) && s.steadyNet == 309_874,
               "all done from Nov 30, $3,098.74 a pay: \(String(describing: s.doneForTheYear?.pay.payDate)) \(String(describing: s.steadyNet))")
        expect(s.paying(.cpp2).reduce(0) { $0 + $1.pay.total(.cpp2) } == 42_800, "the second CPP amount in all: \(s.paying(.cpp2).map { $0.pay.total(.cpp2) })")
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
        // Enough pay that QPP reaches its maximum in the year, so a change names it.
        var s = PayStatement(payDate: Day(2026, 11, 30), items: [PayItem(name: "Salaire régulier", kind: .earning, amount: 400_000),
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
        expect(story.scheduled == Day(2027, 3, 15), "the story knows its scheduled day")
        // Its pension is QPP in what changed, as on its row.
        let labels = d.pays(of: d.payroll!, through: Day(2027, 12, 31)).filter { !$0.value.isStatement && $0.key.year == 2027 }.map(\.key)
            .compactMap { d.payStory(of: d.payroll!, scheduled: $0) }.flatMap { $0.changes.map(\.label) }
        expect(labels.contains { $0.contains("QPP") } && !labels.contains { $0.contains("CPP") }, "Quebec labels: \(Set(labels).sorted())")
    }

    /// A made-up job with no statements, paid twice a month from its salary steps.
    func plainJob(_ salary: [SalaryStep], raise: Double? = nil, starts: Day = Day(2026, 1, 1)) -> AppData {
        var d = Seed.blank(today: today)
        let rule = RecurringRule(name: "Prairie Tools", direction: .income, amount: .fixed(200_000),
                                 schedule: Schedule(.twiceMonthly(.day(15), .last), start: starts), accountID: d.accounts[0].id)
        d.rules.append(rule)
        var job = PayrollProfile(employer: "Prairie Tools", ruleID: rule.id, periodsPerYear: 24, salary: salary)
        job.yearlyRaise = raise
        d.addJob(job)
        return d
    }

    /// A bonus paid on a day of its own counts in the year's pays and totals; the pay after it is still told against
    /// the regular pay before.
    func bonusInTheYear() throws {
        let o = OneTimePayChecks()
        var d = try o.filed()
        for day in [Day(2026, 11, 13), Day(2026, 11, 30)] { try o.file(o.pay(day, [("Regular", 300_000)], tax: 60_000), in: &d) }
        try o.file(o.pay(Day(2026, 12, 11), [("Bonus", 1_000_000)], tax: 400_000, rrsp: 0, premiums: 0), in: &d)
        guard let s = story(d, paid: Day(2026, 12, 15)) else { return expect(false, "a story for Dec 15") }
        let all = d.allPays(of: d.payroll!, through: Day(2026, 12, 31)).filter { $0.pay.payDate.year == 2026 }.reduce(0) { $0 + $1.pay.gross }
        expect(s.year.contains { $0.pay.payDate == Day(2026, 12, 11) && $0.pay.gross == 1_000_000 } && s.yearTotals.gross == all,
               "the year's gross \(Money.format(s.yearTotals.gross)), all pays \(Money.format(all))")
        expect(s.previous?.payDate == Day(2026, 11, 30), "told against Nov 30: \(String(describing: s.previous?.payDate))")
    }

    /// A raise is named only when both pays are just the salary: with a bonus on the pay before, the difference isn't the raise.
    func raiseOnlyWhenItsAllTheRaise() throws {
        let o = OneTimePayChecks()
        for bonus in [Cents(0), 10_000] {
            var d = try o.filed()
            d.payroll!.yearlyRaise = 0.1
            d.payroll!.raiseMonth = 12
            try o.file(o.pay(Day(2026, 11, 13), [("Regular", 300_000)], tax: 60_000), in: &d)
            try o.file(o.pay(Day(2026, 11, 30), [("Regular", 300_000)] + (bonus > 0 ? [("Bonus", bonus)] : []), tax: 60_000), in: &d)
            guard let s = story(d, paid: Day(2026, 12, 15)) else { expect(false, "a story for Dec 15"); continue }
            let gross = s.working.pay.gross - (s.previous?.gross ?? 0)
            let want = bonus == 0 ? "Your 10% raise" : "More pay"
            expect(s.changes.contains { $0.label == want && $0.amount == gross }, "bonus \(bonus): \(s.changes)")
        }
    }

    /// A January with more CPP and EI isn't a restart when neither stopped in December; a raise below the maximums.
    func januaryWithoutAReset() {
        let d = plainJob([SalaryStep(from: Day(2026, 1, 1), gross: 200_000)], raise: 0.05)
        let labels = story(d, paid: Day(2027, 1, 15))?.changes.map(\.label) ?? []
        expect(labels.contains("Your 5% raise") && labels.contains("CPP") && labels.contains("EI") && !labels.contains { $0.contains("again") },
               "\(labels)")
    }

    /// A few pays too small for CPP aren't the end of it when pays later in the year take some again.
    func aPauseIsntDone() {
        let d = plainJob([SalaryStep(from: Day(2027, 1, 1), gross: 400_000), SalaryStep(from: Day(2027, 3, 1), gross: 10_000),
                          SalaryStep(from: Day(2027, 5, 1), gross: 400_000)])
        let before = story(d, paid: Day(2027, 2, 26))?.changes.map(\.label) ?? []
        let during = story(d, paid: Day(2027, 3, 15))
        expect(during?.working.pay.total(.cpp) == 0, "no CPP on $100: \(String(describing: during?.working.pay.total(.cpp)))")
        let labels = during?.changes.map(\.label) ?? []
        expect(!before.contains { $0.contains("finishes") } && labels.contains("CPP") && !labels.contains { $0.contains("done") },
               "Feb: \(before); Mar 15: \(labels)")
        expect(during?.finishes(.cpp).map { $0 > Day(2027, 5, 1) } ?? true, "CPP finishes only after May: \(String(describing: during?.finishes(.cpp)))")
    }

    /// A job that starts later gets its raises from when it starts, so the January raise is named as the forecast has it.
    func raiseForALaterStart() {
        let d = plainJob([SalaryStep(from: Day(2026, 12, 1), gross: 400_000)], raise: 0.03, starts: Day(2027, 3, 1))
        let jan = d.pays(of: d.payroll!, through: Day(2028, 1, 31)).filter { !$0.value.isStatement && $0.value.pay.payDate.year == 2028 }.map(\.key).min()
        let labels = jan.flatMap { d.payStory(of: d.payroll!, scheduled: $0) }?.changes.map(\.label) ?? []
        expect(labels.contains("Your 3% raise"), "\(labels)")
    }

    /// When the second CPP amount starts on the pay that finishes the first, the next pay says it goes on, not that it starts.
    func secondAmountGoesOn() {
        var seen = 0
        for gross in stride(from: Cents(380_000), through: 420_000, by: 5_000) {
            let d = plainJob([SalaryStep(from: Day(2027, 1, 1), gross: gross)])
            let p = d.payroll!
            let days = d.pays(of: p, through: Day(2027, 12, 31)).filter { !$0.value.isStatement && $0.key.year == 2027 }.map(\.key)
            for day in days {
                guard let s = d.payStory(of: p, scheduled: day), let a = s.previous, a.total(.cpp) > 0, a.total(.cpp2) > 0, s.working.pay.total(.cpp) == 0
                else { continue }
                seen += 1
                expect(s.changes.allSatisfy { !$0.label.contains("starts") }, "\(Money.format(gross)) on \(day): \(s.changes.map(\.label))")
            }
        }
        expect(seen > 0, "a salary where both amounts come off the same pay")
    }

    /// The tax under the steps between two amounts of taxable income: what the chart shades.
    func area(_ steps: [PayStory.TaxStep], _ a: Double, _ b: Double) -> Double {
        steps.reduce(0) { $0 + $1.rate * max(0, min(b, $1.to) - max(a, $1.from)) }
    }

    /// More RRSP or a raise, as the chart's slider shows it: the tax it saves or takes is the area the chart shades,
    /// $100 more RRSP a pay costs what the stub says, and a raise below the maximums pays CPP and EI on it.
    func whatIf() {
        let d = Demo.make(today: today)
        guard let s = story(d, paid: Day(2027, 1, 15)) else { return expect(false, "a story for Jan 15") }
        let t = s.working.statutory.taxable
        expect(s.whatIfRange == 20_000, "the slider goes $20,000 either way: \(s.whatIfRange)")
        expect(s.stepsAbove.first?.from == t && s.stepsAbove.last?.to == t + 20_000
               && zip(s.stepsAbove, s.stepsAbove.dropFirst()).allSatisfy { $0.to == $1.from }, "steps above: \(s.stepsAbove)")
        let none = s.whatIf(0)
        expect(none.change == 0 && none.tax == 0 && none.cppAndEI == 0 && none.net == 0, "no change, nothing")
        let hundred = s.whatIf(-2_400)
        expect(abs(hundred.net / 24 - Double(s.hundredMoreRRSPCosts) / 100) < 0.05,
               "$100 more a pay: \(hundred.net / 24) a pay, the stub says \(s.hundredMoreRRSPCosts)")
        // A step is drawn at its average rate, so part of one holds the tax within cents, not to the cent.
        let rrsp = s.whatIf(-5_000)
        expect(abs(-rrsp.tax - area(s.taxSteps, t - 5_000, t)) < 0.5 && rrsp.net == 5_000 + rrsp.tax,
               "$5,000 more RRSP: saves \(-rrsp.tax), shaded \(area(s.taxSteps, t - 5_000, t))")
        let raise = s.whatIf(5_000)
        expect(raise.cppAndEI == 0 && abs(raise.tax - area(s.stepsAbove, t, t + 5_000)) < 0.5
               && abs(raise.net - (5_000 - raise.tax - raise.rrsp)) < 1e-9,
               "a $5,000 raise past the maximums: \(raise)")
        // The demo job puts 4% in its RRSP, matched 4%: a raise puts 4% more in, which isn't taxed, and the match comes in
        // and goes out again.
        let withoutRRSP = PayrollTables.withholding(on: s.working.pay.payDate, s.working.employment)
            .annualTax(taxable: t + 5_000, cppBase: s.working.statutory.cppCredit, ei: s.working.statutory.eiCredit, employment: t + 5_000)
        let base = s.working.statutory.federal + s.working.statutory.provincial
        expect(abs(raise.rrsp - 200) < 0.01 && abs(raise.matched - 200) < 0.01
               && raise.tax < withoutRRSP.federal + withoutRRSP.provincial - base - 1,
               "a $5,000 raise puts $200 more in the RRSP, and $200 matched: \(raise)")
        expect(s.whatIf(-1e9).change == -t, "no more RRSP than the taxable year")

        let small = plainJob([SalaryStep(from: Day(2026, 1, 1), gross: 200_000)])
        guard let m = story(small, paid: Day(2027, 1, 15)) else { return expect(false, "a story for a $48,000 job") }
        let r = m.whatIf(1_000)
        expect(abs(r.cppAndEI - 73.9) < 0.01 && abs(r.net - (1_000 - r.tax - r.cppAndEI)) < 1e-9 && r.tax > 0,
               "a $1,000 raise on $48,000: \(r)")
        // Below the maximums a raise also raises the credits and takes off enhanced CPP: the shading says so too.
        let mt = m.working.statutory.taxable
        expect(abs(r.tax - area(m.stepsAbove, mt, mt + 1_000)) < 0.5,
               "a $1,000 raise on $48,000 shades its tax: \(r.tax), shaded \(area(m.stepsAbove, mt, mt + 1_000))")
    }

    /// The slider's more-RRSP end is the RRSP room left for the pay's year after its contributions, forecast pays
    /// included; none once that's used up; no more than the taxable year; and the round range without a limit.
    func rrspRoom() {
        var d = Demo.make(today: today)
        guard let s = story(d, paid: Day(2027, 1, 15)) else { return expect(false, "a story for Jan 15") }
        expect(s.rrspRoomLeft == nil && s.moreRRSPRange == s.whatIfRange, "no limit for 2027: \(String(describing: s.rrspRoomLeft)), \(s.moreRRSPRange)")

        let used = d.contributionRoom(year: 2027).rrspUsed
        expect(used > 0, "the year's payroll RRSP counts against the room: \(used)")
        func with(_ room: Cents) -> PayStory? {
            d.payroll!.rrspRoom = room; d.payroll!.rrspRoomYear = 2027
            return story(d, paid: Day(2027, 1, 15))
        }
        guard let roomy = with(used + 3_000_037) else { return expect(false, "a story with room") }
        expect(roomy.rrspRoomLeft == 30_000 && roomy.moreRRSPRange == 30_000, "$30,000.37 left, to the dollar: \(roomy.moreRRSPRange)")
        expect(roomy.inRange(-1e9) == -30_000 && roomy.inRange(1e9) == roomy.whatIfRange && roomy.inRange(-1_234) == -1_234,
               "the slider stops at the room and the raise range")
        expect(roomy.whatIf(-30_000).change == -30_000, "past the old $20,000 end")

        expect(roomy.slid(-30_000) == -30_000 && roomy.slid(-29_800) == -30_000 && roomy.slid(-1_234) == -1_000
               && roomy.slid(roomy.whatIfRange) == roomy.whatIfRange && roomy.slid(1e9) == roomy.whatIfRange,
               "$500 steps inside, each end exactly")
        // Room that isn't a whole step: the end is still where the slider stops.
        for (room, end, inside) in [(Cents(2_500), -25.0, 0.0), (12_300, -123, -100), (987_654, -9_876, -8_900)] {
            guard let odd = with(used + room) else { return expect(false, "a story with \(room) cents of room") }
            expect(odd.moreRRSPRange == -end && odd.slid(end) == end && odd.slid(end - 1) == end && odd.slid(end * 0.9) == inside,
                   "\(-end) of room: the end \(odd.slid(end)), inside \(odd.slid(end * 0.9))")
        }

        guard let over = with(used - 50_000) else { return expect(false, "a story past the room") }
        expect(over.rrspRoomLeft == -500 && over.moreRRSPRange == 0 && over.inRange(-2_000) == 0 && over.inRange(2_000) == 2_000,
               "$500 past the room: no more RRSP, a raise still slides")
        guard let none = with(used) else { return expect(false, "a story with the room used") }
        expect(none.rrspRoomLeft == 0 && none.moreRRSPRange == 0, "room used to the cent")

        guard let big = with(1_000_000_000) else { return expect(false, "a story with a big room") }
        let t = big.working.statutory.taxable.rounded(.down)
        expect(big.moreRRSPRange == t && big.whatIf(big.inRange(-1e9)).change == -t, "no more than the taxable year: \(big.moreRRSPRange), \(t)")

        d.payroll!.rrspRoomYear = 2026
        guard let other = story(d, paid: Day(2027, 1, 15)) else { return expect(false, "a story with last year's limit") }
        expect(other.rrspRoomLeft == nil && other.moreRRSPRange == other.whatIfRange, "2026's limit isn't 2027's")
    }
}

extension PayStoryChecks: CheckList {
    static var checks: [Check] {
        [
            ("addsUp", { PayStoryChecks().addsUp() }),
            ("firstPayOfTheYear", { PayStoryChecks().firstPayOfTheYear() }),
            ("finishingPays", { PayStoryChecks().finishingPays() }),
            ("quebecHasNoSteps", { PayStoryChecks().quebecHasNoSteps() }),
            ("bonusInTheYear", { try PayStoryChecks().bonusInTheYear() }),
            ("raiseOnlyWhenItsAllTheRaise", { try PayStoryChecks().raiseOnlyWhenItsAllTheRaise() }),
            ("januaryWithoutAReset", { PayStoryChecks().januaryWithoutAReset() }),
            ("aPauseIsntDone", { PayStoryChecks().aPauseIsntDone() }),
            ("raiseForALaterStart", { PayStoryChecks().raiseForALaterStart() }),
            ("secondAmountGoesOn", { PayStoryChecks().secondAmountGoesOn() }),
            ("whatIf", { PayStoryChecks().whatIf() }),
            ("rrspRoom", { PayStoryChecks().rrspRoom() }),
        ]
    }
}
