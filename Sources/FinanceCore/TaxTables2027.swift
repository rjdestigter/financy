import Foundation

// 2027 payroll tables, from T4127 Payroll Deductions Formulas, 124th edition, effective January 1, 2027 (tables 8.1
// to 8.7 and chapter 4). British Columbia's brackets and amounts stay at 2026's: it paused indexing for 2027 to 2030.
extension PayrollTables {
    static let y2027 = PayrollTables(
        year: 2027,
        fedThresholds: [0, 60_044, 120_088, 186_157, 265_203], fedRates: [0.14, 0.205, 0.26, 0.29, 0.33],
        fedK: [0, 3_903, 10_508, 16_092, 26_701],
        bpafMax: 16_879, bpafMin: 15_214, cea: 1_540,
        ympe: 76_700, yampe: 87_400, cppExemption: 3_500,
        cppRate: 0.0575, cppBaseRate: 0.0475, cppMax: 4_209, cppBaseMax: 3_477, cpp2Rate: 0.04, cpp2Max: 428,
        eiRate: 0.0164, eiMax: 1_161.12,
        // QPP: https://www.retraitequebec.gouv.qc.ca/en/benefits-amounts-key-data (base 5.3% and first additional 1% on
        // $3,500 to $76,700, maximums $3,879.60 and $732; second additional 4% to $87,400, maximum $428).
        // Quebec's EI ($1.29 per $100, maximum $913.32):
        // https://www.canada.ca/en/employment-social-development/programs/ei/ei-list/reports/premium/rates2027.html
        quebec: QuebecContributions(qppRate: 0.063, qppBaseRate: 0.053, qppMax: 4_611.60, qppBaseMax: 3_879.60,
                                    qpp2Rate: 0.04, qpp2Max: 428, eiRate: 0.0129, eiMax: 913.32),
        provinces: [
            .alberta: ProvincialTables(
                thresholds: [0, 62_424, 157_344, 188_813, 251_750, 377_625], rates: [0.08, 0.10, 0.12, 0.13, 0.14, 0.15],
                k: [0, 1_248, 4_395, 6_283, 8_801, 12_577], basic: .fixed(23_225), supplementalFrom: 4_993.92),
            .britishColumbia: ProvincialTables(
                thresholds: [0, 50_363, 100_728, 115_648, 140_430, 190_405, 265_545],
                rates: [0.056, 0.077, 0.105, 0.1229, 0.147, 0.168, 0.205], k: [0, 1_058, 3_878, 5_948, 9_332, 13_331, 23_156],
                basic: .fixed(13_216), reduction: .britishColumbia(amount: 690, from: 25_570, to: 44_952, rate: 0.0356)),
            .manitoba: ProvincialTables(
                thresholds: [0, 47_000, 100_000], rates: [0.108, 0.1275, 0.174], k: [0, 917, 5_567],
                basic: .phasedOut(15_780, from: 200_000, to: 400_000)),
            .newBrunswick: ProvincialTables(
                thresholds: [0, 53_693, 107_388, 198_902], rates: [0.094, 0.14, 0.16, 0.195], k: [0, 2_470, 4_618, 11_579],
                basic: .fixed(14_019)),
            .newfoundlandAndLabrador: ProvincialTables(
                thresholds: [0, 46_152, 92_303, 164_792, 230_710, 294_734, 589_469, 1_178_938],
                rates: [0.087, 0.145, 0.158, 0.178, 0.198, 0.208, 0.213, 0.218],
                k: [0, 2_677, 3_877, 7_173, 11_787, 14_734, 17_681, 23_576], basic: .fixed(15_495)),
            .novaScotia: ProvincialTables(
                thresholds: [0, 32_080, 64_160, 100_827, 162_624], rates: [0.0879, 0.1495, 0.1667, 0.175, 0.21],
                k: [0, 1_976, 3_080, 3_917, 9_608], basic: .fixed(12_350)),
            .northwestTerritories: ProvincialTables(
                thresholds: [0, 54_381, 108_765, 176_827], rates: [0.059, 0.086, 0.122, 0.1405], k: [0, 1_468, 5_384, 8_655],
                basic: .fixed(18_672)),
            .nunavut: ProvincialTables(
                thresholds: [0, 57_252, 114_503, 186_156], rates: [0.04, 0.07, 0.09, 0.115], k: [0, 1_718, 4_008, 8_662],
                basic: .fixed(20_170)),
            .ontario: ProvincialTables(
                thresholds: [0, 55_023, 110_049, 150_000, 220_000], rates: [0.0505, 0.0915, 0.1116, 0.1216, 0.1316],
                k: [0, 2_256, 4_468, 5_968, 8_168], basic: .fixed(13_261),
                surtax: [.init(over: 5_940, rate: 0.20), .init(over: 7_603, rate: 0.36)], healthPremium: true,
                reduction: .ontario(amount: 306)),
            .princeEdwardIsland: ProvincialTables(
                thresholds: [0, 33_928, 65_820, 106_890, 142_520, 200_000], rates: [0.095, 0.1347, 0.166, 0.1762, 0.19, 0.20],
                k: [0, 1_347, 3_407, 4_497, 6_464, 8_464], basic: .fixed(15_000)),
            .saskatchewan: ProvincialTables(
                thresholds: [0, 55_950, 159_856], rates: [0.105, 0.125, 0.145], k: [0, 1_119, 4_316], basic: .fixed(21_411)),
            .yukon: ProvincialTables(
                thresholds: [0, 60_044, 120_088, 186_157, 500_000], rates: [0.064, 0.09, 0.109, 0.128, 0.15],
                k: [0, 1_561, 3_843, 7_380, 18_380], basic: .federal, employmentAmount: 1_540),
        ],
        seniors: seniors2027)

