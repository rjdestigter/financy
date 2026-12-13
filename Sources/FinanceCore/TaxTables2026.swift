import Foundation

// 2026 payroll tables, from T4127 Payroll Deductions Formulas: the year's figures from the 124th edition (tables
// 8.22 to 8.28, chapter 4), and what employers withheld with before and after the July changes in British Columbia,
// Newfoundland and Labrador and Prince Edward Island from the 122nd and 123rd editions (tables 8.1 and 8.2).
extension PayrollTables {
    static let y2026 = PayrollTables(
        year: 2026,
        fedThresholds: [0, 58_523, 117_045, 181_440, 258_482], fedRates: [0.14, 0.205, 0.26, 0.29, 0.33],
        fedK: [0, 3_804, 10_241, 15_685, 26_024],
        bpafMax: 16_452, bpafMin: 14_829, cea: 1_501,
        ympe: 74_600, yampe: 85_000, cppExemption: 3_500,
        cppRate: 0.0595, cppBaseRate: 0.0495, cppMax: 4_230.45, cppBaseMax: 3_519.45, cpp2Rate: 0.04, cpp2Max: 416,
        eiRate: 0.0163, eiMax: 1_123.07,
        // QPP: https://www.retraitequebec.gouv.qc.ca/en/2026-benefits-amounts-key-data and
        // https://www.retraitequebec.gouv.qc.ca/en/professionals-employers/your-role-quebec-pension-plan (base 5.3% and
        // first additional 1% on $3,500 to $74,600, maximums $3,768.30 and $711; second additional 4%, maximum $416).
        // Quebec's EI ($1.30 per $100, maximum $895.70):
        // https://www.canada.ca/en/employment-social-development/programs/ei/ei-list/reports/premium/rates2026.html
        quebec: QuebecContributions(qppRate: 0.063, qppBaseRate: 0.053, qppMax: 4_479.30, qppBaseMax: 3_768.30,
                                    qpp2Rate: 0.04, qpp2Max: 416, eiRate: 0.013, eiMax: 895.70),
        provinces: [
            .alberta: ProvincialTables(
                thresholds: [0, 61_200, 154_259, 185_111, 246_813, 370_220], rates: [0.08, 0.10, 0.12, 0.13, 0.14, 0.15],
                k: [0, 1_224, 4_309, 6_160, 8_628, 12_331], basic: .fixed(22_769), supplementalFrom: 0.08 * 61_200),
            .britishColumbia: bc2026,
            .manitoba: ProvincialTables(
                thresholds: [0, 47_000, 100_000], rates: [0.108, 0.1275, 0.174], k: [0, 917, 5_567],
                basic: .phasedOut(15_780, from: 200_000, to: 400_000)),
            .newBrunswick: ProvincialTables(
                thresholds: [0, 52_333, 104_666, 193_861], rates: [0.094, 0.14, 0.16, 0.195], k: [0, 2_407, 4_501, 11_286],
                basic: .fixed(13_664)),
            .newfoundlandAndLabrador: nl2026,
            .novaScotia: ProvincialTables(
                thresholds: [0, 30_995, 61_991, 97_417, 157_124], rates: [0.0879, 0.1495, 0.1667, 0.175, 0.21],
                k: [0, 1_909, 2_976, 3_784, 9_283], basic: .fixed(11_932)),
            .northwestTerritories: ProvincialTables(
                thresholds: [0, 53_003, 106_009, 172_346], rates: [0.059, 0.086, 0.122, 0.1405], k: [0, 1_431, 5_247, 8_436],
                basic: .fixed(18_198)),
            .nunavut: ProvincialTables(
                thresholds: [0, 55_801, 111_602, 181_439], rates: [0.04, 0.07, 0.09, 0.115], k: [0, 1_674, 3_906, 8_442],
                basic: .fixed(19_659)),
            .ontario: ProvincialTables(
                thresholds: [0, 53_891, 107_785, 150_000, 220_000], rates: [0.0505, 0.0915, 0.1116, 0.1216, 0.1316],
                k: [0, 2_210, 4_376, 5_876, 8_076], basic: .fixed(12_989),
                surtax: [.init(over: 5_818, rate: 0.20), .init(over: 7_446, rate: 0.36)], healthPremium: true,
                reduction: .ontario(amount: 300)),
            .princeEdwardIsland: pe2026,
            .saskatchewan: ProvincialTables(
                thresholds: [0, 54_532, 155_805], rates: [0.105, 0.125, 0.145], k: [0, 1_091, 4_207], basic: .fixed(20_381)),
            .yukon: ProvincialTables(
                thresholds: [0, 58_523, 117_045, 181_440, 500_000], rates: [0.064, 0.09, 0.109, 0.128, 0.15],
                k: [0, 1_522, 3_745, 7_193, 18_193], basic: .federal, employmentAmount: 1_501),
        ],
        seniors: seniors2026,
        withheld: [
            // Before July: British Columbia's lowest rate of 5.06% and reduction of $575, Newfoundland and Labrador's
            // basic amount of $11,188, and no 20% bracket in Prince Edward Island, whose top bracket started at
            // $142,250 as the January edition first had it (corrected to $142,520 in May; the CRA's calculator
            // still withholds with $142,250 for pay before July).
            .init(from: Day(2026, 1, 1), provinces: [
                .britishColumbia: bc2026.with {
                    $0.rates[0] = 0.0506
                    $0.k = [0, 1_330, 4_150, 6_220, 9_604, 13_603, 23_428]
                    $0.reduction = .britishColumbia(amount: 575, from: 25_570, to: 41_722, rate: 0.0356)
                },
                .newfoundlandAndLabrador: nl2026.with { $0.basic = .fixed(11_188) },
                .princeEdwardIsland: pe2026.with {
                    $0.thresholds.removeLast(); $0.rates.removeLast(); $0.k.removeLast()
                    $0.thresholds[4] = 142_250; $0.k[4] = 6_460
                },
            ]),
            // From the first pay in July: the year's new figures, prorated to make up for the first six months.
            .init(from: Day(2026, 7, 1), provinces: [
                .britishColumbia: bc2026.with {
                    $0.rates[0] = 0.0614
                    $0.k = [0, 786, 3_606, 5_676, 9_061, 13_059, 22_884]
                    $0.reduction = .britishColumbia(amount: 805, from: 25_570, to: 44_952, rate: 0.0356)
                },
                .newfoundlandAndLabrador: nl2026.with { $0.basic = .fixed(15_000) },
                .princeEdwardIsland: pe2026.with { $0.rates[5] = 0.21; $0.k[5] = 10_464 },
            ]),
        ])

