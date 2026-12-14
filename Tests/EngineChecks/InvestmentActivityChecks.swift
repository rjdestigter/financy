import Foundation
import FinanceCore

/// What a Wealthsimple sync's transactions are called, and the figures the Investments screen works out from those
/// words alone: the year's income and charges, the fees a year, and the funds a managed portfolio paid dividends from.
/// Every account, fund and amount here is made up.
struct InvestmentActivityChecks {
    let today = Day(2026, 12, 5)

    /// One item of the activity feed, as the API sends it.
    func item(_ id: String, _ account: String, _ type: String, _ sub: String = "", _ amount: String, on day: String, symbol: String? = nil) -> WSActivity {
        var a: [String: Any] = ["canonicalId": id, "accountId": account, "type": type, "subType": sub, "currency": "CAD", "status": "completed",
                                "amount": amount.replacingOccurrences(of: "-", with: ""), "amountSign": amount.hasPrefix("-") ? "negative" : "positive",
                                "occurredAt": "\(day)T18:00:00Z"]
        if let symbol { a["assetSymbol"] = symbol }
        return WSActivity(json: a)!
    }

    /// A managed TFSA and a cash account, linked, after a sync of a year and a bit of activity. Three entries are
    /// typed in by hand in the TFSA, and one synced dividend is renamed.
    func household() -> (data: AppData, tfsa: WSAccount, app: UUID) {
        let tfsa = WSAccount(id: "tfsa", name: "TFSA: managed", type: "MANAGED_TFSA", value: 1_000_000)
        let cash = WSAccount(id: "cash", name: "Cash", type: "CASH", value: 250_000)
        var d = AppData(accounts: [Account(name: "TFSA", kind: .investment, balance: 0, balanceDate: Day(2025, 1, 1)),
                                   Account(name: "Cash", kind: .savings, balance: 0, balanceDate: Day(2025, 1, 1))],
                        categories: [Category(name: "Income", group: "Income", isIncome: true)])
        d.accounts[0].wealthsimpleID = "tfsa"
        d.accounts[1].wealthsimpleID = "cash"
        d.applyWealthsimple(accounts: [tfsa, cash], activities: [], from: Day(2025, 1, 1), today: today)
        d.wealthsimple?.importFrom = Day(2025, 1, 1)
        let activity = [
            item("1", "tfsa", "DIVIDEND", "", "61.00", on: "2026-03-28", symbol: "VEQT"),
            item("2", "tfsa", "DIVIDEND", "", "22.00", on: "2026-03-28", symbol: "VCN"),
            item("3", "tfsa", "DIVIDEND", "", "18.00", on: "2026-06-27", symbol: "ZAG"),
            item("4", "tfsa", "DIVIDEND", "", "1.00", on: "2026-09-26", symbol: ""),
            item("5", "tfsa", "DIVIDEND", "", "2.00", on: "2026-10-15"),
            // Kinds the feed may send that have no words of their own: their type, as words.
            item("6", "tfsa", "DIVIDEND_ADJUSTMENT", "", "0.50", on: "2026-10-16"),
            item("7", "tfsa", "MANAGEMENT_FEE", "GST", "-1.00", on: "2026-11-30"),
            item("8", "tfsa", "FEE", "MANAGEMENT_FEE", "-15.00", on: "2026-01-31"),
            item("9", "tfsa", "FEE", "MANAGEMENT_FEE", "-16.00", on: "2025-12-05"),
            item("10", "tfsa", "FEE", "TRANSFER_FEE", "-150.00", on: "2026-04-01"),
            item("11", "tfsa", "REFUND", "TRANSFER_FEE_REFUND", "2.00", on: "2026-04-10"),
            item("12", "tfsa", "REIMBURSEMENT", "", "-5.00", on: "2026-05-01"),
            item("13", "tfsa", "REIMBURSEMENT", "CASHBACK", "3.00", on: "2026-05-02"),
            item("14", "tfsa", "NON_RESIDENT_TAX", "", "-2.70", on: "2026-06-27"),
            item("15", "tfsa", "PROMOTION", "", "25.00", on: "2026-07-02"),
            item("16", "tfsa", "DIVIDEND", "", "9.00", on: "2026-12-08", symbol: "VFV"),
            item("17", "tfsa", "DIVIDEND", "", "7.00", on: "2025-12-05", symbol: "XIC"),
            item("18", "cash", "INTEREST", "", "4.00", on: "2026-11-30"),
            item("19", "cash", "INTEREST", "FPL_INTEREST", "0.80", on: "2026-11-30"),
            item("20", "cash", "INTEREST_CHARGE", "", "-1.20", on: "2026-11-30"),
        ]
        d.applyWealthsimple(accounts: [tfsa, cash], activities: activity, from: Day(2025, 1, 1), today: today)
        let app = d.accounts[0].id
        // Typed in: never counted as income, but fees and funds go by the words alone.
        d.transactions.append(Transaction(accountID: app, date: Day(2026, 7, 1), payee: "Interest", amount: 10_000))
        d.transactions.append(Transaction(accountID: app, date: Day(2026, 8, 1), payee: "Management fee", amount: -1_000))
        d.transactions.append(Transaction(accountID: app, date: Day(2026, 8, 1), payee: "Dividend: HAND", amount: 500))
        // Renamed by the person: it's no longer known as a dividend.
        if let i = d.transactions.firstIndex(where: { $0.importHash == "ext|ws:2" }) { d.transactions[i].payee = "VCN distribution" }
        return (d, tfsa, app)
    }

