import Foundation
import FinanceCore

/// An automatic retirement plan: one spending figure in phases, and money moved by three rules.
struct AutoPlanChecks {
    let today = Day(2026, 12, 5)

    /// A small household with round numbers and no growth or inflation, so every amount can be checked by hand.
    /// Born Jan 1, 1970; the plan takes over on the 60th birthday, Jan 1, 2030.
    func household(monthly: Cents = 200_000, rrsp inRRSP: Cents = 70_000_000) -> (data: AppData, chq: UUID, savings: UUID, rrsp: UUID, tfsa: UUID) {
        var d = Seed.blank(today: today)
        let chq = d.accounts[0].id
        d.accounts[0].balance = 500_000
        d.accounts[0].balanceDate = today
        func add(_ name: String, _ kind: AccountKind, _ balance: Cents, _ reg: Registration? = nil) -> UUID {
            var a = Account(name: name, kind: kind, balance: balance, balanceDate: today)
            a.registration = reg
            a.interestRate = 0
            d.accounts.append(a)
            return a.id
        }
        let savings = add("Savings", .savings, 5_000_000)
        let rrsp = add("RRSP", .investment, inRRSP, .rrsp)
        let tfsa = add("TFSA", .investment, 3_000_000, .tfsa)
        func monthly_(_ start: Day, _ end: Day? = nil) -> Schedule { Schedule(.monthly(.day(10)), start: start, end: end.map { .on($0) } ?? .never) }
        d.rules.append(RecurringRule(name: "Salary", direction: .income, amount: .fixed(300_000), schedule: monthly_(today, Day(2029, 12, 31)), accountID: chq))
        d.rules.append(RecurringRule(name: "Groceries", direction: .expense, amount: .fixed(100_000), schedule: monthly_(today), accountID: chq))
        d.rules.append(RecurringRule(name: "Gym", direction: .expense, amount: .fixed(5_000), schedule: monthly_(Day(2031, 1, 1)), accountID: chq))
        d.rules.append(RecurringRule(name: "Car lease", direction: .expense, amount: .fixed(30_000), schedule: monthly_(today, Day(2032, 12, 31)), accountID: chq))
        d.rules.append(RecurringRule(name: "Save", direction: .transfer, amount: .fixed(20_000), schedule: monthly_(today), accountID: chq, toAccountID: savings))
        var plan = RetirementPlan(birth: Day(1970, 1, 1), retireAge: 60, lifeExpectancy: 90, cppAt65: 0, cppStartAge: 70, oasStartAge: 70, yearsInCanada: 0)
        plan.inflation = 0
        plan.spending = [SpendingPhase(name: "Active years", monthly: monthly), SpendingPhase(name: "Later years", fromAge: 70, monthly: monthly * 3 / 4)]
        plan.moves = AutoMoves(cushion: 300_000, extraInto: savings)
        d.retirement = plan
        return (d, chq, savings, rrsp, tfsa)
    }

    func run(_ d: AppData, _ s: RateScenario = .expected) -> (plan: RetirementPlan, p: Projection, f: RetirementForecast) {
        let plan = d.resolvedRetirement!
        let p = ProjectionEngine.project(d, today: today, months: d.retirementProjectionMonths(plan, today: today), scenario: s)
        return (plan, p, d.retirementForecast(plan, today: today, projection: p, scenario: s))
    }

    /// Spend too much and there's one failure: the everyday account overdrawn with nothing left anywhere.
    func runsOut() {
        var (d, chq, savings, rrsp, tfsa) = household(monthly: 900_000)
        let (plan, p, f) = run(d)
        guard let out = f.runsOut, let at = f.runsOutAt else { expect(false, "runs out"); return }
        expect(at > 60 && at < 90 && plan.age(on: out) == at, "at \(at)")
        expect(out == p.shortfalls.first, "the first day it's short")
        let i = today.days(until: out)
        expect(p.daily[chq]![i].balance < 0 && p.daily[chq]![i - 1].balance >= 0, "overdrawn that day, not before")
        for id in [savings, rrsp, tfsa] { expect((p.balance(id, on: out) ?? 1) == 0, "everything else is empty by then") }
        let draws = p.items.filter { $0.id.hasPrefix("retire|draw|") }
        expect(draws.contains { $0.accountID == tfsa } && draws.filter { $0.accountID == tfsa }.allSatisfy { p.balance(rrsp, on: $0.date) == 0 && p.balance(savings, on: $0.date) == 0 },
               "the TFSA only once the others are empty")
        expect(f.backAt == nil && f.accountsEmpty == nil && f.cashBelowZero == nil, "the one warning")
        expect(f.leftAtEnd < 0)
        // Money coming in later brings it back, once it's paid off what was overdrawn.
        d.retirement?.pensions = [RetirementIncome(name: "Inheritance, paid over time", annual: 300_000_000, fromAge: 85, taxable: false)]
        let g = run(d).f
        expect(g.runsOutAt == at && (g.backAt == 85 || g.backAt == 86), "back at 85: \(String(describing: g.backAt))")
    }