    /// From the 2026 TD1 forms: the age amount and the income it's cut above, and the pension income amount.
    private static let seniors2026 = SeniorTables(
        federal: SeniorAmounts(age: 9_208, ageFrom: 46_432, pension: 2_000),
        provinces: [
            .alberta: SeniorAmounts(age: 6_345, ageFrom: 47_234, pension: 1_753),
            .britishColumbia: SeniorAmounts(age: 5_927, ageFrom: 44_119, pension: 1_000),
            .manitoba: SeniorAmounts(age: 3_728, ageFrom: 27_749, pension: 1_000),
            .newBrunswick: SeniorAmounts(age: 6_158, ageFrom: 45_844, pension: 1_000),
            .newfoundlandAndLabrador: SeniorAmounts(age: 7_142, ageFrom: 39_138, pension: 1_000),
            .novaScotia: SeniorAmounts(age: 5_826, ageFrom: 30_828, pension: 1_173),
            .northwestTerritories: SeniorAmounts(age: 8_902, ageFrom: 46_432, pension: 1_000),
            .nunavut: SeniorAmounts(age: 12_550, ageFrom: 46_432, pension: 2_000),
            .ontario: SeniorAmounts(age: 6_342, ageFrom: 47_210, pension: 1_796),
            .princeEdwardIsland: SeniorAmounts(age: 6_510, ageFrom: 36_600, pension: 1_000),
            .saskatchewan: SeniorAmounts(age: 5_901, ageFrom: 43_927, pension: 1_000, supplementary: 2_569),
            .yukon: SeniorAmounts(age: 9_208, ageFrom: 46_432, pension: 2_000),
        ])

    private static let bc2026 = ProvincialTables(
        thresholds: [0, 50_363, 100_728, 115_648, 140_430, 190_405, 265_545],
        rates: [0.056, 0.077, 0.105, 0.1229, 0.147, 0.168, 0.205], k: [0, 1_058, 3_878, 5_948, 9_332, 13_331, 23_156],
        basic: .fixed(13_216), reduction: .britishColumbia(amount: 690, from: 25_570, to: 44_952, rate: 0.0356))

    private static let nl2026 = ProvincialTables(
        thresholds: [0, 44_678, 89_354, 159_528, 223_340, 285_319, 570_638, 1_141_275],
        rates: [0.087, 0.145, 0.158, 0.178, 0.198, 0.208, 0.213, 0.218],
        k: [0, 2_591, 3_753, 6_943, 11_410, 14_263, 17_117, 22_823], basic: .fixed(13_094))

    private static let pe2026 = ProvincialTables(
        thresholds: [0, 33_928, 65_820, 106_890, 142_520, 200_000], rates: [0.095, 0.1347, 0.166, 0.1762, 0.19, 0.20],
        k: [0, 1_347, 3_407, 4_497, 6_464, 8_464], basic: .fixed(15_000))
}
