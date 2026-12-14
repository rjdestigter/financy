import Foundation
import FinanceCore

/// A number shown in a field, or typed the way the Mac writes it, is read back as the same number in every region.
struct FieldNumberChecks {
    let french = Locale(identifier: "fr_CA"), english = Locale(identifier: "en_CA"), german = Locale(identifier: "de_DE")

    func decimalComma() {
        for (typed, cents) in [("45,90", 4590), ("2 100,50", 210_050), ("2\u{00A0}100,50", 210_050), ("2\u{202F}100,50", 210_050),
                               ("-12,5", -1250), ("45,90 $", 4590), ("45,", 4500), (",5", 50),
                               // A period, as on a numeric keypad, and an amount copied from an English page.
                               ("45.90", 4590), ("1,234.56", 123_456)] {
            let got = FieldNumber.cents(typed, locale: french)
            expect(got == cents, "“\(typed)” is \(got.map(String.init) ?? "nothing"), not \(cents)")
        }
        for (typed, number) in [("0,679", 0.679), ("599,8", 599.8)] {
            let got = FieldNumber.read(typed, locale: french)
            expect(got == number, "“\(typed)” is \(got.map { "\($0)" } ?? "nothing"), not \(number)")
        }
        expect(FieldNumber.cents("1.234,56", locale: german) == 123_456, "a period between thousands")
    }

    func decimalPoint() {
        for (typed, cents) in [("45.90", 4590), ("$1,234.56", 123_456), ("-1234.56", -123_456), ("(12.00)", -1200), ("−$5", -500),
                               ("+5", 500), ("45.", 4500), (".5", 50), ("45,90", 459_000)] {
            let got = FieldNumber.cents(typed, locale: english)
            expect(got == cents, "“\(typed)” is \(got.map(String.init) ?? "nothing"), not \(cents)")
        }
        expect(FieldNumber.cents("2 100,50", locale: english) == nil, "a space isn't between thousands in English")
    }

    /// A rate never has thousands, so a comma or a period is its decimal mark in every region.
    func rates() {
        for l in [english, french, german] {
            for typed in ["3,99", "3.99", " 3,99 %", "3,99\u{00A0}%"] {
                let got = FieldNumber.read(typed, thousands: false, locale: l)
                expect(got == 3.99, "“\(typed)” in \(l.identifier) is \(got.map { "\($0)" } ?? "nothing")")
            }
            for typed in ["3 99", "1,234.5", "3,9,9", "%"] {
                expect(FieldNumber.read(typed, thousands: false, locale: l) == nil, "“\(typed)” in \(l.identifier)")
            }
        }
    }

    func notANumber() {
        for typed in ["", " ", "-", ".", ",", "abc", "12a", "1.2.3", "1e5"] {
            for l in [english, french] {
                expect(FieldNumber.cents(typed, locale: l) == nil, "“\(typed)” in \(l.identifier)")
            }
        }
    }

    /// What every field shows is read back as it was, so clicking through one changes nothing.
    func everyRegionReadsWhatItShows() {
        for id in Locale.availableIdentifiers.sorted() {
            let l = Locale(identifier: id)
            for c in [0, 5, 4590, 31_000, 210_050, -123_456, 123_456_789] {
                let shown = FieldNumber.text(cents: c, locale: l)
                expect(FieldNumber.cents(shown, locale: l) == c, "\(id): \(c) cents shows as “\(shown)”")
            }
            for v in [0.679, 9.3, 599.8, 3.99, 1234.5, -0.5] {
                let shown = FieldNumber.text(v, decimals: 0...3, locale: l)
                expect(FieldNumber.read(shown, locale: l) == v, "\(id): \(v) shows as “\(shown)”")
                expect(FieldNumber.read(shown, thousands: false, locale: l) == v, "\(id): \(v) as a rate shows as “\(shown)”")
            }
        }
    }

    /// A field shows three decimals of a quantity. Saving without typing keeps the rest of them.
    func unchangedKeepsEveryDecimal() {
        for l in [english, french] {
            func saved(_ text: String) -> Double? { FieldNumber.read(text, opened: 9.3417, decimals: 0...3, locale: l) }
            let shown = FieldNumber.text(9.3417, decimals: 0...3, locale: l)
            expect(saved(shown) == 9.3417, "“\(shown)” was saved as \(saved(shown) ?? 0)")
            expect(saved(FieldNumber.text(9.35, decimals: 0...3, locale: l)) == 9.35, "a new quantity")
            expect(saved("") == nil, "a quantity taken out")
        }
        expect(FieldNumber.read("2", opened: nil, decimals: 0...3, locale: english) == 2, "a first quantity")
    }
}

extension FieldNumberChecks: CheckList {
    static var checks: [Check] {
        [
            ("decimalComma", { FieldNumberChecks().decimalComma() }),
            ("decimalPoint", { FieldNumberChecks().decimalPoint() }),
            ("rates", { FieldNumberChecks().rates() }),
            ("notANumber", { FieldNumberChecks().notANumber() }),
            ("everyRegionReadsWhatItShows", { FieldNumberChecks().everyRegionReadsWhatItShows() }),
            ("unchangedKeepsEveryDecimal", { FieldNumberChecks().unchangedKeepsEveryDecimal() }),
        ]
    }
}
