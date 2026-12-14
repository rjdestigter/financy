import Foundation
import FinanceCore

extension AppData {
    /// What you live on, the way a plan has it: an expense on the 1st that rises with inflation, for life or to a day.
    mutating func addLivingCosts(_ monthly: Cents, from start: Day, to end: Day? = nil, account: UUID, today: Day) {
        var r = RecurringRule(name: "Living costs", direction: .expense, amount: .fixed(monthly),
                              schedule: Schedule(.monthly(.day(1)), start: start, end: end.map { .on($0) } ?? .never), accountID: account)
        r.rises = AmountRise(from: today)
        r.runsForLife = end == nil ? true : nil
        rules.append(r)
    }

    /// As-needed transfers into `everyday` from each account in turn, and what's above its comfortable amount to `extra`.
    mutating func addAsNeeded(into everyday: UUID, from sources: [UUID], extra: UUID?, start: Day) {
        for id in sources { rules.append(asNeededTransfer(from: account(id)!, to: account(everyday)!, start: start, end: nil)) }
        if let extra { rules.append(asNeededTransfer(from: account(everyday)!, to: account(extra)!, start: start, end: nil)) }
    }
}

/// A retirement plan as the app runs it: living costs are scheduled, and money moves by as-needed transfers.
struct AutoPlanChecks {
    let today = Day(2026, 12, 5)

    /// A small household with round numbers and no growth or inflation, so every amount can be checked by hand.
    /// Born Jan 1, 1970; work ends and the as-needed transfers start on the 60th birthday, Jan 1, 2030. `monthly` is
    /// what they live on from then, and three quarters of it from 70. A locked-in account isn't one to take from.
    func household(monthly: Cents = 200_000, rrsp inRRSP: Cents = 70_000_000, as registration: Registration = .rrsp)
        -> (data: AppData, chq: UUID, savings: UUID, rrsp: UUID, tfsa: UUID) {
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
        let rrsp = add("RRSP", .investment, inRRSP, registration)
        let tfsa = add("TFSA", .investment, 3_000_000, .tfsa)
        func monthly_(_ start: Day, _ end: Day? = nil) -> Schedule { Schedule(.monthly(.day(10)), start: start, end: end.map { .on($0) } ?? .never) }
        d.rules.append(RecurringRule(name: "Salary", direction: .income, amount: .fixed(300_000), schedule: monthly_(today, Day(2029, 12, 31)), accountID: chq))
        d.rules.append(RecurringRule(name: "Groceries", direction: .expense, amount: .fixed(100_000), schedule: monthly_(today, Day(2029, 12, 31)), accountID: chq))
        d.rules.append(RecurringRule(name: "Gym", direction: .expense, amount: .fixed(5_000), schedule: monthly_(Day(2031, 1, 1)), accountID: chq))
        d.rules.append(RecurringRule(name: "Car lease", direction: .expense, amount: .fixed(30_000), schedule: monthly_(today, Day(2032, 12, 31)), accountID: chq))
        d.rules.append(RecurringRule(name: "Save", direction: .transfer, amount: .fixed(20_000), schedule: monthly_(today, Day(2029, 12, 31)), accountID: chq, toAccountID: savings))
        d.addLivingCosts(monthly, from: Day(2030, 1, 1), to: Day(2039, 12, 31), account: chq, today: today)
        d.addLivingCosts(monthly * 3 / 4, from: Day(2040, 1, 1), account: chq, today: today)
        d.addAsNeeded(into: chq, from: [savings, rrsp, tfsa].filter { d.account($0)?.registration?.isLockedIn != true }, extra: savings, start: Day(2030, 1, 1))
        var plan = RetirementPlan(birth: Day(1970, 1, 1), retireAge: 60, lifeExpectancy: 90, cppAt65: 0, cppStartAge: 70, oasStartAge: 70, yearsInCanada: 0)
        plan.inflation = 0
        plan.moves = AutoMoves(cushion: 300_000, extraInto: savings)
        d.retirement = plan
        return (d, chq, savings, rrsp, tfsa)
    }