    /// A RRIF, LIF or FHSA is drawn on like an RRSP: tax held back, and all of it income (pension income from 65 for a
    /// RRIF or LIF, not an FHSA). A LIRA is locked in, so it's left alone.
    func registeredAccounts() {
        func with(_ reg: Registration, monthly: Cents = 200_000) -> (rrsp: UUID, tfsa: UUID, plan: RetirementPlan, p: Projection, f: RetirementForecast) {
            var (d, _, _, rrsp, tfsa) = household(monthly: monthly)
            d.accounts[d.accounts.firstIndex { $0.id == rrsp }!].registration = reg
            let (plan, p, f) = run(d)
            return (rrsp, tfsa, plan, p, f)
        }
        var tax66: [Registration: Cents] = [:]
        for reg in [Registration.rrsp, .rrif, .lif, .fhsa] {
            // $5,000 a month, so there's tax to compare at 66.
            let (id, _, _, p, f) = with(reg, monthly: 500_000)
            let draws = p.items.filter { $0.id.hasPrefix("retire|draw|") && $0.accountID == id }
            let held = p.items.filter { $0.id.hasPrefix("retire|held|") && $0.accountID == id }
            // A RRIF's and LIF's minimum has none held back, and comes out from next year.
            let each = [.rrif, .lif].contains(reg) ? held.count < draws.count : held.count == draws.count
            expect(!draws.isEmpty && !held.isEmpty && each, "\(reg.label): drawn on, with tax held back on what's above any minimum")
            tax66[reg] = f.years.first { $0.age == 66 }?.tax
        }
        expect((tax66[.rrsp] ?? 0) > 0, "tax at 66: \(tax66)")
        // With more in it, so a LIF's yearly maximum doesn't hold it back: the same income and pension credit as a RRIF.
        let taxes = [Registration.rrif, .lif].map { reg -> [Cents] in
            var (d, _, _, rrsp, _) = household(monthly: 350_000, rrsp: 150_000_000)
            d.accounts[d.accounts.firstIndex { $0.id == rrsp }!].registration = reg
            return run(d).f.years.map(\.tax)
        }
        expect(taxes[0].contains { $0 > 0 } && taxes[0] == taxes[1], "a LIF's withdrawals are pension income like a RRIF's")
        expect((tax66[.fhsa] ?? 0) > (tax66[.rrsp] ?? 0), "an FHSA's withdrawals aren't pension income: \(tax66)")

        let (lira, tfsa, plan, p, _) = with(.lira)
        expect(!p.items.contains { $0.id.hasPrefix("retire|draw|") && $0.accountID == lira } && p.balance(lira, on: p.through) == 70_000_000,
               "nothing comes out of a LIRA")
        expect(p.items.contains { $0.id.hasPrefix("retire|draw|") && $0.accountID == tfsa }, "the TFSA is reached instead")
        var d = household().data
        d.accounts[d.accounts.firstIndex { $0.name == "RRSP" }!].registration = .lira
        expect(!d.moveCandidates(plan).contains { $0.registration == .lira }, "not one to take from")

        expect(Registration.allCases.filter(\.taxedWithdrawals) == [.rrsp, .rrif, .fhsa, .lira, .lif])
        expect(Registration.allCases.filter(\.isPensionIncome) == [.rrsp, .rrif, .lif] && Registration.allCases.filter(\.isLockedIn) == [.lira])
        let types = ["SELF_DIRECTED_RRIF": Registration.rrif, "MANAGED_LIRA": .lira, "SELF_DIRECTED_LIF": .lif, "MANAGED_FHSA": .fhsa,
                     "SELF_DIRECTED_SPOUSAL_RRSP": .rrsp, "MANAGED_TFSA": .tfsa]
        for (type, reg) in types { expect(WSAccount(id: type, name: type, type: type).registration == reg, type) }
        expect(WSAccount(id: "n", name: "n", type: "SELF_DIRECTED_NON_REGISTERED").registration == nil)
    }

