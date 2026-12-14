import Foundation
import FinanceCore

/// A bank file is read once when it's added after setup (#252): `importStatement` takes an unnamed file's rows from
/// `StatementPlacement` instead of reading it again, and the reader for files with no headings checks and reads each
/// row in one pass with one money parser. Made-up files only.
struct ReadOnceChecks {
    let today = Day(2026, 12, 7)
    let headerless = "Bank CSV without headings"
    let chequing = "2026-12-04,COFFEE SHOP,4.50,\n2026-12-01,PAYROLL NORTHWIND,,2480.12\n2026-11-28,RENT MAPLE COURT,1650.00,\n"
    let savings = "2026-12-03,INTEREST PAID,,3.10\n2026-11-30,TRANSFER IN,,200.00\n"

    /// Made-up files of every kind the readers take: no headings with and without an account column, month and
    /// leap-day ends, a running balance, a file kept by a layout, OFX, the FullAccount layout and a guessed CSV.
    var files: [String] {
        [chequing, savings, "2026-12-06,BOOK NOOK,18.40,\n" + chequing,
         "2026-12-31,YEAR END FEE,0.01,\n2027-01-01,DEPOSIT,,0.00\n",
         "2028-02-29,LEAP DAY LUNCH,12.00,\n2028-02-28,REFUND,,12.00\n",
         "2026-12-04,COFFEE SHOP,12.00,,4000********1234\n2026-12-02,PAYMENT,,500.00,4000********1234\n",
         "2026-12-04,COFFEE SHOP,12.00,,1488\n2026-12-02,PAYMENT,,500.00,1500\n",
         "2026-12-04,COFFEE SHOP,-12.00,\n", "2027-02-29,NOT A DAY,5.00,\n",
         StatementChecks().chequingQFX, StatementChecks().cardOFX, ImportTests().accountColumnCSV,
         "Date,Description,Amount\n12/04/2026,COFFEE SHOP,-4.50\n12/01/2026,PAYROLL,2480.12\n"]
    }

    /// What `importStatement` used to read a second time, an unnamed file's rows as `BankFormats.read` gives them,
    /// is what `StatementPlacement` now hands it, in an empty household, after one file and after two.
    func placementGivesWhatTheReaderGave() throws {
        var households = [Seed.blank(today: today)]
        var one = households[0]
        _ = try one.importStatement(chequing, fileName: "chequing.csv", today: today)
        var two = one
        _ = try two.importStatement(savings, fileName: "savings.csv", today: today)
        households += [one, two]
        var unnamed = 0, compared = 0
        for d in households {
            for text in files {
                guard let place = try? StatementPlacement.of(text, in: d, unnamed: []) else { continue }
                compared += 1
                if place.isUnnamed {
                    unnamed += 1
                    expect(place.asRead == (try BankFormats.read(text, accounts: d.accounts)).rows, "unnamed: \(text.prefix(40))")
                }
                if let read = try? BankFormats.readOrGuess(text, accounts: d.accounts) {
                    expect(place.asRead == read.rows && place.format == read.format, "\(read.format): \(text.prefix(40))")
                }
            }
        }
        expect(unnamed >= 9 && compared >= 30, "unnamed \(unnamed) of \(compared)")
    }

    /// The old reader's two money rules, copied: the check that a cell may be read, and how it was read after.
    func oldFits(_ s: String) -> Cents? {
        s.trimmingCharacters(in: .whitespaces).isEmpty ? 0 : Money.parse(s).flatMap { $0 >= 0 ? $0 : nil }
    }
    func oldAmount(out: String, into: String) -> Cents { (Money.parse(into) ?? 0) - (Money.parse(out) ?? 0) }

    /// Every pair of money cells, empty, zero, a cent, negative, with thousands, a dollar sign, brackets, words, money
    /// out and money in: a one-row file is read as before, and refused where it was.
    func moneyCellsAsBefore() {
        let cells = ["", " ", "0", "0.00", "-0.00", "0.01", "-0.01", "12.00", " 7.5 ", "\"1,234.56\"", "$5", "(5.00)", "−3.00", "abc"]
        var read = 0, refused = 0
        for out in cells {
            for into in cells {
                let text = "2026-12-31,CORNER STORE,\(out),\(into)"
                let rawOut = out.replacingOccurrences(of: "\"", with: ""), rawInto = into.replacingOccurrences(of: "\"", with: "")
                let fits = oldFits(rawOut).flatMap { o in oldFits(rawInto).map { i in o == 0 || i == 0 } } ?? false
                let now = try? BankFormats.read(text)
                if fits {
                    read += 1
                    expect(now?.format == headerless && now?.rows.map(\.amount) == [oldAmount(out: rawOut, into: rawInto)],
                           "\(text): \(String(describing: now?.rows.map(\.amount)))")
                } else {
                    refused += 1
                    expect(now?.format != headerless, "\(text) is read now")
                }
            }
        }
        expect(read > 30 && refused > 100, "read \(read), refused \(refused)")
    }
}

extension ReadOnceChecks: CheckList {
    static var checks: [Check] {
        [
            ("placementGivesWhatTheReaderGave", { try ReadOnceChecks().placementGivesWhatTheReaderGave() }),
            ("moneyCellsAsBefore", { ReadOnceChecks().moneyCellsAsBefore() }),
        ]
    }
}
