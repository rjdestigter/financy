import Foundation
import FinanceCore

/// A retirement plan with a partner: each person's CPP, OAS, pensions and accounts on their own return.
struct CoupleChecks {
    let today = Day(2026, 12, 5)

    /// One retired person's side of things, in today's dollars a year.
    struct Someone {
        var name: String
        var birth: Day
        var cpp: Cents
        var cppStart: Int
        var pension: Cents
        /// What's in their registered account, and whether it's a RRIF already or still an RRSP.
        var saved: Cents
        var registration: Registration
        /// Other income a month, from a recurring item.
        var rent: Cents
    }
    // Born on January 1, so each age is a calendar year and the yearly table lines up person by person.
    let alex = Someone(name: "Alex", birth: Day(1958, 1, 1), cpp: 1_500_000, cppStart: 65, pension: 4_000_000,
                       saved: 40_000_000, registration: .rrif, rent: 0)
    let sam = Someone(name: "Sam", birth: Day(1961, 1, 1), cpp: 800_000, cppStart: 70, pension: 0,
                      saved: 10_000_000, registration: .rrsp, rent: 60_000)

    /// A household with no growth or inflation, and more in savings than it spends, so nothing comes out of the
    /// registered accounts but their minimums and no tax is held back. With `partner`, theirs is marked theirs.
    func household(_ you: Someone, _ partner: Someone?, split: Bool = false) -> (data: AppData, accounts: [UUID]) {
        var d = Seed.blank(today: today)
        let chq = d.accounts[0].id
        d.accounts[0].balance = 1_000_000
        d.accounts[0].balanceDate = today
        d.accounts[0].interestRate = 0
        func add(_ name: String, _ kind: AccountKind, _ balance: Cents, _ reg: Registration? = nil, _ owner: Owner? = nil) -> UUID {
            var a = Account(name: name, kind: kind, balance: balance, balanceDate: today)
            a.registration = reg
            a.owner = owner
            a.interestRate = 0
            d.accounts.append(a)
            return a.id
        }
        let savings = add("Savings", .savings, 50_000_000)
        var ids: [UUID] = []
        for (who, owner) in [(you, nil as Owner?), partner.map { ($0, Owner.partner) }].compactMap({ $0 }) {
            ids.append(add("\(who.name)'s \(who.registration.label)", .investment, who.saved, who.registration, owner))
            if who.rent > 0 {
                var r = RecurringRule(name: "\(who.name)'s rent", direction: .income, amount: .fixed(who.rent),
                                      schedule: Schedule(.monthly(.day(1)), start: today), accountID: chq)
                r.owner = owner
                d.rules.append(r)
            }
        }
        func pensions(_ s: Someone) -> [RetirementIncome] {
            s.pension > 0 ? [RetirementIncome(name: "\(s.name)'s pension", annual: s.pension, fromAge: 60)] : []
        }
        var plan = RetirementPlan(birth: you.birth, retireAge: 60, lifeExpectancy: 85, cppAt65: you.cpp, cppStartAge: you.cppStart,
                                  oasStartAge: 65, yearsInCanada: 40, pensions: pensions(you))
        plan.inflation = 0
        plan.moves = AutoMoves(cushion: 500_000, extraInto: savings)
        d.addLivingCosts(200_000, from: today, account: chq, today: today)
        d.addAsNeeded(into: chq, from: [savings] + ids, extra: savings, start: today)
        if let p = partner {
            plan.partner = Partner(name: p.name, birth: p.birth, cppAt65: p.cpp, cppStartAge: p.cppStart, oasStartAge: 65,
                                   yearsInCanada: 40, pensions: pensions(p))
            plan.splitPension = split
        }
        d.retirement = plan
        return (d, ids)
    }

    func run(_ d: AppData) -> (p: Projection, f: RetirementForecast) {
        let plan = d.resolvedRetirement!
        let p = ProjectionEngine.project(d, today: today, months: d.retirementProjectionMonths(plan, today: today), scenario: .expected)
        return (p, d.retirementForecast(plan, today: today, projection: p, scenario: .expected))
    }

    /// What's owed (or refunded, negative) on April 30 for each year.
    func owing(_ p: Projection) -> [Int: Cents] {
        Dictionary(p.items.filter { $0.id.hasPrefix("retire|tax|") }.map { (Int($0.id.dropFirst("retire|tax|".count))!, -$0.amount) },
                   uniquingKeysWith: +)
    }
    func tableTax(_ f: RetirementForecast) -> [Int: Cents] {
        Dictionary(f.years.map { ($0.year, $0.tax) }, uniquingKeysWith: +)
    }

