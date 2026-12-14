import Foundation
import FinanceCore

/// GIS and the provincial supplements for seniors with low income.
struct SeniorsChecks {
    let couple = CoupleChecks()

    /// The formulas against rows of Ontario's GAINS rate tables for October to December 2026 (ages 65 to 74), which
    /// list GIS and GAINS a month by the year's private income. The Act rounds each part down to whole steps and the
    /// formulas here don't, so each part can be off by up to a dollar.
    func formulas() {
        typealias S = SeniorsSupplements
        func near(_ a: Double, _ b: Double, _ what: String) { expect(abs(a - b) <= 1.5, "\(what): \(a) against \(b)") }
        // Single.
        for (income, gis, gains) in [(0.0, 1_138.90, 92.0), (1_008, 1_096.90, 71), (2_016, 1_054.90, 50), (5_016, 867.90, 0),
                                     (10_016, 554.90, 0), (14_016, 378.49, 0), (23_016, 3.49, 0), (23_112, 0, 0)] {
            let g = S.gis(income: income, .single)
            near(g, gis, "GIS single at \(income)")
            near(S.provincial(.ontario, income: income, albertaIncome: income, .single, gis: g)?.monthly ?? 0, gains, "GAINS single at \(income)")
        }
        // A couple both on OAS: each.
        for (income, gis, gains) in [(2_016.0, 643.56, 71.0), (6_016, 539.56, 29.5), (8_016, 477.56, 8.5), (20_016, 218.57, 0),
                                     (29_664, 17.57, 0), (30_528, 0, 0)] {
            let g = S.gis(income: income, .both)
            near(g, gis, "GIS for each of a couple at \(income)")
            near(S.provincial(.ontario, income: income, albertaIncome: income, .both, gis: g)?.monthly ?? 0, gains, "GAINS each at \(income)")
        }
        // One on OAS, the partner not.
        for (income, gis, gains) in [(6_016.0, 1_117.90, 92.0), (12_192, 990.90, 60.5), (16_656, 851.90, 14), (24_192, 649.49, 0),
                                     (50_016, 111.49, 0)] {
            let g = S.gis(income: income, .one)
            near(g, gis, "GIS for one of a couple at \(income)")
            near(S.provincial(.ontario, income: income, albertaIncome: income, .one, gis: g)?.monthly ?? 0, gains, "GAINS for one at \(income)")
        }
        expect(S.payExempt(3_000) == 3_000 && S.payExempt(8_000) == 6_500 && S.payExempt(40_000) == 10_000, "pay that doesn't count")
        // Alberta: from the yearly maximum, by its own income; Saskatchewan: in a straight line to its zero.
        near(S.provincial(.alberta, income: 0, albertaIncome: 10_000, .single, gis: 0)!.monthly, (3_946 - 1_714) / 12, "ASB single")
        near(S.provincial(.alberta, income: 0, albertaIncome: 0, .both, gis: 0)!.monthly, 5_918 / 24, "ASB each of a couple")
        expect(S.provincial(.alberta, income: 0, albertaIncome: 0, .one, gis: 1_000) == nil, "ASB with a younger partner isn't built")
        near(S.provincial(.saskatchewan, income: 2_280, albertaIncome: 0, .single, gis: 500)!.monthly, 180, "SIP half way")
        expect(S.provincial(.saskatchewan, income: 2_280, albertaIncome: 0, .single, gis: 0) == nil, "SIP needs GIS")
        expect(S.provincial(.britishColumbia, income: 0, albertaIncome: 0, .single, gis: 1_000) == nil, "not built elsewhere")
    }