    func run(_ d: AppData, _ s: RateScenario = .expected) -> (plan: RetirementPlan, p: Projection, f: RetirementForecast) {
        let plan = d.resolvedRetirement!
        let p = ProjectionEngine.project(d, today: today, months: d.retirementProjectionMonths(plan, today: today), scenario: s)
        return (plan, p, d.retirementForecast(plan, today: today, projection: p, scenario: s))
    }

    /// What the as-needed transfers into the everyday account take out of `id`, and a RRIF's or RRSP's yearly minimum.
    func taken(_ d: AppData, _ p: Projection, from id: UUID) -> [ProjectedItem] {
        let asNeeded = Set(d.rules.filter { $0.asNeeded == true }.map(\.id))
        return p.items.filter { it in
            guard it.isTransfer, it.accountID == id else { return false }
            if case .rule(let r) = it.source { return asNeeded.contains(r) }
            return it.id.hasPrefix("retire|draw|")
        }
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
        let fromTFSA = taken(d, p, from: tfsa)
        expect(!fromTFSA.isEmpty && fromTFSA.allSatisfy { p.balance(rrsp, on: $0.date) == 0 && p.balance(savings, on: $0.date) == 0 },
               "the TFSA only once the others are empty")
        expect(f.backAt == nil, "and it doesn't come back")
        expect(f.leftAtEnd < 0)
        // Money coming in later brings it back, once it's paid off what was overdrawn.
        d.retirement?.pensions = [RetirementIncome(name: "Inheritance, paid over time", annual: 300_000_000, fromAge: 85, taxable: false)]
        let g = run(d).f
        expect(g.runsOutAt == at && (g.backAt == 85 || g.backAt == 86), "back at 85: \(String(describing: g.backAt))")
    }