    /// With nothing split, a couple's tax is two single returns: each person's own CPP, OAS, pension, account and
    /// other income, by their own age.
    func twoReturns() {
        let (both, ids) = household(alex, sam)
        let a = run(household(alex, nil).data), p = run(household(sam, nil).data), c = run(both)
        let years = 2027...2040
        let couple = owing(c.p), one = owing(a.p), other = owing(p.p)
        expect(years.allSatisfy { couple[$0] != nil }, "a bill each year")
        for y in years {
            let apart = (one[y] ?? 0) + (other[y] ?? 0)
            expect(abs((couple[y] ?? 0) - apart) <= 2, "\(y): \(couple[y] ?? 0) together, \(apart) as two returns")
        }
        let t = tableTax(c.f), ta = tableTax(a.f), tp = tableTax(p.f)
        for y in years {
            expect(abs((t[y] ?? 0) - (ta[y] ?? 0) - (tp[y] ?? 0)) <= 2, "the year's table, \(y): \(t[y] ?? 0) against \((ta[y] ?? 0) + (tp[y] ?? 0))")
        }
        // Sam's own CPP from 70, under their name; their RRSP's minimum from the year they turn 72, not Alex's.
        let cpp = c.p.items.filter { $0.id.hasPrefix("retire|CPP|partner|") }
        expect(cpp.first?.date == Day(2031, 1, 27) && cpp.first?.name == "Sam's CPP" && cpp.first?.amount == 94_667,
               "Sam's CPP from 70, 42% more: \(String(describing: cpp.first))")
        expect(c.p.items.contains { $0.id.hasPrefix("retire|OAS|partner|") && $0.date == Day(2026, 12, 27) }, "and OAS already")
        let rrsp = c.p.items.filter { $0.id.hasPrefix("retire|draw|\(ids[1])") }
        expect(rrsp.first?.date.year == 2033 && rrsp.allSatisfy { $0.id.hasSuffix("|minimum") }, "Sam's RRSP from Sam's 72: \(String(describing: rrsp.first?.date))")
        let rrif = c.p.items.filter { $0.id.hasPrefix("retire|draw|\(ids[0])") && $0.date.year == 2027 }.reduce(0) { $0 - $1.amount }
        expect(rrif == Cents((40_000_000 / 21.0).rounded()), "Alex's RRIF at 69: \(rrif)")
        expect(!c.p.items.contains { $0.id.hasPrefix("retire|held|") }, "nothing held back on a minimum")

        // On the timeline, Sam's own bars, set where Sam's details are rather than dragged.
        let bars = both.retirementTimeline(both.resolvedRetirement!, today: today, forecast: c.f, projection: c.p)
        let theirs = bars.filter { if case .partner = $0.kind { true } else { false } }
        expect(theirs.map(\.name).sorted() == ["Sam's CPP", "Sam's OAS"], "Sam's bars: \(theirs.map(\.name))")
        expect(theirs.first { $0.name == "Sam's CPP" }?.from == Day(2031, 1, 1) && theirs.allSatisfy { $0.startAges == nil && $0.endAges == nil },
               "from Sam's 70th birthday, and fixed")
        expect(bars.contains { $0.name == "Alex's pension" } && bars.filter { $0.kind == .cpp || $0.kind == .oas }.count == 2, "Alex's own as before")
    }

    /// From 65, pension income can be split: up to half of either's moved to the other, as far as it lowers the tax.
    func pensionSplitting() {
        let t = PayrollTables.year(2026, .alberta)
        let from = 95_323.0
        // One person: their own return and OAS clawback, whatever `split` says.
        let one = RetirementRules.ReturnYear(income: 120_000, pension: 40_000, oas: 9_150, age: 70)
        let alone = RetirementRules.householdTax([one], split: true, clawbackFrom: from, in: t)
        expect(alone.moved == 0 && abs(alone.tax - (t.returnTax(taxable: 120_000, pensionIncome: 40_000, age: 70)
                                                     + min(9_150, (120_000 - from) * 0.15))) < 0.01, "one return")
        // Lopsided: some of the higher income's pension moves over, no more than half, and the total comes down.
        let low = RetirementRules.ReturnYear(income: 15_000, pension: 0, oas: 9_150, age: 66)
        let apart = RetirementRules.householdTax([one, low], split: false, clawbackFrom: from, in: t)
        let split = RetirementRules.householdTax([one, low], split: true, clawbackFrom: from, in: t)
        expect(apart.moved == 0 && split.moved > 0 && split.moved <= 20_000 && split.tax < apart.tax - 1_000,
               "moved \(split.moved): \(split.tax) against \(apart.tax)")
        // The other way round, it moves back.
        let back = RetirementRules.householdTax([low, one], split: true, clawbackFrom: from, in: t)
        expect(abs(back.moved + split.moved) < 1 && abs(back.tax - split.tax) < 0.01, "either way: \(back.moved)")
        // No pension income, nothing to split.
        let pay = RetirementRules.ReturnYear(income: 120_000, age: 60)
        expect(RetirementRules.householdTax([pay, low], split: true, clawbackFrom: from, in: t).moved == 0, "pay isn't split")

        // In the forecast: less tax together than apart, every year, and less than two returns.
        let apartYears = owing(run(household(alex, sam).data).p), splitYears = owing(run(household(alex, sam, split: true).data).p)
        expect((2027...2040).allSatisfy { (splitYears[$0] ?? 0) <= (apartYears[$0] ?? 0) }, "never more")
        let saved = (2027...2040).reduce(0) { $0 + (apartYears[$1] ?? 0) - (splitYears[$1] ?? 0) }
        expect(saved > 1_000_00, "less over the years: \(saved)")
    }