    /// Each year a minimum comes out of a RRIF or LIF (from next year) and an RRSP (from the year you turn 72): what's
    /// in it on January 1 times the CRA's factor for your age then, a twelfth a month on the plan's day, with no tax
    /// held back. Savings here are big enough that nothing else ever takes from the RRSP.
    func rrifMinimums() {
        let f = RetirementRules.rrifFactor
        expect(f(65) == 1.0 / 25 && f(70) == 0.05 && f(71) == 0.0528 && f(80) == 0.0682 && f(94) == 0.1879 && f(95) == 0.20 && f(101) == 0.20)
        func with(_ reg: Registration) -> (rrsp: UUID, p: Projection, f: RetirementForecast) {
            var (d, _, savings, rrsp, _) = household()
            d.accounts[d.accounts.firstIndex { $0.id == savings }!].balance = 1_000_000_000
            d.accounts[d.accounts.firstIndex { $0.id == rrsp }!].registration = reg
            let (_, p, f) = run(d)
            return (rrsp, p, f)
        }
        func minimums(_ p: Projection, _ id: UUID) -> [ProjectedItem] { p.items.filter { $0.id.hasPrefix("retire|draw|\(id)") } }
        func year(_ items: [ProjectedItem], _ y: Int) -> Cents { items.filter { $0.date.year == y }.reduce(0) { $0 - $1.amount } }

        // An RRSP becomes a RRIF by the end of the year you turn 71 (2041 here): the first minimum is in 2042, at 72.
        let (rrsp, p, fc) = with(.rrsp)
        let taken = minimums(p, rrsp)
        expect(taken.first?.date == Day(2042, 1, 1) && taken.allSatisfy { $0.id.hasSuffix("|minimum") && $0.date.day == 1 },
               "monthly from the year you turn 72: \(String(describing: taken.first?.date))")
        expect(taken.first?.amount == -315_000 && year(taken, 2042) == 3_780_000, "5.40% of $700,000 a year: \(year(taken, 2042))")
        expect(year(taken, 2043) == Cents((Double(70_000_000 - 3_780_000) * 0.0553).rounded()), "then 5.53% of what's left")
        expect((2042..<p.through.year).allSatisfy { y in taken.filter { $0.date.year == y }.count == 12 }, "every month")
        expect(!p.items.contains { $0.id.hasPrefix("retire|held|") }, "no tax held back on a minimum")
        let at72 = fc.years.first { $0.age == 72 }!
        expect(at72.taken[rrsp] == 3_780_000 && at72.tax > 0, "it's income that year: \(String(describing: at72.taken[rrsp])) \(at72.tax)")
        expect(fc.years.first { $0.age == 71 }!.taken[rrsp] == nil && fc.years.first { $0.age == 71 }!.tax == 0, "nothing the year before")

        // A RRIF or LIF has one from next year, whatever your age: 1/33 of it at 57.
        for reg in [Registration.rrif, .lif] {
            let (id, p, _) = with(reg)
            let taken = minimums(p, id)
            expect(taken.first?.date == Day(2027, 1, 1) && year(taken, 2027) == 2_121_212, "\(reg.label): \(year(taken, 2027))")
        }
        for reg in [Registration.tfsa, .fhsa, .lira] {
            let (id, p, _) = with(reg)
            expect(minimums(p, id).isEmpty, "\(reg.label): no minimum")
        }
    }

    /// The smallest RRSP withdrawal that leaves an amount after the bank's held back its tax.
    func grossUp() {
        for net in [1, 100, 12_345, 449_999, 450_000, 450_001, 1_000_000, 1_200_000, 1_200_001, 5_000_000] {
            let gross = RetirementDrawdown.grossFor(net: net)
            let left = gross - RetirementDrawdown.withholding(gross)
            expect(left >= net && left - net <= 2, "\(net): \(gross) leaves \(left)")
        }
        expect(RetirementDrawdown.grossFor(net: 450_000) == 500_000 && RetirementDrawdown.grossFor(net: 1_200_000) == 1_500_000, "at the top of each rate")
        expect(RetirementDrawdown.grossFor(net: 0) == 0)
    }