    /// In the forecast: paid monthly with OAS to whoever gets it, by the year before's income, and not taxed.
    func inTheForecast() {
        // Sam alone in Ontario: OAS now, $600 a month in rent, CPP from 70 (2031), an RRSP's minimum from 72 (2033).
        var (d, _) = couple.household(couple.sam, nil)
        d.settings.province = .ontario
        let (p, f) = couple.run(d)
        func paid(_ prefix: String, _ y: Int, _ m: Int) -> Cents? { p.items.first { $0.id.hasPrefix(prefix) && $0.date == Day(y, m, 27) }?.amount }
        func cents(_ monthly: Double) -> Cents { Cents((monthly * 100).rounded()) }
        // The first year by its own scheduled income: the rent. GAINS is gone by then.
        let first = SeniorsSupplements.gis(income: 7_200, .single)
        expect(paid("retire|GIS|", 2027, 1) == cents(first) && paid("retire|GIS|", 2028, 6) == cents(first), "GIS on \(7_200): \(String(describing: paid("retire|GIS|", 2027, 1)))")
        expect(!p.items.contains { $0.id.hasPrefix("retire|Supplement|") }, "no GAINS at that income")
        // 2032 goes by 2031's: the rent and a year of CPP.
        let cpp = p.items.filter { $0.id.hasPrefix("retire|CPP|") && $0.date.year == 2031 }.reduce(0) { $0 + $1.amount }
        expect(paid("retire|GIS|", 2032, 3) == cents(SeniorsSupplements.gis(income: 7_200 + Double(cpp) / 100, .single)), "less once CPP's in")
        let year = f.years.first { $0.year == 2028 }!
        expect(year.supplements == cents(first) * 12 && year.total == year.work + year.cpp + year.oas + year.pensions + year.supplements + year.savings,
               "in the year's table: \(year.supplements)")
        // Not taxed: the year's tax is the tax on OAS and the rent alone.
        let t = PayrollTables.year(2026, .ontario)
        let oas = Double(year.oas) / 100
        expect(abs(Double(year.tax) / 100 - t.returnTax(taxable: oas + 7_200, pensionIncome: 0, age: year.age)) < 0.02, "GIS isn't taxed")

        // Pat in Ontario with only OAS and $100 a month: GIS near the top, and GAINS.
        var pat = couple.sam
        pat.name = "Pat"; pat.rent = 10_000; pat.cpp = 0; pat.saved = 0
        var (q, _) = couple.household(pat, nil)
        q.settings.province = .ontario
        let pp = couple.run(q).p
        let g = SeniorsSupplements.gis(income: 1_200, .single)
        expect(pp.items.contains { $0.id == "retire|GIS|2027-02-27" && $0.amount == cents(g) && $0.name == "GIS" }, "GIS for Pat")
        expect(pp.items.contains { $0.id == "retire|Supplement|2027-02-27" && $0.amount == cents(92 - 100.0 / 4) && $0.name == "Ontario GAINS" },
               "GAINS for Pat")

        // A couple in Alberta with OAS and nothing else: each gets the couple rate, and half the couple's ASB.
        var lee = pat, kim = pat
        lee.name = "Lee"; lee.rent = 0; lee.birth = Day(1955, 1, 1)
        kim.name = "Kim"; kim.rent = 0; kim.birth = Day(1956, 1, 1)
        var (c, _) = couple.household(lee, kim)
        c.settings.province = .alberta
        let cp = couple.run(c).p
        for prefix in ["retire|GIS|2027-03-27", "retire|GIS|partner|2027-03-27"] {
            expect(cp.items.contains { $0.id == prefix && $0.amount == cents(685.56) }, "\(prefix): the couple rate")
        }
        expect(cp.items.contains { $0.id == "retire|Supplement|partner|2027-03-27" && $0.amount == cents(5_918.0 / 24) && $0.name == "Kim's Alberta Seniors Benefit" },
               "half the couple's ASB each")

        // Kim not 65 yet: Lee gets GIS as one pensioner, and no ASB; Kim gets nothing until OAS starts.
        kim.birth = Day(1965, 6, 1)
        (c, _) = couple.household(lee, kim)
        c.settings.province = .alberta
        let yp = couple.run(c).p
        expect(yp.items.contains { $0.id == "retire|GIS|2027-03-27" && $0.amount == cents(SeniorsSupplements.gis(income: 0, .one)) }, "Lee as one pensioner")
        expect(!yp.items.contains { $0.id.hasPrefix("retire|GIS|partner|") && $0.date < Day(2030, 6, 1) }, "nothing for Kim before 65")
        expect(!yp.items.contains { $0.id.hasPrefix("retire|Supplement|") && $0.date < Day(2030, 6, 1) }, "no ASB while one isn't a senior")
        expect(yp.items.contains { $0.id == "retire|GIS|partner|2030-06-27" }, "Kim's from the month Kim turns 65")
    }

    /// After the first year, GIS goes by the year before as the forecast has it: a RRIF's minimum that year counts.
    func yearAfter() {
        var pat = couple.sam
        pat.name = "Pat"; pat.rent = 10_000; pat.cpp = 0; pat.registration = .rrif
        var (q, ids) = couple.household(pat, nil)
        q.settings.province = .ontario
        let p = couple.run(q).p
        func paid(_ y: Int, _ m: Int) -> Cents? { p.items.first { $0.id == "retire|GIS|\(Day(y, m, 27))" }?.amount }
        let minimum = p.items.filter { $0.id.hasPrefix("retire|draw|\(ids[0])") && $0.date.year == 2027 }.reduce(0) { $0 - $1.amount }
        expect(minimum == Cents((10_000_000 / 24.0).rounded()), "Pat's RRIF minimum at 66: \(minimum)")
        let first = SeniorsSupplements.gis(income: 1_200, .single)
        let second = SeniorsSupplements.gis(income: 1_200 + Double(minimum) / 100, .single)
        expect(paid(2027, 3) == Cents((first * 100).rounded()), "2027 by the rent alone: \(String(describing: paid(2027, 3)))")
        expect(paid(2028, 3) == Cents((second * 100).rounded()) && second < first, "2028 by 2027's, with the minimum: \(String(describing: paid(2028, 3)))")
    }

    /// The first year's GIS goes by all of next year's scheduled income, however far ahead the forecast runs: a
    /// 12-month forecast doesn't reach the end of next year.
    func anyHorizon() {
        var pat = couple.sam
        pat.name = "Pat"; pat.rent = 0; pat.cpp = 0; pat.saved = 0; pat.pension = 3_000_000
        var (d, _) = couple.household(pat, nil)
        d.settings.province = .ontario
        for today in [Day(2027, 1, 5), Day(2027, 3, 5), Day(2027, 6, 5)] {
            for i in d.accounts.indices { d.accounts[i].balanceDate = today }
            let usual = ProjectionEngine.project(d, today: today)
            let long = ProjectionEngine.project(d, today: today, months: 120)
            let on = Day(today.year, today.month, 27)
            func gis(_ p: Projection) -> Cents { p.items.first { $0.id == "retire|GIS|\(on)" }?.amount ?? 0 }
            expect(gis(usual) == 0 && gis(long) == 0, "GIS on \(on): \(gis(usual)) over 12 months, \(gis(long)) over 120")
        }
    }
}

extension SeniorsChecks: CheckList {
    static var checks: [Check] {
        [
            ("formulas", { SeniorsChecks().formulas() }),
            ("inTheForecast", { SeniorsChecks().inTheForecast() }),
            ("yearAfter", { SeniorsChecks().yearAfter() }),
            ("anyHorizon", { SeniorsChecks().anyHorizon() }),
        ]
    }
}
