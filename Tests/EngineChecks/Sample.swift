import Foundation
import FinanceCore

/// A made-up household for the checks. None of it is anyone's real money.
enum Sample {
    /// What a month-end pay comes to; the checks' pay statements add up to it.
    static let monthEndNet = 4361.69

    static func make() -> AppData {
        let asOf = Day(2026, 12, 5)
        func c(_ d: Double) -> Cents { Money.cents(d) }

        // Accounts
        let chequing = Account(name: "Chequing", kind: .chequing, balance: c(1850), balanceDate: asOf,
                               lowBalanceAlert: c(300), importKey: "cheq-0")
        let savings = Account(name: "Savings", kind: .savings, balance: c(12_000), balanceDate: asOf)
        let spare = Account(name: "Spare", kind: .savings, balance: c(150), balanceDate: asOf)
        let wallet = Account(name: "Wallet", kind: .cash, balance: 0, balanceDate: asOf)
        let everyday = Account(name: "Everyday Mastercard", kind: .creditCard, balance: c(-250), balanceDate: asOf,
                               cardHabit: .payAsYouGo(lagDays: 2), paidFrom: chequing.id, importKey: "1111")
        let store = Account(name: "Store Mastercard", kind: .creditCard, balance: c(-60), balanceDate: asOf,
                            cardHabit: .statementInFull(statementDay: 20, dueDay: 15), paidFrom: chequing.id, importKey: "2222")
        let visa = Account(name: "Visa", kind: .creditCard, balance: c(-45), balanceDate: asOf,
                           cardHabit: .payAsYouGo(lagDays: 2), paidFrom: chequing.id, importKey: "3333")
        let mortgageAcct = Account(name: "Mortgage", kind: .mortgage, balance: c(-150_000), balanceDate: Day(2026, 12, 1),
                                   importKey: "loan-1", includeInCash: false)
        let upgrade = Account(name: "Home Upgrade Loan", kind: .loan, balance: c(-12_000), balanceDate: asOf, includeInCash: false)
        let accounts = [chequing, savings, spare, wallet, everyday, store, visa, mortgageAcct, upgrade]

        // Categories (Budget screen)
        func cat(_ n: String, _ g: String, _ m: Double, irregular: Bool = false, income: Bool = false) -> FinanceCore.Category {
            FinanceCore.Category(name: n, group: g, monthlyBudget: c(m), isIrregular: irregular, isIncome: income)
        }
        let cats: [FinanceCore.Category] = [
            cat("Mortgage", "Mortgage", 1800),
            cat("Extra mortgage payments", "Mortgage", 800),
            cat("Groceries", "Food", 700), cat("Takeout", "Food", 200), cat("Coffee & bakeries", "Food", 80),
            cat("Home", "Home", 400),
            cat("Utilities", "Utilities", 500),
            cat("Gifts & donations", "Gifts & donations", 100),
            cat("Loans", "Loans", 150),
            cat("Health & wellness", "Health", 120),
            cat("Subscriptions", "Subscriptions", 40),
            cat("Bank fees", "Fees", 15),
            cat("Pets & vet", "Irregular", 100, irregular: true),
            cat("Travel", "Irregular", 250, irregular: true),
            cat("Home & yard", "Irregular", 120, irregular: true),
            cat("Car", "Irregular", 150, irregular: true),
            cat("Education", "Irregular", 50, irregular: true),
            cat("Insurance", "Irregular", 60, irregular: true),
            cat("Salary", "Income", 0, income: true),
            cat("Cashback", "Income", 0, income: true),
            cat("Tax refunds", "Income", 0, income: true),
            cat("Health claims", "Income", 0, income: true),
            cat("Rebates", "Income", 0, income: true)
        ]
        func cid(_ n: String) -> UUID? { cats.first { $0.name == n }?.id }

        // Recurring rules (Recurring screen)
        let start = Day(2026, 1, 1)
        func monthly(_ d: Int, _ shift: Shift = .keep) -> Schedule { Schedule(.monthly(.day(d)), shift: shift, start: start) }
        func rule(_ name: String, _ detail: String, _ amount: Double, _ schedule: Schedule, _ from: Account, _ category: String,
                  _ match: String) -> RecurringRule {
            RecurringRule(name: name, detail: detail, direction: .expense, amount: .fixed(c(amount)), schedule: schedule,
                          accountID: from.id, categoryID: cid(category), matchText: [match])
        }
        let rules: [RecurringRule] = [
            RecurringRule(name: "Acme Robotics", detail: "Salary", direction: .income,
                          amount: .seasonal([SeasonPeriod(1, 4, c(3900)), SeasonPeriod(5, 5, c(4100)), SeasonPeriod(6, 12, c(Sample.monthEndNet))]),
                          schedule: Schedule(.twiceMonthly(.day(15), .lastBusinessDay), shift: .before, calendar: .payroll, start: start),
                          accountID: chequing.id, categoryID: cid("Salary"), matchText: ["acme robotics"]),
            RecurringRule(name: "Home upgrade loan", detail: "Loan repayment", direction: .transfer, amount: .fixed(c(150)),
                          schedule: monthly(1, .after), accountID: chequing.id, toAccountID: upgrade.id,
                          categoryID: cid("Loans"), matchText: ["upgrade loan"]),
            RecurringRule(name: "North Gas", detail: "Energy", direction: .expense,
                          amount: .seasonal([SeasonPeriod(11, 3, c(190)), SeasonPeriod(4, 10, c(120))]),
                          schedule: monthly(15), accountID: everyday.id, categoryID: cid("Utilities"), matchText: ["north gas"]),
            rule("Prairie Mutual", "Home insurance", 140, monthly(12, .after), chequing, "Home", "prairie mutual"),
            rule("Metro Mobile", "Mobile", 90, monthly(24), everyday, "Utilities", "metro mobile"),
            rule("Lifeguard", "Loan insurance", 90, monthly(7, .after), chequing, "Mortgage", "lifeguard"),
            rule("CableCo", "Internet", 80, monthly(26), everyday, "Utilities", "cableco"),
            rule("Charity", "Donation", 50, monthly(18), everyday, "Gifts & donations", "charity"),
            rule("Iron Gym", "Gym", 60, monthly(15), everyday, "Health & wellness", "iron gym"),
            rule("City Water", "Water", 85, Schedule(.monthly(.last), start: start), chequing, "Utilities", "city water"),
            rule("Streaming", "Subscription", 17, monthly(6), everyday, "Subscriptions", "streaming"),
            rule("House cleaning", "Interac e-Transfer", 100, Schedule(.weekly(weeks: 1, anchor: Day(2026, 12, 2)), start: start),
                 chequing, "Home", "house cleaning"),
            rule("Service fee", "Bank plan", 15, Schedule(.monthly(.last), start: start), chequing, "Bank fees", "service fee"),
            RecurringRule(name: "Day-to-day spending", detail: "Typical week: groceries, takeout, coffee, gas",
                          direction: .expense, amount: .fixed(c(350)),
                          schedule: Schedule(.weekly(weeks: 1, anchor: Day(2026, 12, 9)), start: start), accountID: everyday.id,
                          isEstimate: true)
        ]

        // Mortgage (Mortgage screen)
        let extraWords = ["phone req", "mortgage", "mtg", "princ"]
        let mortgage = MortgageConfig(
            accountID: mortgageAcct.id, payFromAccountID: chequing.id,
            balance: c(150_000), balanceDate: Day(2026, 12, 1),
            annualRate: 0.045, compounding: .semiAnnual, daysPerYear: 365,
            payments: [
                PaymentChange(from: Day(2024, 8, 1), amount: c(1400), taxPortion: 0, note: "First in your history"),
                PaymentChange(from: Day(2026, 9, 1), amount: c(1600), taxPortion: c(250), note: "New term")
            ],
            paymentSchedule: Schedule(.monthly(.day(1)), start: Day(2024, 8, 1)),
            originalAmount: c(250_000), termName: "5-year closed", termStart: Day(2026, 8, 20), renewalDate: Day(2031, 8, 20),
            extras: [
                ExtraPaymentPlan(name: "December one-offs", amount: .fixed(c(500)),
                                 schedule: Schedule(.dates([Day(2026, 12, 15), Day(2026, 12, 31)]), shift: .before, start: Day(2026, 12, 1)),
                                 matchText: extraWords),
                ExtraPaymentPlan(name: "Mid-month", amount: .fixed(c(1200)),
                                 schedule: Schedule(.monthly(.day(15)), shift: .before, start: Day(2027, 1, 1)), matchText: extraWords),
                ExtraPaymentPlan(name: "Month-end", amount: .fixed(c(800)),
                                 schedule: Schedule(.monthly(.last), shift: .before, start: Day(2027, 1, 1)), matchText: extraWords)
            ],
            paymentMatchText: ["transfer out to loan"])

        // Import rules (Import screen)
        func pr(_ t: [String], _ cat: String? = nil, transfer: Bool = false) -> PayeeRule {
            PayeeRule(contains: t, categoryID: cat.flatMap(cid), isTransfer: transfer)
        }
        let payeeRules: [PayeeRule] = [
            pr(["acme robotics"], "Salary"),
            pr(["transfer out to loan", "transfer in cheq"], "Mortgage", transfer: true),
            pr(["principal payment", "phone req", "mtg", "princ", "mortgage"], "Extra mortgage payments", transfer: true),
            pr(["bill payment - visa"], transfer: true),
            pr(["payment thank you", "payment - thank you"], transfer: true),
            pr(["upgrade loan"], "Loans", transfer: true),
            pr(["cashback"], "Cashback"),
            pr(["transfer out to cheq", "transfer in from cheq"], transfer: true),
            pr(["service fee"], "Bank fees"),
            pr(["lifeguard"], "Mortgage"),
            pr(["city water", "north gas", "cableco"], "Utilities")
        ]

        var data = AppData(accounts: accounts, categories: cats, rules: rules, payeeRules: payeeRules,
                           mortgage: mortgage, settings: Settings())
        // The categories above are written as groups; build the tree from them.
        data.version = 1
        data.migrate()
        return data
    }
}
