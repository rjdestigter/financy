import Foundation
import FinanceCore

/// CSV statements from banks the app has no ready-made reader for. The layouts follow what each bank's download
/// looks like; every account number, payee and amount is made up.
struct CSVChecks {
    /// Dates the way different banks write them. Numbers alone need to be told which comes first.
    func dates() {
        let december4 = Day(2026, 12, 4)
        for written in ["2026-12-04", "2026/12/04", "20261204", "2026-12-04T10:15:00", "2026-12-04 10:15:00", "12/04/2026 00:00:00",
                        "12/4/2026", "12-04-26", "04 Dec 2026", "4-Dec-2026", "Dec. 4, 2026", "December 4, 2026", "4 déc. 2026",
                        "12/04/2026 9:05 PM"] {
            expect(CSVText.day(written) == december4, written)
        }
        expect(CSVText.day("04/12/2026", order: .dayFirst) == december4 && CSVText.day("04/12/2026") == Day(2026, 4, 12))
        expect(CSVText.day("13/11/2026") == nil && CSVText.day("13/11/2026", order: .dayFirst) == Day(2026, 11, 13))
        expect(CSVText.day("1 juin 2026") == Day(2026, 6, 1) && CSVText.day("1 juil. 2026") == Day(2026, 7, 1) && CSVText.day("15 août 2026") == Day(2026, 8, 15))
        for written in ["", "COFFEE SHOP", "1,234.56", "1 234,56", "-4.50", "12.50", "2026-02-30", "20261304", "12345678",
                        "4500000000005560", "Payment 12 Dec", "Dec 4 2026 COFFEE", "12/04"] {
            expect(CSVText.day(written) == nil && CSVText.day(written, order: .dayFirst) == nil, written)
        }
    }

    /// Amounts the way different banks write them.
    func amounts() {
        let written: [(String, Cents?)] = [
            ("$1,234.56", 123_456), ("-1234.5", -123_450), ("(12.00)", -1_200), ("12.00-", -1_200), ("+5", 500), ("−$5.25", -525),
            ("1 234,56", 123_456), ("1.234,56", 123_456), ("12,34", 1_234), ("1,234", 123_400), ("-1650.0", -165_000), (".5", 50),
            ("0", 0), ("$0.00", 0), ("", nil), ("-", nil), ("n/a", nil), ("CAD$", nil), ("1e5", nil), ("12.34.56", nil), ("0x10", nil),
        ]
        for (text, cents) in written { expect(CSVText.amount(text) == cents, "\(text) read as \(String(describing: CSVText.amount(text)))") }
    }

    /// Columns can be separated by a comma, a semicolon or a tab, and a cell can hold the separator inside quotes.
    func separators() {
        let commas = "Date,Description,Amount\n2026-12-04,\"COFFEE; TEA, AND MORE\",-4.50\n2026-12-03,BOOKS,-20.00\n"
        expect(CSVText.separator(of: commas) == ",")
        expect(CSVText.table(commas, separator: ",")[1] == ["2026-12-04", "COFFEE; TEA, AND MORE", "-4.50"])
        // Commas for decimals, semicolons between columns.
        let semicolons = "Date;Description;Retrait;Dépôt;Solde\n2026-12-04; CAFÉ ;4,50;;1608,63\n2026-12-01;LOYER;1650,00;;1613,13\n"
        expect(CSVText.separator(of: semicolons) == ";")
        expect(CSVText.table(semicolons, separator: ";")[1] == ["2026-12-04", "CAFÉ", "4,50", "", "1608,63"])
        let tabs = "Date\tDescription\tAmount\n2026-12-04\tCOFFEE, TEA\t-4.50\n"
        expect(CSVText.separator(of: tabs) == "\t" && CSVText.table(tabs, separator: "\t")[1][1] == "COFFEE, TEA")
        expect(CSVText.tidy(" Date-Posted ") == "date posted" && CSVText.tidy("Dépôt") == "depot" && CSVText.tidy("CAD$") == "cad$")
    }
}
