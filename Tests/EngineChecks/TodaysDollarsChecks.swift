import Foundation
import FinanceCore

/// Amounts in the plan brought back to today's dollars by its inflation.
struct TodaysDollarsChecks {
    let today = Day(2026, 12, 7)

    /// What inflation makes of a dollar by a day, and an amount brought back from it, rounded to the cent.
    func rule() {
        var plan = Demo.make(today: today).resolvedRetirement!
        plan.inflation = 0.02
        let start = Day(2026, 1, 1), end = Day(2030, 1, 1)   // 1,461 days: four years
        expect(abs(plan.inflationFactor(from: start, to: end) - 1.08243216) < 1e-12, "1.02 to the 4th: \(plan.inflationFactor(from: start, to: end))")
        expect(plan.inTodaysDollars(108_243, on: end, today: start) == 100_000, "rounded, not cut to 99,999")
        expect(plan.inTodaysDollars(-108_243, on: end, today: start) == -100_000, "the same below zero")
        expect(plan.inflationFactor(from: start, to: start) == 1, "today")
        expect(plan.inflationFactor(from: end, to: start) == 1 && plan.inTodaysDollars(108_243, on: start, today: end) == 108_243, "a day past")
        plan.inflation = 0
        expect(plan.inflationFactor(from: start, to: end) == 1, "no inflation")
    }

    /// Years are counted one way and grown one way everywhere: four years from 1 Jan 2026 is 1,461 days, and the home
    /// sale's proceeds in today's dollars and the first month's rent after it go by the plan's inflation factor.
    func oneGrowthRule() {
        let start = Day(2026, 1, 1), end = Day(2030, 1, 1)
        expect(start.years(until: end) == 4 && end.years(until: start) == -4, "\(start.years(until: end))")
        expect(start.growth(1.02, until: end) == pow(1.02, 4) && end.growth(1.02, until: start) == 1, "1.02 to the 4th")
        var d = Demo.make(today: today)
        d.moveTimeline(.homeSale, .start, toAge: 42)
        let plan = d.resolvedRetirement!
        let o = d.homeSaleOutcome(plan, today: today, scenario: .expected)!
        expect(o.proceedsToday == plan.inTodaysDollars(o.proceeds, on: o.date, today: today), "proceeds today \(o.proceedsToday)")
        let rent = ProjectionEngine.project(d, today: today, months: 36).items.first { $0.name == "Rent" }
        let monthly = Double(plan.homeSale!.rentMonthly)
        let grown = rent.map { -Cents((monthly * plan.inflationFactor(from: today, to: $0.date)).rounded()) }
        expect(rent != nil && rent?.amount == grown, "rent \(String(describing: rent?.amount))")
    }