    /// A RRIF, LIF or FHSA is drawn on like an RRSP: tax held back, and all of it income (pension income from 65 for a
    /// RRIF or LIF, not an FHSA). A LIRA is locked in, so it's left alone.
    func registeredAccounts() {
        func with(_ reg: Registration, monthly: Cents = 200_000) -> (draws: [ProjectedItem], fromTFSA: [ProjectedItem], id: UUID, plan: RetirementPlan, p: Projection, f: RetirementForecast) {
            let (d, _, _, rrsp, tfsa) = household(monthly: monthly, as: reg)
            let (plan, p, f) = run(d)
            return (taken(d, p, from: rrsp), taken(d, p, from: tfsa), rrsp, plan, p, f)
        }
        var tax66: [Registration: Cents] = [:]
        for reg in [Registration.rrsp, .rrif, .lif, .fhsa] {
            // $5,000 a month, so there's tax to compare at 66.
            let (draws, _, id, _, p, f) = with(reg, monthly: 500_000)
            let held = p.items.filter { $0.id.hasPrefix("retire|held|") && $0.accountID == id }
            // A RRIF's and LIF's minimum has none held back, and comes out from next year.
            let each = [.rrif, .lif].contains(reg) ? held.count < draws.count : held.count == draws.count
            expect(!draws.isEmpty && !held.isEmpty && each, "\(reg.label): drawn on, with tax held back on what's above any minimum")
            tax66[reg] = f.years.first { $0.age == 66 }?.tax
        }
        expect((tax66[.rrsp] ?? 0) > 0, "tax at 66: \(tax66)")
        // With more in it, so a LIF's yearly maximum doesn't hold it back: the same income and pension credit as a RRIF.
        let taxes = [Registration.rrif, .lif].map { reg -> [Cents] in
            run(household(monthly: 350_000, rrsp: 150_000_000, as: reg).data).f.years.map(\.tax)
        }
        expect(taxes[0].contains { $0 > 0 } && taxes[0] == taxes[1], "a LIF's withdrawals are pension income like a RRIF's")
        expect((tax66[.fhsa] ?? 0) > (tax66[.rrsp] ?? 0), "an FHSA's withdrawals aren't pension income: \(tax66)")

        let (draws, fromTFSA, lira, plan, p, _) = with(.lira)
        expect(draws.isEmpty && p.balance(lira, on: p.through) == 70_000_000,
               "nothing comes out of a LIRA")
        expect(!fromTFSA.isEmpty, "the TFSA is reached instead")
        let d = household(as: .lira).data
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
            var (d, _, savings, rrsp, _) = household(as: reg)
            d.accounts[d.accounts.firstIndex { $0.id == savings }!].balance = 1_000_000_000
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

    /// The demo's bars on the timeline, and moving their ends: each item by itself.
    func timeline() {
        var d = Demo.make(today: today)
        var (plan, p, f) = run(d)
        let bars = d.retirementTimeline(plan, today: today, forecast: f, projection: p)
        func bar(_ name: String) -> TimelineBar? { bars.first { $0.name == name } }
        guard let job = bar("Prairie Ridge Engineering"), case .rule(let jobID) = job.kind else { expect(false, "the job's a bar"); return }
        expect(job.income && job.to == Day(2049, 4, 30) && job.startAges == nil && job.endAges == 40...93, "\(job)")
        expect(job.monthly > 400_000 && job.monthly < 700_000, "take-home a month: \(job.monthly)")
        expect(bar("CPP")?.startAges == 60...70 && bar("Old Age Security")?.startAges == 65...70 && bar("CPP")?.to == nil)
        expect(bar("Home sold")?.isPoint == true && bar("Rent")?.from == bar("Home sold")?.from && bar("Rent")?.monthly == 380_000)
        expect(bar("Enmax")?.note == "Until the home's sold" && bar("Enmax")?.endAges == nil && bar("Mortgage")?.note == "Until it's paid off")
        expect(bar("Car loan payment")?.note == "Until it's paid off" && bar("Little Explorers Daycare")?.endAges != nil)
        expect(bar("Day-to-day spending")?.to == nil && bar("Telus")?.to == nil, "what you spend now carries on")
        expect(bars.firstIndex { !$0.income }! > bars.lastIndex { $0.income }!, "income first")

        // Stop work at 60: the day before that birthday. Everything else keeps its own dates.
        let others = d.rules.filter { $0.id != jobID }
        d.moveTimeline(.rule(jobID), .end, toAge: 60)
        expect(d.rule(jobID)?.schedule.end == .on(Day(2047, 4, 13)), "last day: \(String(describing: d.rule(jobID)?.schedule.end))")
        expect(d.rules.filter { $0.id != jobID } == others, "nothing moves with it")
        // You've stopped working once the last job has ended.
        let casey = d.rules.first { $0.name == "Bow Valley Health" }!.id
        d.moveTimeline(.rule(casey), .end, toAge: 60)
        (plan, p, f) = run(d)
        expect(d.lastDayOfWork == Day(2047, 4, 13) && plan.retireDay == Day(2047, 4, 14) && plan.retireAge == 60, "\(plan.retireDay)")
        // An end past the age planned to is no end.
        d.moveTimeline(.rule(casey), .end, toAge: 93)
        expect(d.rule(casey)?.schedule.end == .never)
        // CPP and OAS stay within their rules; the home sale and a pension move by age.
        d.moveTimeline(.cpp, .start, toAge: 55)
        d.moveTimeline(.oas, .start, toAge: 80)
        d.moveTimeline(.homeSale, .start, toAge: 78)
        let pen = d.retirement!.pensions[0].id
        d.moveTimeline(.pension(pen), .start, toAge: 64)
        d.moveTimeline(.pension(pen), .end, toAge: 80)
        let r = d.retirement!
        expect(r.cppStartAge == 60 && r.oasStartAge == 70 && r.homeSale?.age == 78 && r.homeSale?.date == r.birthday(78))
        expect(r.pensions[0].fromAge == 64 && r.pensions[0].toAge == 79, "\(r.pensions[0])")
    }

    /// The two helpers land on the edge: a step further and the money runs out.
    func helpers() {
        let d = household().data
        guard let room = d.roomToSpend(today: today, scenario: .expected) else { expect(false, "there's an answer"); return }
        expect(room > 0 && room % 5_000 == 0, "can spend more, to $50: \(room)")
        func with(_ extra: Cents) -> AppData {
            var c = d
            c.rules.append(d.extraSpending(extra, plan: d.resolvedRetirement!, today: today)!)
            return c
        }
        expect(with(room).moneyLasts(today: today, scenario: .expected) == true, "lasts at the most")
        expect(with(room + 5_000).moneyLasts(today: today, scenario: .expected) == false, "and not at $50 more")
        expect(with(room + 100_000).roomToSpend(today: today, scenario: .expected) == nil, "no room when it's already too much")
        let blank = Seed.blank(today: today)
        expect(blank.roomToSpend(today: today, scenario: .expected) == nil && blank.moneyLasts(today: today, scenario: .expected) == nil,
               "nothing to find without a plan")

        // The earliest age both of the demo's jobs can end.
        var demo = Demo.make(today: today)
        guard let age = demo.earliestStop(today: today, scenario: .expected) else { expect(false, "an age"); return }
        expect(age > 40 && age <= 62, "no later than planned: \(age)")
        demo.endJobs(byAge: age)
        expect(demo.moneyLasts(today: today, scenario: .expected) == true, "lasts stopping at \(age)")
        demo.endJobs(byAge: age - 1)
        expect(demo.moneyLasts(today: today, scenario: .expected) == false, "and not a year sooner")
        expect(blank.earliestStop(today: today, scenario: .expected) == nil)
    }

    /// The demo's plan, as the app shows it.
    func demoPlan() {
        let d = Demo.make(today: today)
        let (plan, p, f) = run(d)
        expect(plan.retireAge == 62 && plan.retireDay == Day(2049, 5, 1) && f.everyday == "Everyday Chequing")
        expect(f.runsOut == nil && f.leftAtEnd > 0, "lasts with expected returns: \(f.leftAtEnd)")
        let low = run(d, .conservative).f, high = run(d, .optimistic).f
        expect(low.leftAtEnd < f.leftAtEnd && f.leftAtEnd < high.leftAtEnd, "less with worse returns")
        func year(_ a: Int) -> RetirementYear { f.years.first { $0.age == a }! }
        expect(year(50).work > 0 && year(64).work == 0 && year(66).cpp > 0 && year(68).oas > 0)
        // 64: $6,800 a month to live on, and the home's costs until it's sold.
        expect(year(64).spending > 6_800 * 12 * 100 && year(64).spending < 6_800 * 12 * 100 + 1_000_000, "64: \(year(64).spending)")
        expect(year(85).rent > 0 && year(85).spending >= year(85).rent + 5_600 * 12 * 100 - 100, "85: rent and the later phase: \(year(85).spending)")
        expect(year(64).savings > 0 && !year(64).taken.isEmpty, "the gap comes from savings")
        // In today's dollars the everyday account stays near its comfortable amount once work stops.
        let cash = f.years.filter { $0.age > 62 }.map(\.cash)
        expect(cash.allSatisfy { $0 > 500_000 && $0 < 3_000_000 }, "about the comfortable amount: \(cash.map { $0 / 100 })")
        expect(p.shortfalls.isEmpty && d.planGaps(plan, today: today, projection: p).isEmpty, "never short, and nothing piles up")
        // Spending carries on by its own dates after work stops, and more starts then.
        expect(p.items.contains { $0.source == .budget && $0.date >= Day(2060, 1, 1) }, "day-to-day spending carries on")
        expect(p.items.contains { $0.name.hasPrefix("Extra spending") && $0.date == Day(2049, 5, 1) }, "\(d.rules.filter { $0.name.hasPrefix("Extra") }.map { "\($0.name) \($0.schedule.start)" })")
    }
}

extension AutoPlanChecks: CheckList {
    static var checks: [Check] {
        [
            ("runsOut", { AutoPlanChecks().runsOut() }),
            ("registeredAccounts", { AutoPlanChecks().registeredAccounts() }),
            ("rrifMinimums", { AutoPlanChecks().rrifMinimums() }),
            ("grossUp", { AutoPlanChecks().grossUp() }),
            ("timeline", { AutoPlanChecks().timeline() }),
            ("helpers", { AutoPlanChecks().helpers() }),
            ("demoPlan", { AutoPlanChecks().demoPlan() }),
        ]
    }
}