    /// The timeline's bars, and moving their ends.
    func timeline() {
        var d = Demo.make(today: today, oneForecast: false)
        var (plan, p, f) = run(d)
        var bars = d.retirementTimeline(plan, today: today, forecast: f, projection: p)
        func bar(_ name: String) -> TimelineBar? { bars.first { $0.name == name } }
        guard let job = bar("Prairie Ridge Engineering"), case .rule(let jobID) = job.kind else { expect(false, "the main job's a bar"); return }
        expect(job.isMainJob && job.income && job.to == Day(2049, 4, 30) && job.startAges == nil && job.endAges == 40...93, "\(job)")
        expect(job.monthly > 400_000 && job.monthly < 700_000, "take-home a month: \(job.monthly)")
        expect(bar("CPP")?.startAges == 60...70 && bar("Old Age Security")?.startAges == 65...70 && bar("CPP")?.to == nil)
        expect(bar("Home sold")?.isPoint == true && bar("Rent")?.from == bar("Home sold")?.from && bar("Rent")?.monthly == 380_000)
        expect(bar("Enmax")?.note == "Until the home's sold" && bar("Enmax")?.endAges == nil && bar("Mortgage")?.note == "Until it's paid off")
        expect(bar("Car loan payment")?.note == "Until it's paid off" && bar("Little Explorers Daycare")?.endAges != nil)
        expect(bar("Day-to-day spending") == nil && bar("Telus") == nil, "what's in the figure isn't a bar of its own")
        let living = bars.filter { $0.row == "living" }
        expect(living.map(\.name) == ["While you're working", "Active years", "Later years"], "\(living.map(\.name))")
        expect(living[0].to == Day(2049, 4, 30) && living[1].from == Day(2049, 5, 1) && living[1].to == Day(2062, 4, 13) && living[2].to == nil)
        expect(living[1].startAges == nil && living[2].startAges == 63...92, "the first phase follows work; the next can move: \(String(describing: living[2].startAges))")
        expect(bars.firstIndex { !$0.income }! > bars.lastIndex { $0.income }!, "income first")

        // Stop work at 60: the day before that birthday, and what stopped the same day goes with it.
        let moved = d.moveTimeline(.rule(jobID), .end, toAge: 60, today: today)
        expect(d.lastDayOfWork == Day(2047, 4, 13), "last day: \(String(describing: d.lastDayOfWork))")
        expect(moved.contains("Bow Valley Health") && moved.contains("TFSA contribution"), "moved along: \(moved)")
        expect(!moved.contains("Canada Child Benefit") && !moved.contains("Little Explorers Daycare"), "other dates stay")
        (plan, p, f) = run(d)
        expect(plan.retireDay == Day(2047, 4, 14) && plan.retireAge == 60 && f.takeover == Day(2047, 4, 14))
        bars = d.retirementTimeline(plan, today: today, forecast: f, projection: p)
        expect(bars.first { $0.name == "Active years" }?.from == Day(2047, 4, 14), "the first phase follows")
        // Moved again, they still go together; once one's moved on its own, it's on its own.
        let casey = d.rules.first { $0.name == "Bow Valley Health" }!.id
        d.moveTimeline(.rule(casey), .end, toAge: 64, today: today)
        expect(d.moveTimeline(.rule(jobID), .end, toAge: 61, today: today).contains("Bow Valley Health") == false)
        expect(d.rule(casey)?.schedule.end == .on(Day(2051, 4, 13)))
        // An end past the age planned to is no end; a start moves to the birthday.
        d.moveTimeline(.rule(casey), .end, toAge: 93, today: today)
        expect(d.rule(casey)?.schedule.end == .never)
        // CPP and OAS stay within their rules; the home sale, a pension and a phase move by age.
        d.moveTimeline(.cpp, .start, toAge: 55, today: today)
        d.moveTimeline(.oas, .start, toAge: 80, today: today)
        d.moveTimeline(.homeSale, .start, toAge: 78, today: today)
        let pen = d.retirement!.pensions[0].id, later = d.retirement!.phases[1].id
        d.moveTimeline(.pension(pen), .start, toAge: 64, today: today)
        d.moveTimeline(.pension(pen), .end, toAge: 80, today: today)
        d.moveTimeline(.phase(later), .start, toAge: 72, today: today)
        let r = d.retirement!
        expect(r.cppStartAge == 60 && r.oasStartAge == 70 && r.homeSale?.age == 78)
        expect(r.pensions[0].fromAge == 64 && r.pensions[0].toAge == 79 && r.phases[1].fromAge == 72, "\(r.pensions[0]) \(r.phases[1])")
        expect(d.moveTimeline(.phase(r.phases[0].id), .start, toAge: 70, today: today).isEmpty && d.retirement!.phases[0].fromAge == nil, "the first phase isn't moved by hand")
    }

