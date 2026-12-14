import Foundation
import FinanceCore

/// Income tax for every province and territory but Quebec, from T4127's tables and its step 5 rules. The expected
/// figures are worked by hand from the formulas, with made-up incomes.
struct ProvincialTaxChecks {
    func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.005 }

    /// Each year has all twelve, with brackets that hold together: each constant is what the rates and thresholds
    /// make it (T4127 rounds it to the dollar), so a figure typed wrong shows up here.
    func tablesHoldTogether() {
        let built = Set(Province.allCases.filter(\.rulesBuilt))
        expect(built == Set(Province.allCases).subtracting([.quebec]), "all but Quebec")
        for y in [2026, 2027] {
            let t = PayrollTables.year(y, .alberta)
            expect(Set(t.provinces.keys) == built, "\(y): \(t.provinces.keys.map(\.rawValue).sorted())")
            var tables = t.provinces.map { ("\(y) \($0.key.rawValue)", $0.value) }
            for w in t.withheld { tables += w.provinces.map { ("\(y) \($0.key.rawValue) from \(w.from)", $0.value) } }
            for (name, p) in tables {
                expect(p.thresholds.count == p.rates.count && p.rates.count == p.k.count, name)
                expect(p.thresholds.first == 0 && p.k.first == 0 && zip(p.thresholds, p.thresholds.dropFirst()).allSatisfy { $0 < $1 }, name)
                for i in p.rates.indices.dropFirst() {
                    let k = p.k[i - 1] + (p.rates[i] - p.rates[i - 1]) * p.thresholds[i]
                    expect(abs(k - p.k[i]) <= 1, "\(name) bracket \(i + 1): \(p.k[i]), the rates make \(k)")
                }
            }
            let fed = zip(t.fedRates.indices.dropFirst(), t.fedK.dropFirst())
            expect(fed.allSatisfy { i, k in abs(t.fedK[i - 1] + (t.fedRates[i] - t.fedRates[i - 1]) * t.fedThresholds[i] - k) <= 1 }, "\(y) federal")
        }
    }

    /// Ontario: the health premium on taxable income, the surtax on basic tax, and the reduction for low incomes.
    func ontario() {
        let t = PayrollTables.year(2027, .ontario)
        // $60,000: Ontario's second bracket (the federal first: it starts at $60,044), the $600 premium, no surtax,
        // no reduction.
        var r = t.annualTax(taxable: 60_000, cppBase: 2_700, ei: 984, employment: 60_000)
        expect(close(r.federal, 5_305.58) && close(r.provincial, 2_978.2775), "\(r)")
        // $20,000: the reduction takes all of it, and no premium at $20,000.
        r = t.annualTax(taxable: 20_000, cppBase: 900, ei: 300, employment: 20_000)
        expect(r.provincial == 0, "\(r)")
        // $30,000: a $300 premium, and the reduction gone (twice $306 is less than the tax).
        r = t.annualTax(taxable: 30_000, cppBase: 1_300, ei: 450, employment: 30_000)
        expect(close(r.provincial, 1_056.9445), "\(r)")
        // $200,000: both steps of the surtax and the $750 premium.
        r = t.annualTax(taxable: 200_000, cppBase: 3_477, ei: 1_161.12, employment: 200_000)
        expect(close(r.provincial, 24_043.9473), "\(r)")
        expect(PayrollTables.year(2027, .ontario).taxedBy == .ontario)
    }

    /// British Columbia: its tax reduction, part of it between $25,570 and $44,952 and none above.
    func britishColumbia() {
        let t = PayrollTables.year(2027, .britishColumbia)
        var r = t.annualTax(taxable: 30_000, cppBase: 1_300, ei: 450, employment: 30_000)
        expect(close(r.provincial, 309.612), "\(r)")
        r = t.annualTax(taxable: 50_000, cppBase: 2_300, ei: 820, employment: 50_000)
        expect(close(r.provincial, 1_885.184), "\(r)")
    }

    /// Manitoba's basic amount phases out from $200,000 to nothing at $400,000; Yukon's is the federal one, and it
    /// has the Canada employment credit too.
    func basicAmounts() {
        guard let mb = PayrollTables.year(2027, .manitoba).provinces[.manitoba] else { return expect(false, "Manitoba") }
        expect(mb.basicAmount(income: 150_000, federal: 0) == 15_780 && mb.basicAmount(income: 300_000, federal: 0) == 7_890)
        expect(mb.basicAmount(income: 250_001, federal: 0) == 11_834.92 && mb.basicAmount(income: 450_000, federal: 0) == 0)
        let yt = PayrollTables.year(2027, .yukon)
        let r = yt.annualTax(taxable: 60_000, cppBase: 2_700, ei: 984, employment: 60_000)
        expect(close(r.provincial, 2_425.408), "all in Yukon's first bracket: \(r)")
        expect(yt.provinces[.yukon]?.basicAmount(income: 60_000, federal: yt.bpaf(income: 60_000)) == 16_879)
    }

    /// The year's tax uses its figures; pay is withheld with what was in force on its date. In 2026 British Columbia,
    /// Newfoundland and Labrador and Prince Edward Island changed in July, with prorated figures from then.
    func withheldMidYear() {
        func bc(_ t: PayrollTables) -> ProvincialTables { t.provinces[.britishColumbia]! }
        let spring = PayrollTables.withholding(on: Day(2026, 3, 13), .britishColumbia)
        let fall = PayrollTables.withholding(on: Day(2026, 7, 1), .britishColumbia)
        let year = PayrollTables.year(2026, .britishColumbia)
        expect(bc(spring).lowest == 0.0506 && bc(fall).lowest == 0.0614 && bc(year).lowest == 0.056)
        expect(PayrollTables.withholding(on: Day(2026, 6, 30), .britishColumbia).provinces[.britishColumbia]!.lowest == 0.0506, "June is the first half")
        // The reduction: $575 before July, $805 after, $690 for the year.
        let low = { (t: PayrollTables) in t.annualTax(taxable: 20_000, cppBase: 0, ei: 0, employment: 20_000).provincial }
        expect(low(spring) == 0 && low(fall) == 0 && low(year) == 0, "small enough for the reduction to take all of it")
        let at = { (t: PayrollTables) in t.annualTax(taxable: 42_000, cppBase: 0, ei: 0, employment: 42_000).provincial }
        expect(close(at(spring), 0.0506 * 42_000 - 0.0506 * 13_216), "above $41,722 there was none before July: \(at(spring))")
        expect(close(at(fall), 0.0614 * 42_000 - 0.0614 * 13_216 - (805 - 16_430 * 0.0356)), "\(at(fall))")

        let nl = { (d: Day) -> ProvincialTables.BasicAmount? in PayrollTables.withholding(on: d, .newfoundlandAndLabrador).provinces[.newfoundlandAndLabrador]?.basic }
        if case .fixed(let a)? = nl(Day(2026, 1, 15)), case .fixed(let b)? = nl(Day(2026, 12, 15)),
           case .fixed(let c)? = PayrollTables.year(2026, .alberta).provinces[.newfoundlandAndLabrador]?.basic {
            expect(a == 11_188 && b == 15_000 && c == 13_094, "\(a) \(b) \(c)")
        } else { expect(false, "Newfoundland and Labrador's basic amount") }
        let pe = { (d: Day) in PayrollTables.withholding(on: d, .princeEdwardIsland).provinces[.princeEdwardIsland]!.rates }
        expect(pe(Day(2026, 2, 1)).count == 5 && pe(Day(2026, 8, 1)).last == 0.21 && PayrollTables.year(2026, .alberta).provinces[.princeEdwardIsland]!.rates.last == 0.20)

        // The rest are the same all year, and 2027 has no part-year figures; nor does a year that isn't out yet.
        let on = PayrollTables.withholding(on: Day(2026, 2, 1), .ontario).annualTax(taxable: 60_000, cppBase: 2_700, ei: 984, employment: 60_000)
        expect(on == PayrollTables.year(2026, .ontario).annualTax(taxable: 60_000, cppBase: 2_700, ei: 984, employment: 60_000))
        expect(PayrollTables.year(2027, .alberta).withheld.isEmpty)
        expect(bc(PayrollTables.withholding(on: Day(2028, 3, 1), .britishColumbia)).lowest == 0.056, "carried forward from 2027")
    }

    /// Quebec's own tax isn't built: it gets Alberta's, and says whose it is. The EI credit is under both maximums,
    /// since Quebec's is lower.
    func quebecGetsAlbertas() {
        let qc = PayrollTables.year(2027, .quebec), ab = PayrollTables.year(2027, .alberta)
        expect(qc.taxedBy == .alberta)
        expect(qc.annualTax(taxable: 60_000, cppBase: 2_700, ei: 900, employment: 60_000) == ab.annualTax(taxable: 60_000, cppBase: 2_700, ei: 900, employment: 60_000))
    }

    /// The same pay comes out different by province, and what's withheld follows the household's.
    func payFollowsTheProvince() {
        let pay = { (p: Province) in
            PayrollEngine.statutory(gross: 300_000, benefits: 0, insurable: 0, rrsp: 0, ytd: PayYearToDate(), periods: 24,
                                    tables: .withholding(on: Day(2027, 1, 15), p)).tax
        }
        let all = Dictionary(uniqueKeysWithValues: Province.allCases.filter(\.rulesBuilt).map { ($0, pay($0)) })
        expect(Set(all.values).count == all.count, "each province's own: \(all.map { "\($0.key.rawValue) \($0.value)" }.sorted())")
        // Lowest and highest on $72,000 a year: Nunavut and Nova Scotia.
        expect(all.min { $0.value < $1.value }?.key == .nunavut, "\(all)")
        expect(all.max { $0.value < $1.value }?.key == .novaScotia, "\(all)")
    }

    /// Pays checked against the CRA's Payroll Deductions Online Calculator (PDOC, version of December 3, 2026):
    /// made-up salaries paid twice a month, the first pay of the year, claim code 1. Federal and provincial tax, CPP
    /// and EI each matched to the cent; CPP2 is nothing on all of them.
    func matchesTheCRACalculator() {
        func check(_ p: Province, _ day: Day, _ gross: Cents, fed: Cents, prov: Cents, cpp: Cents, ei: Cents, within: Cents = 0) {
            let r = PayrollEngine.statutory(gross: gross, benefits: 0, insurable: 0, rrsp: 0, ytd: PayYearToDate(), periods: 24,
                                            tables: .withholding(on: day, p))
            expect(abs(r.tax - (fed + prov)) <= within && r.cpp == cpp && r.cpp2 == 0 && r.ei == ei,
                   "\(p.rawValue) \(day) \(Money.format(gross)): tax \(r.tax) for \(fed + prov), CPP \(r.cpp) for \(cpp), EI \(r.ei) for \(ei)")
        }
        // January 15, 2027, at $1,250, $3,000 and $9,000 a pay. Federal tax, CPP and EI are the same everywhere.
        let pays: [Cents] = [125_000, 300_000, 900_000]
        let fed: [Cents] = [5_580, 31_333, 178_273], cpp: [Cents] = [6_349, 16_411, 50_911], ei: [Cents] = [2_050, 4_920, 14_760]
        let provincial: [Province: [Cents]] = [
            .alberta: [1_586, 15_301, 80_382], .britishColumbia: [1_189, 14_358, 90_001], .manitoba: [5_492, 24_978, 123_168],
            .newBrunswick: [5_470, 24_089, 118_220], .newfoundlandAndLabrador: [4_527, 24_715, 121_438],
            .novaScotia: [5_726, 30_561, 140_885], .northwestTerritories: [2_289, 13_762, 83_413], .nunavut: [1_302, 9_544, 62_255],
            .ontario: [4_348, 16_570, 111_775], .princeEdwardIsland: [5_140, 27_445, 135_189], .saskatchewan: [2_876, 21_182, 99_836],
            .yukon: [2_551, 14_150, 77_324],
        ]
        expect(Set(provincial.keys) == Set(Province.allCases.filter(\.rulesBuilt)), "every province and territory with its own tax")
        for (p, figures) in provincial {
            for i in pays.indices { check(p, Day(2027, 1, 15), pays[i], fed: fed[i], prov: figures[i], cpp: cpp[i], ei: ei[i]) }
        }
        // 2026, before and after July's changes in British Columbia, Newfoundland and Labrador and Prince Edward Island.
        let dec = Day(2026, 12, 15), mar = Day(2026, 3, 13)
        check(.britishColumbia, dec, 300_000, fed: 31_959, prov: 15_069, cpp: 16_982, ei: 4_890)
        check(.newfoundlandAndLabrador, dec, 300_000, fed: 31_959, prov: 25_217, cpp: 16_982, ei: 4_890)
        check(.princeEdwardIsland, dec, 300_000, fed: 31_959, prov: 27_406, cpp: 16_982, ei: 4_890)
        check(.ontario, dec, 300_000, fed: 31_959, prov: 16_798, cpp: 16_982, ei: 4_890)
        // A cent apart: the calculator rounds the pay's total tax where the app rounds each part, which matches
        // more statements (`PayrollEngine.statutory`).
        check(.princeEdwardIsland, dec, 900_000, fed: 180_296, prov: 135_766, cpp: 52_682, ei: 14_670, within: 1)
        check(.britishColumbia, dec, 125_000, fed: 5_822, prov: 1_029, cpp: 6_570, ei: 2_038)
        check(.britishColumbia, mar, 125_000, fed: 5_822, prov: 1_325, cpp: 6_570, ei: 2_038)
        check(.newfoundlandAndLabrador, mar, 300_000, fed: 31_959, prov: 26_598, cpp: 16_982, ei: 4_890)
        check(.princeEdwardIsland, mar, 900_000, fed: 180_296, prov: 134_626, cpp: 52_682, ei: 14_670)
        // Between $142,250 and $142,520 a year, where the top bracket started before July.
        check(.princeEdwardIsland, mar, 599_179, fed: 98_415, prov: 78_041, cpp: 34_783, ei: 9_767)
    }

    /// Tax in retirement: the age amount from 65, cut above an income, and the pension income amount, in each
    /// province's own rules. Figures worked out by hand from the 2026 TD1 forms and T4127.
    func seniorsCredits() {
        for y in [2026, 2027] {
            let t = PayrollTables.year(y, .alberta)
            expect(Set(t.seniors.provinces.keys) == Set(t.provinces.keys), "\(y): every province's seniors' amounts")
        }
        let ab = PayrollTables.year(2026, .alberta).seniors.provinces[.alberta]!
        expect(ab.claim(income: 40_000, pensionIncome: 5_000, age: 66) == 6_345 + 1_753, "the full age and pension amounts")
        expect(abs(ab.claim(income: 60_000, pensionIncome: 5_000, age: 66) - (6_345 - 0.15 * 12_766 + 1_753)) < 0.001, "the age amount cut")
        expect(ab.claim(income: 40_000, pensionIncome: 500, age: 64) == 500, "before 65 only the pension amount, up to the pension")
        let sk = PayrollTables.year(2026, .saskatchewan).seniors.provinces[.saskatchewan]!
        expect(sk.claim(income: 200_000, pensionIncome: 0, age: 65) == 2_569 && sk.claim(income: 20_000, pensionIncome: 0, age: 64) == 0,
               "Saskatchewan's senior supplementary amount whatever the income, from 65")

        func tax(_ p: Province, _ income: Double, pension: Double, age: Int) -> Double {
            PayrollTables.year(2026, p).returnTax(taxable: income, pensionIncome: pension, age: age)
        }
        // Ontario, 70, $40,000 with $10,000 of it a pension. Federal: 14% of $40,000 less 14% of $16,452 + $9,208 +
        // $2,000 = $1,727.60. Ontario: 5.05% of $40,000 less 5.05% of $12,989 + $6,342 + $1,796 = $953.0865, no
        // surtax, the health premium of $450, and no reduction at that tax.
        expect(abs(tax(.ontario, 40_000, pension: 10_000, age: 70) - (1_727.60 + 953.0865 + 450)) < 0.001, "Ontario: \(tax(.ontario, 40_000, pension: 10_000, age: 70))")
        // Alberta, 70, $45,000 with a pension: $2,427.60 federal; 8% of $45,000 less 8% of $22,769 + $6,345 + $1,753.
        expect(abs(tax(.alberta, 45_000, pension: 10_000, age: 70) - (2_427.60 + 1_130.64)) < 0.001, "Alberta: \(tax(.alberta, 45_000, pension: 10_000, age: 70))")
        // Saskatchewan, 66, $50,000 and no pension: the federal age amount cut to $8,672.80; Saskatchewan's to
        // $4,990.05, and the supplementary $2,569 on top.
        let fed = 7_000 - 0.14 * (16_452 + 8_672.80), skTax = 5_250 - 0.105 * (20_381 + 4_990.05 + 2_569)
        expect(abs(tax(.saskatchewan, 50_000, pension: 0, age: 66) - (fed + skTax)) < 0.001, "Saskatchewan: \(tax(.saskatchewan, 50_000, pension: 0, age: 66))")
        // At 64 the same income pays more; Quebec is worked out as Alberta.
        expect(tax(.saskatchewan, 50_000, pension: 0, age: 64) > tax(.saskatchewan, 50_000, pension: 0, age: 66))
        expect(tax(.quebec, 45_000, pension: 10_000, age: 70) == tax(.alberta, 45_000, pension: 10_000, age: 70))
        expect(tax(.nunavut, 0, pension: 0, age: 70) == 0 && tax(.ontario, 15_000, pension: 0, age: 70) == 0, "nothing on a low income")
    }
}

extension ProvincialTaxChecks: CheckList {
    static var checks: [Check] {
        [
            ("tablesHoldTogether", { ProvincialTaxChecks().tablesHoldTogether() }),
            ("ontario", { ProvincialTaxChecks().ontario() }),
            ("britishColumbia", { ProvincialTaxChecks().britishColumbia() }),
            ("basicAmounts", { ProvincialTaxChecks().basicAmounts() }),
            ("withheldMidYear", { ProvincialTaxChecks().withheldMidYear() }),
            ("quebecGetsAlbertas", { ProvincialTaxChecks().quebecGetsAlbertas() }),
            ("payFollowsTheProvince", { ProvincialTaxChecks().payFollowsTheProvince() }),
            ("matchesTheCRACalculator", { ProvincialTaxChecks().matchesTheCRACalculator() }),
            ("seniorsCredits", { ProvincialTaxChecks().seniorsCredits() }),
        ]
    }
}
