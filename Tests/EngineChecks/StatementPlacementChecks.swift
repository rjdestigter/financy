import Foundation
import FinanceCore

/// Whose the rows of a bank file are when it may not say, asked for on its own. What the setup makes of the answer
/// is in `SetupChecks`. Every payee and amount here is made up.
struct StatementPlacementChecks {
    let today = Day(2026, 12, 7)

    /// A household with one account, holding the rows of `text` as a first import leaves them.
    func household(_ text: String) throws -> (data: AppData, account: UUID) {
        var data = Seed.blank(today: today)
        let first = try StatementPlacement.of(text, in: data, unnamed: [])
        var account = Account(name: "Everyday", kind: .chequing, balance: 0, balanceDate: Day(2026, 1, 1))
        account.csvMapping = first.layout
        data.accounts = [account]
        let rows = first.rows.map { var row = $0; row.accountID = account.id; return row }
        _ = Importer.apply(rows, fileName: "first.csv", to: &data, today: today)
        return (data, account.id)
    }

    /// Nothing here to compare it with: the rows as read, and the layout that read them.
    func firstFile() throws {
        let place = try StatementPlacement.of(CSVChecks().chequingNoHeader, in: Seed.blank(today: today), unnamed: [])
        expect(place.rows.count == 5 && place.rows.allSatisfy { $0.accountID == nil } && place.layout == CSVMapping.guess(CSVChecks().chequingNoHeader)?.mapping)
        expect(place.doubts.isEmpty && !place.isUnnamed && place.apart == nil && place.alongside == nil, "\(place)")
    }

    /// More of an account: the rows are that account's, and there's no layout to keep. The person's own answer
    /// comes first, and then the rows are nobody's yet.
    func moreOfAnAccount() throws {
        let (data, account) = try household(CSVChecks().chequingNoHeader)
        let later = CSVChecks().chequingNoHeader + "\n12/08/2026,HYDRO,96.10,,1512.53"
        let place = try StatementPlacement.of(later, in: data, unnamed: [])
        expect(place.apart == false && place.alongside == account && place.layout == nil, "\(place)")
        expect(place.rows.count == 6 && place.rows.allSatisfy { $0.accountID == account })
        let said = try StatementPlacement.of(later, in: data, unnamed: [], apart: true)
        expect(said.apart == true && said.alongside == account && said.layout != nil, "\(said)")
        expect(said.rows.count == 6 && said.rows.allSatisfy { $0.accountID == nil })
    }

    /// A file that can't be read for certain still says which account it could be added to.
    func doubtsKeepTheAnswer() throws {
        let header = "Date,Description,Withdrawals,Deposits\n"
        let (data, account) = try household(header + "2026-12-01,RENT MAPLE COURT,1650.00,\n2026-12-04,PAYROLL NORTHWIND,,2480.12\n")
        // Cheques described by their numbers: no column of words to guess from.
        let place = try StatementPlacement.of(header + "2026-12-02,0412,350.00,\n", in: data, unnamed: [])
        expect(place.doubts == [.columns] && place.apart == true && place.alongside == account && place.rows.isEmpty, "\(place)")
        // With no account to add it to, there's only the doubt.
        let alone = try StatementPlacement.of(CSVChecks().purchasesPositive, in: Seed.blank(today: today), unnamed: [])
        expect(alone.doubts == [.sign] && alone.apart == nil && alone.alongside == nil, "\(alone)")
    }

    /// No headings and no account in the file: said so whether or not there's an account to compare it with, and
    /// without the reader's stand-in name. It's compared only with the accounts given as made from such files.
    func noHeadingsAndNoAccount() throws {
        let text = "2026-12-04,COFFEE SHOP,4.50,\n2026-12-01,PAYROLL NORTHWIND,,2480.12\n"
        let (data, account) = try household(text)
        let first = try StatementPlacement.of(text, in: data, unnamed: [])
        expect(first.isUnnamed && first.apart == nil && first.alongside == nil && first.layout == nil, "\(first)")
        expect(first.rows.count == 2 && first.rows.allSatisfy { $0.accountID == nil && $0.accountText.isEmpty })
        let again = try StatementPlacement.of(text, in: data, unnamed: [account])
        expect(again.isUnnamed && again.apart == false && again.alongside == account && again.rows.allSatisfy { $0.accountID == account }, "\(again)")
    }

    /// A file with no transactions, or that isn't a statement, has nowhere to go.
    func nothingToPlace() {
        func thrown(_ text: String) -> Error? {
            do { _ = try StatementPlacement.of(text, in: Seed.blank(today: today), unnamed: []) } catch { return error }
            return nil
        }
        guard case ImportError.empty? = thrown("\"FullAccount\",Date,\"Description\",\"DebitAmount\",\"CreditAmount\"\n") else { return expect(false, "headings and nothing else") }
        guard case ImportError.unrecognized? = thrown("Dear customer,\nyour statement is ready.\n") else { return expect(false, "a letter") }
    }
}

extension StatementPlacementChecks: CheckList {
    static var checks: [Check] {
        [
            ("firstFile", { try StatementPlacementChecks().firstFile() }),
            ("moreOfAnAccount", { try StatementPlacementChecks().moreOfAnAccount() }),
            ("doubtsKeepTheAnswer", { try StatementPlacementChecks().doubtsKeepTheAnswer() }),
            ("noHeadingsAndNoAccount", { try StatementPlacementChecks().noHeadingsAndNoAccount() }),
            ("nothingToPlace", { StatementPlacementChecks().nothingToPlace() }),
        ]
    }
}
