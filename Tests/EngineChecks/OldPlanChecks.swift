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

/// The ways a plan was run before every move was a scheduled transfer: withdrawals by period, a plan that takes over
/// when work stops, and money moved by rule. The app converts them all on opening, so these go when the old ways do.
struct OldPlanChecks {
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

    func forecast(_ d: AppData) -> (RetirementForecast, Projection) {
        let r = run(d)
        return (r.f, r.p)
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

    /// An older automatic plan becomes one forecast, with what it did by itself written onto the items.
    func toOneForecast() throws {
        var d = household(monthly: 200_000).data
        let was = d.resolvedRetirement!.takeover(today: today)!
        expect(was == Day(2030, 1, 1))
        let notes = d.makeOneForecast(today: today)
        let plan = d.resolvedRetirement!
        expect(plan.oneForecast == true && plan.spending == nil && plan.takeover(today: today) == today, "rules from today")
        // Saving with no end date stopped when the job did: now it says so itself.
        expect(d.rules.first { $0.name == "Save" }?.schedule.end == .on(Day(2029, 12, 31)), "the transfer ends the day before")
        // Expenses are left alone; the figure above them becomes an expense. $2,000 against $1,000 of groceries.
        expect(d.rules.first { $0.name == "Groceries" }?.schedule.end == .never)
        let extra = d.rules.filter { $0.name.hasPrefix("Extra spending") }
        expect(extra.count == 2, "one for each phase above what's spent now: \(extra.map(\.name))")
        expect(extra.first?.amount == .fixed(100_000) && extra.first?.schedule.start == Day(2030, 1, 1)
               && extra.first?.schedule.end == .on(Day(2039, 12, 31)), "the first phase's difference, for its years")
        expect(extra.last?.amount == .fixed(50_000) && extra.last?.schedule.start == Day(2040, 1, 1) && extra.last?.schedule.end == .never)
        expect(notes.count == 3 && plan.oneForecastNotes == notes, "said once: \(notes)")
        expect(d.makeOneForecast(today: today).isEmpty, "nothing the second time")
        let back = try JSONDecoder().decode(AppData.self, from: JSONEncoder().encode(d))
        expect(back.retirement == d.retirement && back.rules == d.rules, "saved and loaded")
    }

    /// Nothing is replaced, and the rules run while you're working.
    func rulesFromToday() {
        var (d, chq, savings, rrsp, _) = household(monthly: 200_000)
        d.makeOneForecast(today: today)
        d.payroll = PayrollProfile(employer: "Work", ruleID: d.rules.first { $0.name == "Salary" }!.id)
        let (plan, p, f) = run(d)
        expect(!p.items.contains { $0.name == "Living costs" }, "no figure in place of your expenses")
        expect(p.items.contains { $0.name == "Groceries" && $0.date > Day(2045, 1, 1) }, "an expense with no end date runs for life")
        // Salary $3,000, groceries $1,000, lease $300, saving $200: about $1,500 a month above the cushion while working.
        let away = p.items.filter { $0.id.hasPrefix("retire|away|") && $0.date < Day(2029, 12, 1) }
        expect(away.count > 30 && away.allSatisfy { $0.toAccountID == savings }, "extra is put away from the start: \(away.count)")
        expect(p.daily[chq]!.dropFirst(40).allSatisfy { $0.balance >= 0 }, "the everyday account is never short")
        // Once pay stops, savings top it up; the RRSP after.
        let draws = p.items.filter { $0.id.hasPrefix("retire|draw|") }
        expect(draws.first.map { $0.date >= Day(2030, 1, 1) && $0.accountID == savings } == true, "savings first: \(String(describing: draws.first?.date))")
        expect(draws.contains { $0.accountID == rrsp }, "then the RRSP")
        expect(f.runsOut == nil || f.runsOutAt! > 80, "lasts a long while: \(String(describing: f.runsOutAt))")
        expect(d.lastDayOfWork == Day(2029, 12, 31) && plan.retireDay == Day(2030, 1, 1), "your jobs end when the last one does")
        // Something big while still working comes out of savings, not out of thin air.
        var big = d
        big.rules.append(RecurringRule(name: "Roof", direction: .expense, amount: .fixed(2_000_000), schedule: Schedule(.once(Day(2027, 6, 15)), start: today), accountID: chq))
        let pb = run(big).p
        expect(pb.shortfalls.isEmpty && pb.items.contains { $0.id.hasPrefix("retire|draw|") && $0.date <= Day(2027, 6, 15) && $0.accountID == savings },
               "the roof is covered from savings while working")
    }

    /// The demo household's rules become transfers, and the forecast stays close.
    func toScheduledMoves() throws {
        var d = Demo.make(today: today)
        let (before, _) = forecast(d)
        let n = d.rules.count
        let notes = d.makeMovesScheduled(today: today)
        expect(d.movesAreScheduled && !notes.isEmpty && d.rules.count > n, "transfers were added: \(d.rules.count - n)")
        expect(d.makeMovesScheduled(today: today).isEmpty, "nothing the second time")
        let (after, p) = forecast(d)
        expect(!p.items.contains { $0.id.hasPrefix("retire|away|") || $0.id.hasPrefix("retire|draw|") && !$0.id.hasSuffix("|minimum") || $0.id.hasPrefix("retire|cover|") },
               "nothing moves by rule but a RRIF's yearly minimum")
        let a = before.years.last!.money, b = after.years.last!.money
        expect(abs(Double(a - b)) < Double(max(a, 1)) * 0.1, "about the same money left at the end: \(a) and \(b)")
        expect(after.runsOutAt == nil, "still lasts")
        let plan = d.resolvedRetirement!
        let gaps = d.planGaps(plan, today: today, projection: p)
        expect(!gaps.contains { $0.kind == .short }, "nothing is left short: \(gaps.map(\.id))")
        if ProcessInfo.processInfo.environment["FINANCES_VERBOSE"] != nil {
            for r in d.rules.suffix(d.rules.count - n) { print("  ", r.name, r.amount, r.schedule.start, r.schedule.end) }
            for g in gaps { print("  gap", g.kind, g.name, g.from, g.to, g.monthly, g.most) }
            print("  end money", a, b)
        }
        let back = try JSONDecoder().decode(AppData.self, from: JSONEncoder().encode(d))
        expect(back.retirement == d.retirement && back.rules == d.rules, "saved and loaded")
    }

    /// Drawing on savings in the forecast: accounts in turn, tax held back from RRSP withdrawals, the rest settled in
    /// April, and nothing taken from an account once it's empty.
    func drawdownInTheForecast() {
        let today = Day(2026, 12, 5)
        var d = Seed.blank(today: today)
        let chq = d.accounts[0].id
        var rrsp = Account(name: "RRSP", kind: .investment, balance: 1_000_000, balanceDate: today); rrsp.registration = .rrsp
        var tfsa = Account(name: "TFSA", kind: .investment, balance: 5_000_000, balanceDate: today); tfsa.registration = .tfsa
        rrsp.interestRate = 0; tfsa.interestRate = 0
        d.accounts += [rrsp, tfsa]
        var plan = RetirementPlan(birth: Day(1966, 1, 15), retireAge: 61, inflation: 0)
        plan.drawdown = RetirementDrawdown(periods: [DrawdownPeriod(from: Day(2027, 1, 15), monthly: 300_000)], risesWithInflation: false,
                                           intoAccountID: chq, day: 1)
        d.retirement = plan
        let p = ProjectionEngine.project(d, today: today, months: 24)
        let draws = p.items.filter { $0.source == .retirement && $0.isTransfer }
        // The first draw is Feb 1, 2027 (after the Jan 15 retirement); the RRSP's $10,000 lasts three and a third.
        expect(draws.first?.date == Day(2027, 2, 1), "first \(String(describing: draws.first?.date))")
        let fromRRSP = draws.filter { $0.accountID == rrsp.id }, fromTFSA = draws.filter { $0.accountID == tfsa.id }
        expect(fromRRSP.count == 4 && fromRRSP[0].amount == -270_000, "rrsp \(fromRRSP.map(\.amount))")
        expect(fromRRSP.last?.amount == -90_000, "the last RRSP draw is what's left, less 10%: \(String(describing: fromRRSP.last?.amount))")
        expect(fromTFSA.first?.date == Day(2027, 5, 1) && fromTFSA.first?.amount == -200_000, "the TFSA makes up the rest the same day")
        expect(p.balance(rrsp.id, on: Day(2028, 1, 1)) == 0)
        let held = p.items.filter { $0.name == "Tax held back" }.reduce(0) { $0 + $1.amount }
        expect(held == -100_000, "10% of $10,000: \(held)")
        // 2027: $10,000 of RRSP income is under the basic personal amount, so the $1,000 held back comes back.
        let settle = p.items.first { $0.id == "retire|tax|2027" }
        expect(settle?.date == Day(2028, 4, 30) && settle!.amount == 100_000, "refund \(String(describing: settle?.amount))")
        expect(!p.items.contains { $0.name == "CPP" }, "CPP waits for 65")
        // The cash account gets $3,000 a month in all.
        let into = draws.filter { $0.date == Day(2027, 5, 1) }.reduce(0) { $0 - $1.amount }
        expect(into == 290_000, "May: \(into)")
    }

    /// Jobs end on their own dates and withdrawals follow their periods; nothing hangs on a retirement age. CPP and
    /// OAS start by age, with or without withdrawals. A second job's income counts as work income, and is taxed.
    func jobsAndPeriodsStandAlone() {
        let today = Day(2026, 12, 5)
        var d = legacyDemo(today: today)
        let p = ProjectionEngine.project(d, today: today, months: 12 * 27)
        let payID = d.payroll!.ruleID!
        expect(p.items.contains { $0.source == .rule(payID) && $0.date > Day(2049, 1, 1) }, "paid to the end")
        expect(!p.items.contains { $0.source == .rule(payID) && $0.date > Day(2049, 4, 30) }, "no pay after the last day")
        let draws = p.items.filter { $0.id.hasPrefix("retire|draw|") }
        expect(draws.first?.date == Day(2049, 5, 1), "first draw \(String(describing: draws.first?.date))")
        func month(_ y: Int, _ m: Int) -> Double {
            let held = p.items.filter { $0.id.hasPrefix("retire|held|") && $0.date.year == y && $0.date.month == m }.reduce(0) { $0 - $1.amount }
            let net = draws.filter { $0.date.year == y && $0.date.month == m }.reduce(0) { $0 - $1.amount }
            return Double(net + held) / pow(1.021, Double(today.days(until: Day(y, m, 1))) / 365.25)
        }
        expect(abs(month(2050, 6) - 260_000) < 1_000 && abs(month(2053, 6) - 200_000) < 1_000, "periods: \(month(2050, 6)) \(month(2053, 6))")
        expect(p.items.first { $0.id.hasPrefix("retire|CPP|") }?.date.year == 2052, "CPP at 65")
        // No withdrawals: nothing drawn, CPP still paid, and the day you retire is the day after the job.
        var none = d
        none.retirement!.drawdown = nil
        expect(none.resolvedRetirement!.retireDay == Day(2049, 5, 1))
        let q = ProjectionEngine.project(none, today: today, months: 12 * 27)
        expect(!q.items.contains { $0.id.hasPrefix("retire|draw|") } && q.items.contains { $0.id.hasPrefix("retire|CPP|") })
        // A part-time job from 62 to 67: work income those years, taxed with the rest.
        func forecast(_ data: AppData) -> RetirementForecast {
            let plan = data.resolvedRetirement!
            let p = ProjectionEngine.project(data, today: today, months: data.retirementProjectionMonths(plan, today: today))
            return data.retirementForecast(plan, today: today, projection: p, scenario: .expected)
        }
        let before = forecast(d)
        d.rules.append(RecurringRule(name: "Part-time", direction: .income, amount: .fixed(300_000),
                                     schedule: Schedule(.monthly(.day(1)), start: Day(2049, 5, 1), end: .on(Day(2054, 4, 30))),
                                     accountID: d.accounts.first { $0.kind == .chequing }!.id))
        let after = forecast(d)
        func y(_ f: RetirementForecast, _ a: Int) -> RetirementYear { f.years.first { $0.age == a }! }
        let w = y(after, 64).work - y(before, 64).work
        expect(w > 1_800_000 && w < 3_600_000, "about $36,000 a year, less in today's dollars, at 64: \(w)")
        expect(y(after, 68).work == y(before, 68).work, "ended by 68")
        // (Withdrawals at 64 come from a savings account, which aren't income, so the job's what's taxed.)
        expect(y(after, 64).tax > y(before, 64).tax, "taxed")
        expect(after.workEnds == Day(2054, 4, 30))
        // Asking for far too much: the retirement accounts are emptied, and the years after show what wasn't paid. The money
        // isn't gone, though: it piled up in chequing.
        var greedy = d
        greedy.retirement!.drawdown!.periods = [DrawdownPeriod(from: Day(2049, 5, 1), monthly: 2_000_000)]
        let g = forecast(greedy)
        let out = g.accountsEmptyAt ?? 0
        expect(g.runsOut == nil && g.buildUp != nil && (g.buildUp?.perYear ?? 0) > 10_000_000,
               "it builds up in chequing: \(String(describing: g.buildUp))")
        expect(y(g, out + 1).money == y(g, out + 1).balance + y(g, out + 1).cash && y(g, out + 1).cash > y(g, 63).cash, "counted")
        expect(out > 62 && out < 92, "runs out \(out)")
        expect(y(g, out + 1).short > 1_000_000 && y(g, 63).short == 0 && g.totalShort > 0, "short \(y(g, out + 1).short)")
        expect(y(g, 63).planned == 2_000_000 * 12, "planned \(y(g, 63).planned)")
        expect(before.totalShort == 0 && before.leftAtEnd > 0, "short \(before.totalShort) left \(before.leftAtEnd)")
    }
}
