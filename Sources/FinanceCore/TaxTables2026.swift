import Foundation

// 2026 payroll tables, from T4127 Payroll Deductions Formulas, 124th edition (tables 8.22 to 8.28 and chapter 4).
extension PayrollTables {
    static let y2026 = PayrollTables(
        year: 2026,
        fedThresholds: [0, 58_523, 117_045, 181_440, 258_482], fedRates: [0.14, 0.205, 0.26, 0.29, 0.33],
        fedK: [0, 3_804, 10_241, 15_685, 26_024],
        bpafMax: 16_452, bpafMin: 14_829, cea: 1_501,
        ympe: 74_600, yampe: 85_000, cppExemption: 3_500,
        cppRate: 0.0595, cppBaseRate: 0.0495, cppMax: 4_230.45, cppBaseMax: 3_519.45, cpp2Rate: 0.04, cpp2Max: 416,
        eiRate: 0.0163, eiMax: 1_123.07,
        provinces: [
            .alberta: ProvincialTables(
                thresholds: [0, 61_200, 154_259, 185_111, 246_813, 370_220], rates: [0.08, 0.10, 0.12, 0.13, 0.14, 0.15],
                k: [0, 1_224, 4_309, 6_160, 8_628, 12_331], basic: .fixed(22_769), supplementalFrom: 0.08 * 61_200),
        ])
}
