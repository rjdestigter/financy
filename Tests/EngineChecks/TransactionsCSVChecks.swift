import Foundation
import FinanceCore

/// Taking every transaction out as a spreadsheet, from the privacy page.
struct TransactionsCSVChecks {
    let today = Day(2026, 12, 7)

    /// A household of one split receipt, a transfer, a payee a spreadsheet would read as a formula and one with
    /// commas, quotes and a line break: each row and cell as written.
    func example() {
        var data = sample()
        let csv = TransactionsCSV.text(data)
        expect(csv.hasPrefix("\u{FEFF}Date,Account,Payee,Amount,Category,Line,"), "header")
        let lines = csv.dropFirst().components(separatedBy: "\r\n")
        expect(lines.count == 7 && lines.last == "", "header, five rows and a final line end: \(lines.count)")
        let ids = data.transactions.map(\.id.uuidString)
        // The receipt's two lines come first, under their own categories, then what they leave over under the receipt's.
        expect(lines[1] == "2026-11-03,Chequing,Corner Grocer,-6.50,Food › Groceries,Milk 2% 4L,1,carton,,No,-20.00,,,,No,Imported,"
               + ids[0], lines[1])
        expect(lines[2] == "2026-11-03,Chequing,Corner Grocer,-4.25,Household,Soap,,,,No,-20.00,,,,No,Imported,\(ids[0])", lines[2])
        expect(lines[3] == "2026-11-03,Chequing,Corner Grocer,-9.25,Food,,,,,No,-20.00,,,,No,Imported,\(ids[0])", lines[3])
        expect(lines[4] == "2026-11-04,Chequing,'=HYPERLINK(1),-1.00,,,,,'-x,No,-1.00,812.34,,,Yes,Typed in,\(ids[2])", lines[4])
        expect(lines[5] == "2026-11-04,Savings,\"Smith, \"\"Jo\"\"\nJr\",250.00,,,,,,Yes,250.00,,€9.99,,No,Typed in,\(ids[1])", lines[5])

        // A comma with an accent on it is still a comma, and gets quotes.
        data.transactions = [Transaction(accountID: data.accounts[0].id, date: Day(2026, 11, 5), payee: "Shop,\u{0301}North", amount: -100)]
        let accented = TransactionsCSV.text(data).dropFirst().components(separatedBy: "\r\n")[1]
        expect(accented.hasPrefix("2026-11-05,Chequing,\"Shop,\u{0301}North\",-1.00,"), accented)
        expect(CSV.parse(String(accented)).first?.count == TransactionsCSV.header.count, "no extra column")

        data.transactions = []
        let header = "\u{FEFF}" + TransactionsCSV.header.joined(separator: ",") + "\r\n"
        expect(TransactionsCSV.text(data) == header, "an empty file is the header alone")
        expect(TransactionsCSV.plain(5) == "0.05" && TransactionsCSV.plain(-120_000) == "-1200.00" && TransactionsCSV.plain(0) == "0.00")
    }

    /// Five years of transactions (the demo's, and a copy three years earlier), read back as a spreadsheet would:
    /// every transaction is in it, and its rows add up to its amount to the cent, so the whole file adds up too.
    func holdsEveryTransaction() {
        var data = Demo.make(today: today)
        data.transactions += data.transactions.map { t in
            var old = t
            (old.id, old.date) = (UUID(), t.date.adding(months: -36))
            return old
        }
        let first = data.transactions.map(\.date).min() ?? today
        // Lines that add up to more than the amount leave a part below zero, which still counts.
        if let i = data.transactions.firstIndex(where: { $0.amount < 0 && !$0.isTransfer }) {
            let a = -data.transactions[i].amount
            data.transactions[i].lines = [LineItem(name: "Over", amount: a + 150)]
        }
        expect(first <= today.adding(months: -58), "five years: \(first)")
        let text = TransactionsCSV.text(data)
        let table = CSV.parse(String(text.dropFirst()))
        expect(table.first == TransactionsCSV.header, "header")
        let rows = table.dropFirst().filter { $0 != [""] }
        let idColumn = TransactionsCSV.header.firstIndex(of: "Transaction ID")!
        let amountColumn = TransactionsCSV.header.firstIndex(of: "Amount")!
        var sums: [String: Cents] = [:]
        for r in rows { sums[r[idColumn], default: 0] += cents(r[amountColumn]) }
        expect(sums.count == data.transactions.count, "every transaction: \(sums.count) of \(data.transactions.count)")
        let wrong = data.transactions.filter { sums[$0.id.uuidString] != $0.amount }
        expect(wrong.isEmpty, "rows that don't add up to their transaction: \(wrong.prefix(3).map { "\($0.payee) \($0.amount)" })")
        expect(sums.values.reduce(0, +) == data.transactions.reduce(0) { $0 + $1.amount }, "the whole file adds up")
        expect(rows.count == TransactionsCSV.rows(data).count, "one row for each part")
        expect(rows.allSatisfy { $0.count == TransactionsCSV.header.count }, "every row has every column")
    }

    /// "-12.34" in cents, read as written; nil-safe so a bad cell shows as a wrong sum.
    func cents(_ s: String) -> Cents {
        let negative = s.hasPrefix("-"), parts = s.drop(while: { $0 == "-" }).split(separator: ".")
        guard parts.count == 2, let whole = Int(parts[0]), let frac = Int(parts[1]), parts[1].count == 2 else { return .min / 2 }
        return (negative ? -1 : 1) * (whole * 100 + frac)
    }

    func sample() -> AppData {
        let chq = Account(name: "Chequing", kind: .chequing, balance: 100_000, balanceDate: today)
        let sav = Account(name: "Savings", kind: .savings, balance: 500_000, balanceDate: today)
        let food = FinanceCore.Category(name: "Food", group: "Food")
        let household = FinanceCore.Category(name: "Household", group: "Household")
        var data = AppData(accounts: [chq, sav], categories: [food, household])
        let groceries = data.addCategory(name: "Groceries", under: food.id)!
        var receipt = Transaction(accountID: chq.id, date: Day(2026, 11, 3), payee: "Corner Grocer", amount: -2_000,
                                  categoryID: food.id, importHash: "made-up")
        receipt.lines = [LineItem(name: "Milk 2% 4L", amount: 650, categoryID: groceries, quantity: 1, unit: "carton"),
                         LineItem(name: "Soap", amount: 425, categoryID: household.id)]
        let transfer = Transaction(accountID: sav.id, date: Day(2026, 11, 4), payee: "Smith, \"Jo\"\nJr", amount: 25_000,
                                   isTransfer: true, foreignAmount: "€9.99")
        let formula = Transaction(accountID: chq.id, date: Day(2026, 11, 4), payee: "=HYPERLINK(1)", amount: -100,
                                  memo: "-x", bankBalance: 81_234, needsReview: true)
        data.transactions = [receipt, transfer, formula]
        return data
    }
}

extension TransactionsCSVChecks: CheckList {
    static var checks: [Check] {
        [
            ("example", { TransactionsCSVChecks().example() }),
            ("holdsEveryTransaction", { TransactionsCSVChecks().holdsEveryTransaction() }),
        ]
    }
}
