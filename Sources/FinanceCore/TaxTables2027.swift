import Foundation

// 2027 payroll tables, from T4127 Payroll Deductions Formulas, 124th edition, effective January 1, 2027 (tables 8.1
// to 8.7 and chapter 4).
extension PayrollTables {
    static let y2027 = PayrollTables(
        year: 2027,
        fedThresholds: [0, 60_044, 120_088, 186_157, 265_203], fedRates: [0.14, 0.205, 0.26, 0.29, 0.33],
        fedK: [0, 3_903, 10_508, 16_092, 26_701],
        bpafMax: 16_879, bpafMin: 15_214, cea: 1_540,
        ympe: 76_700, yampe: 87_400, cppExemption: 3_500,
        cppRate: 0.0575, cppBaseRate: 0.0475, cppMax: 4_209, cppBaseMax: 3_477, cpp2Rate: 0.04, cpp2Max: 428,
        eiRate: 0.0164, eiMax: 1_161.12,
        provinces: [
            .alberta: ProvincialTables(
                thresholds: [0, 62_424, 157_344, 188_813, 251_750, 377_625], rates: [0.08, 0.10, 0.12, 0.13, 0.14, 0.15],
                k: [0, 1_248, 4_395, 6_283, 8_801, 12_577], basic: .fixed(23_225), supplementalFrom: 4_993.92),
        ])
}