    /// The federal amounts are the CRA's for 2027. The 2027 TD1 forms with the provinces' and territories' aren't out
    /// yet, so theirs are 2026's indexed by each one's own 2027 factor (its brackets in T4127), to the dollar:
    /// 2% in Alberta, 2.1% in Ontario, 2.6% in New Brunswick, Saskatchewan and the territories, 3.3% in Newfoundland
    /// and Labrador, 3.5% in Nova Scotia, and none in British Columbia, Manitoba and Prince Edward Island. Pension
    /// income amounts are only indexed in Alberta and Ontario. Replace these with the TD1 forms' once published.
    private static let seniors2027 = SeniorTables(
        federal: SeniorAmounts(age: 9_448, ageFrom: 47_639, pension: 2_000),
        provinces: [
            .alberta: SeniorAmounts(age: 6_472, ageFrom: 48_179, pension: 1_788),
            .britishColumbia: SeniorAmounts(age: 5_927, ageFrom: 44_119, pension: 1_000),
            .manitoba: SeniorAmounts(age: 3_728, ageFrom: 27_749, pension: 1_000),
            .newBrunswick: SeniorAmounts(age: 6_318, ageFrom: 47_036, pension: 1_000),
            .newfoundlandAndLabrador: SeniorAmounts(age: 7_378, ageFrom: 40_429, pension: 1_000),
            .novaScotia: SeniorAmounts(age: 6_030, ageFrom: 31_907, pension: 1_173),
            .northwestTerritories: SeniorAmounts(age: 9_133, ageFrom: 47_639, pension: 1_000),
            .nunavut: SeniorAmounts(age: 12_876, ageFrom: 47_639, pension: 2_000),
            .ontario: SeniorAmounts(age: 6_475, ageFrom: 48_202, pension: 1_834),
            .princeEdwardIsland: SeniorAmounts(age: 6_510, ageFrom: 36_600, pension: 1_000),
            .saskatchewan: SeniorAmounts(age: 6_054, ageFrom: 45_069, pension: 1_000, supplementary: 2_636),
            .yukon: SeniorAmounts(age: 9_448, ageFrom: 47_639, pension: 2_000),
        ])
}
