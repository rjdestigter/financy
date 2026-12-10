import Foundation
import FinanceCore

/// The demo with the plan it had before automatic ones: withdrawals by period, nothing moved by itself. The checks
/// for that way of working (still how a plan without `moves` is forecast) start from it.
func legacyDemo(today: Day) -> AppData {
    var d = Demo.make(today: today, oneForecast: false)
    d.retirement?.moves = nil
    d.retirement?.spending = nil
    return d
}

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

    /// A plan with withdrawals you scheduled becomes an automatic one, starting from what you have.
    func switching() throws {
        var d = legacyDemo(today: today)
        let old = d.resolvedRetirement!
        expect(!old.isAutomatic && old.retireDay == Day(2049, 5, 1), "the old plan retires from its first withdrawal")
        expect(d.makeRetirementAutomatic(today: today), "switched")
        let plan = d.resolvedRetirement!
        expect(plan.isAutomatic && plan.switchedToAutomatic == true, "automatic, and to be told")
        expect(plan.retireDay == Day(2049, 5, 1) && plan.retireAge == 62, "takes over the day after the last day of work: \(plan.retireDay)")
        let now = d.spendingNow(plan, today: today)
        expect(plan.phases.count == 1 && plan.phases[0].fromAge == nil, "one phase to start")
        expect(abs(plan.phases[0].monthly - now) <= 2_500 && plan.phases[0].monthly % 5_000 == 0, "at what recurring expenses come to now, to $50: \(plan.phases[0].monthly) vs \(now)")
        expect(now > 250_000 && now < 400_000, "the demo's open-ended expenses: \(now)")
        expect((plan.moves?.cushion ?? 0) >= 200_000 && d.extraAccount(plan)?.name == "High-Interest Savings", "a cushion, and extra into savings")
        expect(d.everydayAccount(plan)?.name == "Everyday Chequing")
        expect(plan.drawdown?.periods?.count == 2, "the old withdrawals are kept, unused")
        expect(!d.makeRetirementAutomatic(today: today), "nothing to do the second time")
        // In the file and back.
        let back = try JSONDecoder().decode(AppData.self, from: JSONEncoder().encode(d))
        expect(back.retirement == d.retirement, "saved and loaded")
        // The demo itself comes automatic, with two phases.
        let demo = Demo.make(today: today, oneForecast: false).resolvedRetirement!
        expect(demo.isAutomatic && demo.phases.map(\.name) == ["Active years", "Later years"] && demo.switchedToAutomatic == nil)
    }

    /// From the day the plan takes over: open-ended expenses become the spending figure, saving transfers stop, things
    /// with their own dates carry on, and the everyday account is kept at its cushion from the other accounts in order.
    func takesOver() {
        let (d, chq, savings, rrsp, tfsa) = household()
        let (plan, p, f) = run(d)
        let takeover = Day(2030, 1, 1)
        expect(plan.takeover(today: today) == takeover && p.takeover == takeover && f.takeover == takeover, "takes over at 60")
        func items(_ name: String) -> [ProjectedItem] { p.items.filter { $0.name == name } }
        expect(items("Groceries").contains { $0.date < takeover } && !items("Groceries").contains { $0.date >= takeover }, "groceries are in the figure from then")
        expect(!items("Save").contains { $0.date >= takeover }, "the plan does the saving from then")
        expect(items("Car lease").last?.date == Day(2032, 12, 10), "a dated expense carries on: \(String(describing: items("Car lease").last?.date))")
        expect(items("Gym").first?.date == Day(2031, 1, 10) && items("Gym").last!.date > Day(2059, 1, 1), "one that starts after carries on")
        expect(items("Salary").last?.date == Day(2029, 12, 10))
        let living = items("Living costs")
        expect(living.first?.date == takeover && living.first?.amount == -200_000, "what you live on, from the first day: \(String(describing: living.first))")
        expect(living.first { $0.date == Day(2040, 1, 1) }?.amount == -150_000, "the later phase from 70")
        expect(living.allSatisfy { $0.accountID == chq && $0.date.day == 1 }, "paid from the everyday account on the 1st")
        expect(d.rulesInSpendingFigure(plan, today: today).map(\.name) == ["Groceries"] && d.spendingNow(plan, today: today) == 100_000)

        // The cushion holds from the first move on, and nothing's ever overdrawn.
        let from = today.days(until: takeover)
        let low = p.daily[chq]!.dropFirst(from).map(\.balance).min()!
        expect(low >= 300_000 && low < 300_100, "the lowest the everyday account gets is the cushion: \(low)")
        expect(p.shortfalls.isEmpty && f.runsOut == nil, "the money lasts")
        expect(f.accountsEmpty == nil && f.cashBelowZero == nil && f.buildUp == nil, "one thing can go wrong, and it hasn't")

        // What's above the cushion goes to savings on the first move.
        let away = p.items.filter { $0.id.hasPrefix("retire|away|") }
        expect(away.first?.date == takeover && away.first?.toAccountID == savings && (away.first?.amount ?? 0) < 0, "extra put away: \(String(describing: away.first))")

        // Taken from in order: savings whenever there's any, then the RRSP (with tax held back). The TFSA, last, is
        // never needed here.
        let draws = p.items.filter { $0.id.hasPrefix("retire|draw|") }
        func first(_ id: UUID) -> Day? { draws.first { $0.accountID == id }?.date }
        expect(draws.allSatisfy { $0.toAccountID == chq && $0.isTransfer }, "into the everyday account")
        expect(first(savings) == Day(2030, 2, 1), "savings first, the month after the plan takes over: \(String(describing: first(savings)))")
        guard let fromRRSP = first(rrsp) else { expect(false, "the RRSP is reached"); return }
        expect(fromRRSP > Day(2032, 1, 1), "after savings: \(fromRRSP)")
        expect(draws.filter { $0.accountID == rrsp && !$0.id.hasSuffix("|minimum") }.allSatisfy { p.balance(savings, on: $0.date) == 0 },
               "only when savings is empty, but for the yearly minimum from 72")
        expect(first(tfsa) == nil && p.balance(tfsa, on: p.through) == 3_000_000, "the TFSA is left for last, and isn't needed")
        let held = p.items.filter { $0.id.hasPrefix("retire|held|") }
        expect(!held.isEmpty && held.allSatisfy { $0.accountID == rrsp && $0.amount < 0 }, "tax held back on RRSP withdrawals only")
        if let one = draws.first(where: { $0.accountID == rrsp && $0.date > fromRRSP }), let h = held.first(where: { $0.date == one.date }) {
            let gross = -one.amount - h.amount
            expect(-h.amount == RetirementDrawdown.withholding(gross), "held back by the bank's rates: \(gross) \(h.amount)")
        } else { expect(false, "an RRSP withdrawal with its tax") }
        expect(p.items.contains { $0.id.hasPrefix("retire|tax|") }, "and the year's tax settled in April")

        // The years read the same story.
        func year(_ a: Int) -> RetirementYear { f.years.first { $0.age == a }! }
        expect(year(62).spending == 200_000 * 12 + 30_000 * 12 + 5_000 * 12, "62: living, the lease and the gym: \(year(62).spending)")
        expect(year(72).spending == 150_000 * 12 + 5_000 * 12, "72: \(year(72).spending)")
        expect(year(58).spending == 100_000 * 12 + 30_000 * 12, "58: groceries and the lease: \(year(58).spending)")
        expect(year(61).taken.keys.contains(savings) && year(61).savings > 0 && year(61).work == 0)
        expect(year(60).putAway > 0 && year(61).putAway == 0, "put away once")
        expect(f.years.allSatisfy { $0.planned == 0 }, "no planned withdrawals to be short of")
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

    /// Another bank account that would be overdrawn is covered from the everyday account; an account you've said to
    /// leave alone is never taken from; a changed order is followed.
    func coversAndOrder() {
        var (d, chq, savings, rrsp, tfsa) = household()
        var joint = Account(name: "Joint", kind: .chequing, balance: 2_500_000, balanceDate: today)
        joint.interestRate = 0
        d.accounts.append(joint)
        d.rules.append(RecurringRule(name: "Cottage fees", direction: .expense, amount: .fixed(50_000),
                                     schedule: Schedule(.monthly(.day(15)), start: today, end: .on(Day(2035, 12, 31))), accountID: joint.id))
        var (_, p, f) = run(d)
        let takeover = Day(2030, 1, 1)
        let from = today.days(until: takeover)
        expect(p.daily[joint.id]!.dropFirst(from).allSatisfy { $0.balance >= 0 }, "never overdrawn once the plan's in charge")
        let covers = p.items.filter { $0.id.hasPrefix("retire|cover|") }
        expect(covers.allSatisfy { $0.accountID == chq && $0.toAccountID == joint.id && $0.amount < 0 && $0.amount >= -50_000 && $0.date >= takeover },
               "covered from the everyday account, a fee at a time: \(covers.first.map { "\($0.amount)" } ?? "none")")
        expect(covers.filter { $0.amount == -50_000 }.count > 50 && covers.last?.date == Day(2035, 12, 15), "until the fees end: \(covers.count)")
        expect(f.runsOut == nil)
        expect(d.moveSources(d.resolvedRetirement!).map(\.name) == ["Joint", "Savings", "RRSP", "TFSA"], "the usual order")

        // TFSA first, and leave the RRSP alone.
        d.retirement?.moves?.order = [tfsa, savings]
        d.retirement?.moves?.skip = [rrsp]
        expect(d.moveSources(d.resolvedRetirement!).map(\.name) == ["TFSA", "Savings", "Joint"], "your order, the rest after, without the one left alone")
        (_, p, f) = run(d)
        let draws = p.items.filter { $0.id.hasPrefix("retire|draw|") }
        expect(draws.first?.accountID == tfsa, "the TFSA first")
        expect(!draws.contains { $0.accountID == rrsp && !$0.id.hasSuffix("|minimum") }, "the RRSP is only drawn on for its minimum from 72")
        expect(p.balance(rrsp, on: Day(2041, 12, 31)) == 70_000_000 && p.balance(rrsp, on: p.through)! < 70_000_000)
        expect(f.runsOut != nil, "and without it the money runs out")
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

    /// Contributions that land straight in an RRSP stop when the plan takes over, like other saving; other income into
    /// a savings account carries on. And a year shows money put away or taken from the same account, not both.
    func savingStops() {
        var h = household()
        let always = Schedule(.monthly(.day(10)), start: today, end: .never)
        h.data.rules.append(RecurringRule(name: "RRSP match", direction: .income, amount: .fixed(40_000), schedule: always, accountID: h.rrsp))
        h.data.rules.append(RecurringRule(name: "Basement rent", direction: .income, amount: .fixed(50_000), schedule: always, accountID: h.savings))
        let d = h.data
        let (plan, p, f) = run(d)
        let takeover = Day(2030, 1, 1)
        func rule(_ name: String) -> RecurringRule { d.rules.first { $0.name == name }! }
        expect(d.endsAtTakeover(rule("RRSP match"), plan: plan, takeover: takeover), "a contribution is saving")
        expect(!d.endsAtTakeover(rule("Basement rent"), plan: plan, takeover: takeover) && !d.endsAtTakeover(rule("Salary"), plan: plan, takeover: takeover))
        expect(p.items.contains { $0.name == "RRSP match" && $0.date < takeover } && !p.items.contains { $0.name == "RRSP match" && $0.date >= takeover },
               "contributions stop at takeover")
        expect(p.items.contains { $0.name == "Basement rent" && $0.date > Day(2040, 1, 1) }, "other income carries on")
        let bars = d.retirementTimeline(plan, today: today, forecast: f, projection: p)
        let match = bars.first { $0.name == "RRSP match" }
        expect(match?.to == Day(2029, 12, 31) && match?.endAges == nil && match?.startAges == nil, "its bar ends with work and can't be dragged")
        expect(bars.first { $0.name == "Basement rent" }?.to == nil)
        expect(f.years.allSatisfy { ($0.taken[h.savings] ?? 0) == 0 || $0.putAway == 0 }, "a year puts away or takes from savings, not both")
        expect(f.years.allSatisfy { $0.savings >= 0 && $0.putAway >= 0 })
        expect(Money.compact(573_014_600) == "$5.73M" && Money.compact(750_000_000) == "$7.5M" && Money.compact(100_000_000) == "$1M"
               && Money.compact(99_990_000) == "$999.9k" && Money.compact(-126_720_000) == "−$1.27M", "millions read as millions")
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