    /// The words each kind of activity is saved under. Older transactions are known by these, so they stay.
    func wordsSaved() {
        let d = household().data
        let saved = Dictionary(d.transactions.compactMap { t in t.importHash.map { ($0, t.payee) } }, uniquingKeysWith: { a, _ in a })
        let words = ["1": "Dividend: VEQT", "3": "Dividend: ZAG", "4": "Dividend: ", "5": "Dividend", "6": "Dividend adjustment",
                     "7": "Management fee: gst", "8": "Management fee", "9": "Management fee", "10": "Fee",
                     "11": "Reimbursement: account transfer fee", "12": "Reimbursement", "13": "Cash back", "14": "Non-resident tax",
                     "15": "Bonus", "16": "Dividend: VFV", "17": "Dividend: XIC", "18": "Interest", "19": "Stock lending earnings",
                     "20": "Interest charge"]
        for (id, payee) in words.sorted(by: { Int($0.key)! < Int($1.key)! }) {
            expect(saved["ext|ws:\(id)"] == payee, "\(id): \(saved["ext|ws:\(id)"] ?? "nothing") for \(payee)")
        }
        expect(saved.count == 20, "\(saved.count)")
    }

    /// The year's income and charges: synced activity only, by its words, in the calendar year.
    func yearsIncomeAndCharges() {
        let income = household().data.investmentIncome(year: 2026)
        // VEQT; ZAG; "Dividend: "; "Dividend" and "Dividend adjustment"; VFV, dated after today. VCN was renamed.
        expect(income.dividends == [3: 6_100, 6: 1_800, 9: 100, 10: 250, 12: 900], "\(income.dividends)")
        // Interest and stock lending, not the interest charged, nor the interest typed in.
        expect(income.interest == [11: 480], "\(income.interest)")
        // Both management fees of 2026 and the transfer fee, not the one typed in.
        expect(income.fees == -16_600, "\(income.fees)")
        // The refund, not the reimbursement taken back, nor cash back.
        expect(income.rebates == 200 && income.foreignTax == -270, "\(income.rebates) \(income.foreignTax)")
        expect(household().data.investmentIncome(year: 2025).fees == -1_600)
    }

    /// Fees a year: management fees, typed in or synced, less what's paid back, over the 365 days to today.
    func feesAYear() {
        let (d, tfsa, _) = household()
        // -15.00, -1.00 and -10.00 typed in, less 2.00 paid back; not the transfer fee, nor the fee a year ago today.
        expect(d.feeRate(tfsa, today: today) == 2_400.0 / 1_000_000.0, "\(String(describing: d.feeRate(tfsa, today: today)))")
    }

    /// The funds a managed portfolio paid dividends from in the last year, typed in or synced, and after today too.
    func fundsOfAManagedPortfolio() {
        let funds = household().data.managedPortfolios(today: today)
        expect(funds.map(\.account.id) == ["tfsa"] && funds.first?.funds == ["", "HAND", "VEQT", "VFV", "ZAG"], "\(funds.map(\.funds))")
    }
}

extension InvestmentActivityChecks: CheckList {
    static var checks: [Check] {
        [
            ("wordsSaved", { InvestmentActivityChecks().wordsSaved() }),
            ("yearsIncomeAndCharges", { InvestmentActivityChecks().yearsIncomeAndCharges() }),
            ("feesAYear", { InvestmentActivityChecks().feesAYear() }),
            ("fundsOfAManagedPortfolio", { InvestmentActivityChecks().fundsOfAManagedPortfolio() }),
        ]
    }
}