    /// The demo plan's figures to the cent: its gaps, the questions playing it asks with what each answer does, a few of
    /// the forecast's years, and its timeline. Some are rounded to the cent and some have the part cent dropped, so a
    /// change to either shows here.
    func planFigures() {
        var told: [String] = []
        func gaps(_ d: AppData, _ p: Projection) {
            for g in d.planGaps(d.resolvedRetirement!, today: today, projection: p) {
                told.append("gap \(g.kind) \(g.name) \(g.from) to \(g.to): \(g.monthly) a month, most \(g.most)")
            }
        }
        func question(_ d: AppData, _ p: Projection) {
            guard let q = d.nextPlayQuestion(today: today, projection: p) else { told.append("no question"); return }
            told.append("\(q.kind) \(q.date): \(q.monthly), \(q.amount)")
            for o in d.playOptions(q, today: today, projection: p) {
                told.append("- \(o.account.name) holds \(o.holds)" + (q.kind == .short
                    ? ", first \(o.first) (\(o.firstHeld)), monthly \(o.monthly) (\(o.held))" : ", later \(o.later)"))
            }
        }

        // Played over: extra piles up first, then the everyday account comes up short.
        var d = Demo.make(today: today)
        d.startPlayOver()
        var p = d.playProjection(today: today)!
        gaps(d, p)
        question(d, p)
        d = AppStates.playToShort.make(today)!
        question(d, d.playProjection(today: today)!)

        // As the demo comes, with a windfall to ask about.
        d = Demo.make(today: today)
        let plan = d.resolvedRetirement!
        p = d.playProjection(today: today)!
        let f = d.retirementForecast(plan, today: today, projection: p, scenario: .expected)
        for y in f.years where [plan.age(on: today) + 1, 65, 72, 90].contains(y.age) {
            told.append("at \(y.age): work \(y.work), CPP \(y.cpp), OAS \(y.oas), pensions \(y.pensions), savings \(y.savings), tax \(y.tax), "
                        + "spending \(y.spending), balance \(y.balance), cash \(y.cash)")
        }
        let bars = d.retirementTimeline(plan, today: today, forecast: f, projection: p)
        for b in bars where ["Bow Valley Health", "CPP", "Cloud storage", "Enmax", "Mortgage"].contains(b.name) { told.append("bar \(b.name): \(b.monthly)") }
        d.rules.append(RecurringRule(name: "Windfall", direction: .income, amount: .fixed(30_000_000),
                                     schedule: Schedule(.once(Day(2031, 12, 15)), start: Day(2031, 12, 15)), accountID: d.everydayAccount(plan)!.id))
        question(d, d.playProjection(today: today)!)

        let expected = """
            gap piling Everyday Chequing 2029-06-01 to 2049-04-30: 190000 a month, most 45728604
            gap short Everyday Chequing 2055-03-01 to 2080-04-30: 460000 a month, most 86469000
            extra 2029-06-01: 190000, 0
            - High-Interest Savings holds 2170582, later 33004964
            - TFSA holds 6599024, later 46859925
            - RRSP holds 5180250, later 39949114
            - Group RRSP holds 4944938, later 47784789
            - Wealthsimple Cash holds 255426, later 27040904
            short 2049-06-01: 715000, 0
            - High-Interest Savings holds 67451366, first 803050 (0), monthly 723325 (0)
            - Wealthsimple Cash holds 264326, first 264326 (0), monthly 0 (0)
            - RRSP holds 10942395, first 1147215 (344164), monthly 907059 (205369)
            - Group RRSP holds 32093059, first 1147215 (344164), monthly 997408 (233694)
            - TFSA holds 26110461, first 803050 (0), monthly 723325 (0)
            at 40: work 13774562, CPP 0, OAS 0, pensions 0, savings 0, tax 3122370, spending 8410345, balance 14328067, cash -16108
            at 65: work 0, CPP 1809180, OAS 0, pensions 378739, savings 6831942, tax 0, spending 9007345, balance 119422553, cash 596627
            at 72: work 0, CPP 1809180, OAS 1046760, pensions 327473, savings 6111300, tax 838935, spending 8950290, balance 98188156, cash 598257
            at 90: work 0, CPP 1809180, OAS 1151436, pensions 225270, savings 8060417, tax 66719, spending 11346124, balance 87884239, cash 579883
            bar Bow Valley Health: 263234
            bar CPP: 150765
            bar Enmax: 23928
            bar Cloud storage: 395
            bar Mortgage: 214860
            lump 2032-01-01: 27015273, 30015783
            - High-Interest Savings holds 37895165, later 40927641
            - TFSA holds 8676603, later 39909745
            - RRSP holds 5705827, later 36462390
            - Group RRSP holds 7477918, later 38925274
            - Wealthsimple Cash holds 256564, later 29767996
            """.split(separator: "\n").map(String.init)
        for (got, want) in zip(told, expected) { expect(got == want, "was \(want), now \(got)") }
        expect(told.count == expected.count, "\(told.count) figures, not \(expected.count)")
    }
}

extension TodaysDollarsChecks: CheckList {
    static var checks: [Check] {
        [
            ("rule", { TodaysDollarsChecks().rule() }),
            ("oneGrowthRule", { TodaysDollarsChecks().oneGrowthRule() }),
            ("planFigures", { TodaysDollarsChecks().planFigures() }),
        ]
    }
}