    /// The two helpers land on the edge: a step further and the money runs out.
    func helpers() {
        var (d, _, _, _, _) = household()
        guard let change = d.mostICanSpend(today: today, scenario: .expected) else { expect(false, "there's an answer"); return }
        expect(change > 0 && change % 5_000 == 0, "can spend more, to $50: \(change)")
        func with(_ extra: Cents) -> AppData {
            var c = d
            let raised = c.retirement?.spending?.map { ph -> SpendingPhase in var p = ph; p.monthly += extra; return p }
            c.retirement?.spending = raised
            return c
        }
        expect(with(change).moneyLasts(today: today, scenario: .expected) == true, "lasts at the most")
        expect(with(change + 5_000).moneyLasts(today: today, scenario: .expected) == false, "and not at $50 more")
        // Already too much: it comes back as a cut.
        d = with(change + 100_000)
        expect(d.mostICanSpend(today: today, scenario: .expected) == -100_000, "\(String(describing: d.mostICanSpend(today: today, scenario: .expected)))")
        expect(Seed.blank(today: today).mostICanSpend(today: today, scenario: .expected) == nil && legacyDemo(today: today).moneyLasts(today: today, scenario: .expected) == nil,
               "nothing to find without an automatic plan")

        // The earliest day to stop, with the demo's job.
        var demo = Demo.make(today: today, oneForecast: false)
        guard let age = demo.earliestStop(today: today, scenario: .expected), let job = demo.payroll?.ruleID else { expect(false, "an age"); return }
        expect(age > 40 && age <= 62, "no later than planned: \(age)")
        demo.moveTimeline(.rule(job), .end, toAge: age, today: today)
        expect(demo.moneyLasts(today: today, scenario: .expected) == true, "lasts stopping at \(age)")
        demo.moveTimeline(.rule(job), .end, toAge: age - 1, today: today)
        expect(demo.moneyLasts(today: today, scenario: .expected) == false, "and not a year sooner")
        expect(Seed.blank(today: today).earliestStop(today: today, scenario: .expected) == nil)
    }

    /// The demo's automatic plan, as the app shows it.
    func demoPlan() {
        let d = Demo.make(today: today, oneForecast: false)
        let (plan, p, f) = run(d)
        expect(plan.retireAge == 62 && f.takeover == Day(2049, 5, 1) && f.everyday == "Everyday Chequing")
        expect(f.runsOut == nil && f.leftAtEnd > 0, "lasts with expected returns: \(f.leftAtEnd)")
        let low = run(d, .conservative).f, high = run(d, .optimistic).f
        expect(low.leftAtEnd < f.leftAtEnd && f.leftAtEnd < high.leftAtEnd, "less with worse returns")
        func year(_ a: Int) -> RetirementYear { f.years.first { $0.age == a }! }
        expect(year(50).work > 0 && year(64).work == 0 && year(66).cpp > 0 && year(68).oas > 0)
        // 64: $6,800 a month to live on, and the home's costs until it's sold.
        expect(year(64).spending > 6_800 * 12 * 100 && year(64).spending < 6_800 * 12 * 100 + 1_000_000, "64: \(year(64).spending)")
        expect(year(85).rent > 0 && year(85).spending >= year(85).rent + 5_600 * 12 * 100 - 100, "85: rent and the later phase: \(year(85).spending)")
        expect(year(64).savings > 0 && !year(64).taken.isEmpty, "the gap comes from savings")
        // In today's dollars the everyday account sits at about its cushion once the plan's in charge.
        expect(f.years.filter { $0.age > 62 }.allSatisfy { $0.cash > 600_000 && $0.cash < 3_000_000 }, "about the cushion: \(f.years.filter { $0.age > 62 }.map { $0.cash / 100 })")
        // Cash flow shows the same items.
        expect(p.items.contains { $0.name == "Living costs" && $0.date == Day(2049, 5, 1) })
        expect(!p.items.contains { $0.name == "Day-to-day spending" && $0.date >= Day(2049, 5, 1) })
        expect(p.items.contains { $0.name == "Day-to-day spending" && $0.date > Day(2049, 4, 1) && $0.date < Day(2049, 5, 1) }, "until the day before")
    }
}