    /// Whose an account is, as the plan has it: half each for a joint one, and yours without a partner.
    func owners() {
        var plan = RetirementPlan(birth: Day(1960, 6, 1))
        expect(plan.returns(.partner).map(\.who) == [0] && plan.returns(.joint).map(\.who) == [0], "no partner: all yours")
        plan.partner = Partner(name: "", birth: Day(1964, 2, 1))
        expect(plan.returns(nil).map(\.who) == [0] && plan.returns(.partner).map(\.who) == [1], "yours and theirs")
        expect(plan.returns(.joint).map(\.who) == [0, 1] && plan.returns(.joint).allSatisfy { $0.share == 0.5 }, "half each")
        expect(plan.firstMinimumYear(.rrsp, owner: .partner, today: today) == 2036 && plan.firstMinimumYear(.rrsp, today: today) == 2032,
               "an RRSP's minimum by its owner's age")
        expect(plan.partnerItem("CPP") == "Your partner's CPP", "a partner with no name")
    }

    /// Only a pension is split and gets the pension income amount: not rent or a part-time job entered beside it.
    func pensionKinds() {
        expect(RetirementIncome(name: "P", annual: 1, fromAge: 65).isPension, "a pension when it's taxed")
        expect(!RetirementIncome(name: "R", annual: 1, fromAge: 65, taxable: false).isPension, "not when it isn't")
        var a = alex, b = sam
        // Nothing in either one's registered account, so the income below is all that could be split.
        a.saved = 0; b.saved = 0
        func owed(_ pension: Bool?, split: Bool) -> Cents {
            var (d, _) = household(a, b, split: split)
            d.retirement?.pensions[0].pension = pension
            let o = owing(run(d).p)
            return (2027...2040).reduce(0) { $0 + (o[$1] ?? 0) }
        }
        let rent = (apart: owed(false, split: false), split: owed(false, split: true))
        let pension = (apart: owed(nil, split: false), split: owed(nil, split: true))
        expect(rent.apart == rent.split, "income that isn't a pension isn't split: \(rent)")
        expect(pension.split < pension.apart - 1_000_00, "a pension is: \(pension)")
        expect(rent.apart > pension.apart, "and only a pension gets the pension income amount: \(rent.apart) \(pension.apart)")
    }

    /// A registered account is one person's: a joint mark left on one counts as yours.
    func jointRegistered() {
        var a = Account(name: "RRIF", kind: .investment, balance: 0, balanceDate: today)
        a.owner = .joint
        expect(a.holder == .joint, "outside a plan, half each")
        a.registration = .rrif
        expect(a.holder == .you, "inside one, yours")
        var (d, ids) = household(alex, sam)
        let mine = owing(run(d).p)
        d.accounts[d.accounts.firstIndex { $0.id == ids[0] }!].owner = .joint
        expect(owing(run(d).p) == mine, "Alex's RRIF marked joint is still Alex's")
    }

    /// The year's table takes your partner's age at the end of the year, as the April 30 bill does: Sam turning 65
    /// in June gets the age amount that year in both.
    func partnerTurns65() {
        var b = sam
        b.birth = Day(1962, 6, 15)
        let c = run(household(alex, b).data)
        let bill = owing(c.p), table = tableTax(c.f)
        for y in 2027...2030 {
            expect(abs((bill[y] ?? 0) - (table[y] ?? 0)) <= 2, "\(y): \(bill[y] ?? 0) billed, \(table[y] ?? 0) in the table")
        }
    }
}

extension CoupleChecks: CheckList {
    static var checks: [Check] {
        [
            ("twoReturns", { CoupleChecks().twoReturns() }),
            ("pensionSplitting", { CoupleChecks().pensionSplitting() }),
            ("owners", { CoupleChecks().owners() }),
            ("pensionKinds", { CoupleChecks().pensionKinds() }),
            ("jointRegistered", { CoupleChecks().jointRegistered() }),
            ("partnerTurns65", { CoupleChecks().partnerTurns65() }),
        ]
    }
}
