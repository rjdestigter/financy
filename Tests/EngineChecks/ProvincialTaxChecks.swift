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

    /// Quebec's own tax isn't built: it gets Alberta's, and says whose it is.
    func quebecGetsAlbertas() {
        let qc = PayrollTables.year(2027, .quebec), ab = PayrollTables.year(2027, .alberta)
        expect(qc.taxedBy == .alberta)
        expect(qc.annualTax(taxable: 60_000, cppBase: 2_700, ei: 984, employment: 60_000) == ab.annualTax(taxable: 60_000, cppBase: 2_700, ei: 984, employment: 60_000))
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
}
