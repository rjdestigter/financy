import Foundation

/// A made-up household to show people the app with: about two years of activity up to `today`, a mortgage, pay
/// statements, bills and investments. Nothing here comes from your data; the same `today` always gives the same data.
public enum Demo {
    public static let profileName = "Demo"

    public static func make(today: Day) -> AppData {
        var rng = DemoRandom(seed: 20_261_205)
        func c(_ d: Double) -> Cents { Money.cents(d) }
        let start = Day(today.year - 1, 1, 1)
        let yesterday = today.adding(days: -1)
        let cal = BusinessCalendar(years: (start.year - 1)...(today.year + 2))

        // Accounts
        let chequing = Account(name: "Everyday Chequing", kind: .chequing, balance: c(3_184.52), balanceDate: today,
                               lowBalanceAlert: c(500), importKey: "chq-4821")
        var savings = Account(name: "High-Interest Savings", kind: .savings, balance: c(12_640.18), balanceDate: today, importKey: "sav-0937")
        savings.interestRate = 0.0275
        // The cards owe what their entries say; worked out once those are made, below.
        var visa = Account(name: "Rewards Visa", kind: .creditCard, balance: 0, balanceDate: today,
                           cardHabit: .statementInFull(statementDay: 18, dueDay: 12), paidFrom: chequing.id, importKey: "4510")
        var mastercard = Account(name: "Cashback Mastercard", kind: .creditCard, balance: 0, balanceDate: today,
                                 cardHabit: .payAsYouGo(lagDays: 3), paidFrom: chequing.id, importKey: "5287")
        let mortgageAcct = Account(name: "Mortgage", kind: .mortgage, balance: 0, balanceDate: today.firstOfMonth,
                                   importKey: "mtg-1", includeInCash: false)
        let carLoan = Account(name: "Car loan", kind: .loan, balance: c(-14_380), balanceDate: today, includeInCash: false)
        func invest(_ name: String, _ ws: String, _ reg: Registration?, kind: AccountKind = .investment) -> Account {
            var a = Account(name: name, kind: kind, balance: 0, balanceDate: today, includeInCash: false)
            a.registration = reg; a.wealthsimpleID = ws
            return a
        }
        var tfsa = invest("TFSA", "demo-tfsa", .tfsa)
        var rrsp = invest("RRSP", "demo-rrsp", .rrsp)
        var groupRRSP = invest("Group RRSP", "group-demo-rrsp", .rrsp)
        var wsCash = invest("Wealthsimple Cash", "demo-cash", nil, kind: .savings)

        // Categories, written as groups; the tree is built from them below.
        func cat(_ n: String, _ g: String, _ m: Double, irregular: Bool = false, income: Bool = false) -> Category {
            Category(name: n, group: g, monthlyBudget: c(m), isIrregular: irregular, isIncome: income)
        }
        let cats: [Category] = [
            cat("Mortgage", "Mortgage", 2_148.60),
            cat("Groceries", "Food", 1_150), cat("Takeout", "Food", 300), cat("Coffee", "Food", 70),
            cat("Home", "Home", 220), cat("Household supplies", "Home", 90),
            cat("Utilities", "Utilities", 600),
            cat("Gas & parking", "Transportation", 300), cat("Car loan", "Transportation", 412.37),
            cat("Kids' activities", "Kids", 240), cat("Childcare", "Kids", 650),
            cat("Health & wellness", "Health", 220),
            cat("Subscriptions", "Subscriptions", 62),
            cat("Gifts & donations", "Gifts & donations", 120),
            cat("Bank fees", "Fees", 4),
            cat("Travel", "Irregular", 4_200.0 / 12, irregular: true),
            cat("Home & yard", "Irregular", 1_800.0 / 12, irregular: true),
            cat("Car", "Irregular", 1_500.0 / 12, irregular: true),
            cat("Insurance", "Irregular", 3_450.0 / 12, irregular: true),
            cat("Salary", "Income", 0, income: true), cat("Casey's pay", "Income", 0, income: true),
            cat("Side income", "Income", 0, income: true),
            cat("Investment income", "Income", 0, income: true),
            cat("Tax refunds", "Income", 0, income: true),
            cat("Child benefit", "Income", 0, income: true)
        ]
        func cid(_ n: String) -> UUID? { cats.first { $0.name == n }?.id }

        // Recurring rules
        func monthly(_ d: Int, _ shift: Shift = .keep) -> Schedule { Schedule(.monthly(.day(d)), shift: shift, start: start) }
        let payRule = RecurringRule(name: "Prairie Ridge Engineering", detail: "Salary", direction: .income, amount: .fixed(0),
                                    schedule: Schedule(.twiceMonthly(.day(15), .lastBusinessDay), shift: .before, calendar: .payroll, start: start),
                                    accountID: chequing.id, categoryID: cid("Salary"), matchText: ["prairie ridge"],
                                    note: "Paid the business day before when the 15th falls on a weekend or holiday.")
        struct Planned { var rule: RecurringRule; var jitter: Double }
        var bills: [Planned] = []
        func bill(_ name: String, _ detail: String, _ amount: AmountRule, _ s: Schedule, _ acct: Account, _ cat: String,
                  _ match: String, jitter: Double = 0, dir: Direction = .expense, to: UUID? = nil) {
            bills.append(Planned(rule: RecurringRule(name: name, detail: detail, direction: dir, amount: amount, schedule: s,
                                                  accountID: acct.id, toAccountID: to, categoryID: cid(cat), matchText: [match]),
                              jitter: jitter))
        }
        bill("Enmax", "Electricity & gas", .seasonal([SeasonPeriod(11, 3, c(265)), SeasonPeriod(4, 10, c(170))]), monthly(20), chequing,
             "Utilities", "enmax", jitter: 0.12)
        bill("City of Calgary", "Water & waste", .seasonal([SeasonPeriod(10, 5, c(118)), SeasonPeriod(6, 9, c(164))]),
             Schedule(.monthly(.last), start: start), chequing, "Utilities", "city of calgary", jitter: 0.08)
        bill("Bow Valley Health", "Casey's pay · part time", .steps([AmountStep(from: start, amount: c(1_124.60)),
                                                                     AmountStep(from: Day(today.year, 7, 1), amount: c(1_182.35))]),
             Schedule(.weekly(weeks: 2, anchor: Day(2025, 1, 10)), shift: .before, calendar: .payroll, start: start), chequing,
             "Casey's pay", "bow valley health", dir: .income)
        bill("Telus", "Internet & mobile", .fixed(c(168.35)), monthly(8), visa, "Utilities", "telus")
        bill("Intact Insurance", "Home & auto", .fixed(c(286.40)), monthly(3, .after), chequing, "Insurance", "intact")
        bill("Car loan payment", "Loan repayment", .fixed(c(412.37)), monthly(22, .after), chequing, "Car loan", "auto loan",
             dir: .transfer, to: carLoan.id)
        bill("Little Explorers Daycare", "Childcare", .fixed(c(650)), monthly(1, .after), chequing, "Childcare", "little explorers")
        bill("Netflix", "Subscription", .fixed(c(20.99)), monthly(11), visa, "Subscriptions", "netflix")
        bill("Spotify", "Family plan", .fixed(c(21.99)), monthly(27), visa, "Subscriptions", "spotify")
        bill("Cloud storage", "Subscription", .fixed(c(3.99)), monthly(5), visa, "Subscriptions", "icloud")
        bill("Gym membership", "Health", .fixed(c(64.99)), monthly(15), mastercard, "Health & wellness", "summit fitness")
        bill("Swim lessons", "Kids", .fixed(c(96)), monthly(2), visa, "Kids' activities", "aquatic centre")
        bill("Food bank", "Donation", .fixed(c(50)), monthly(10), visa, "Gifts & donations", "food bank")
        bill("Canada Child Benefit", "Government", .fixed(c(512.08)), monthly(20, .before), chequing, "Child benefit", "ccb", dir: .income)
        bill("TFSA contribution", "Automatic deposit", .fixed(c(500)), monthly(16, .after), chequing, "Salary", "wealthsimple tfsa",
             dir: .transfer, to: tfsa.id)
        bill("Savings", "Automatic transfer", .fixed(c(300)), monthly(16, .after), chequing, "Salary", "to savings", dir: .transfer, to: savings.id)
        bill("Monthly fee", "Chequing plan", .fixed(c(4)), Schedule(.monthly(.last), start: start), chequing, "Bank fees", "monthly fee")
        // Utility bills, worked out line by line.
        let templates: [String: BillTemplate] = ["Enmax": DemoBills.enmax(), "City of Calgary": DemoBills.water(),
                                                 "Telus": DemoBills.telus(promoEnds: Day(today.year, 3, 31))]
        for i in bills.indices { if let t = templates[bills[i].rule.name] { bills[i].rule.bill = t; bills[i].rule.bills = [] } }
        let estimate = RecurringRule(name: "Day-to-day spending", detail: "Typical week: groceries, takeout, coffee, gas",
                                     direction: .expense, amount: .fixed(c(520)),
                                     schedule: Schedule(.weekly(weeks: 1, anchor: Day(2026, 1, 3)), start: start), accountID: visa.id,
                                     isEstimate: true)

        // Mortgage
        let mortgage = MortgageConfig(
            accountID: mortgageAcct.id, payFromAccountID: chequing.id, balance: c(318_642.77), balanceDate: today.firstOfMonth,
            annualRate: 0.0429, compounding: .semiAnnual, daysPerYear: 365,
            payments: [PaymentChange(from: Day(2022, 6, 1), amount: c(2_076.15), taxPortion: c(298), note: "First payment"),
                       PaymentChange(from: Day(today.year - 1, 6, 1), amount: c(2_148.60), taxPortion: c(310), note: "New term")],
            paymentSchedule: Schedule(.monthly(.day(1)), start: Day(2022, 6, 1)),
            originalAmount: c(372_000), termName: "5-year fixed", termStart: Day(today.year - 1, 6, 1),
            renewalDate: Day(today.year + 4, 6, 1), prepaymentLimitPerYear: c(74_400),
            extras: [ExtraPaymentPlan(name: "Year-end lump sum", amount: .fixed(c(2_500)),
                                      schedule: Schedule(.yearly(month: 12, .day(20)), shift: .before, start: start),
                                      matchText: ["prepayment"])],
            paymentMatchText: ["mortgage payment"])

        // Payroll: two years of pay worked out the way payroll does it.
        var payroll = PayrollProfile(employer: "Prairie Ridge Engineering", ruleID: payRule.id, periodsPerYear: 24,
                                     salary: [SalaryStep(from: start, gross: c(3_791.67)),
                                              SalaryStep(from: Day(today.year, 4, 1), gross: c(3_958.33))],
                                     rrspRate: 0.04, employerRRSPRate: 0.04)
        payroll.rrspRoom = c(18_450); payroll.rrspRoomYear = today.year
        var benefitsPay = PayStatement(payDate: start, items: [PayItem(name: "Regular", kind: .earning, amount: c(3_791.67)),
                                                               PayItem(name: "Group RRSP", kind: .rrsp, amount: c(151.67)),
                                                               PayItem(name: "Health & dental", kind: .deduction, amount: c(48.20)),
                                                               PayItem(name: "Life insurance", kind: .benefit, amount: c(6.85)),
                                                               PayItem(name: "Employer RRSP match", kind: .benefit, amount: c(151.67))],
                                       net: 0)
        benefitsPay.net = benefitsPay.computedNet
        var statements: [PayStatement] = []
        for year in [start.year, today.year] {
            var p = payroll
            p.statements = [benefitsPay]
            p.statements[0].payDate = Day(year - 1, 12, 31)
            let pays = PayrollEngine.pays(p, schedule: payRule.schedule, through: min(Day(year, 12, 31), yesterday), calendar: cal, province: .alberta).scheduled
            statements += pays.values.filter { !$0.isStatement && $0.pay.payDate.year == year && $0.pay.payDate <= yesterday }.map {
                var s = $0.pay
                s.from = s.payDate.day > 20 ? Day(s.payDate.year, s.payDate.month, 16) : s.payDate.firstOfMonth
                s.to = s.payDate.day > 20 ? s.payDate.lastOfMonth : Day(s.payDate.year, s.payDate.month, 15)
                return s
            }
        }
        payroll.statements = statements.sorted { $0.payDate < $1.payDate }

        // History
        var tx: [Transaction] = []
        var n = 0
        func add(_ a: Account, _ d: Day, _ payee: String, _ amount: Cents, _ cat: String? = nil, transfer: Bool = false,
                 rule: UUID? = nil, fulfills: Day? = nil, memo: String = "", hash: String? = nil, lines: [LineItem]? = nil) {
            n += 1
            var t = Transaction(accountID: a.id, date: d, payee: payee, amount: amount, categoryID: cat.flatMap(cid),
                                isTransfer: transfer, ruleID: rule, fulfills: fulfills, memo: memo, importHash: hash ?? "demo|\(n)")
            t.lines = lines
            tx.append(t)
        }
        // Pay
        for o in payRule.schedule.occurrences(from: start, through: yesterday, calendar: cal) {
            guard let s = payroll.statement(near: o.actual) else { continue }
            add(chequing, o.actual, "Prairie Ridge Engineering payroll", s.net, "Salary", rule: payRule.id, fulfills: o.nominal)
        }
        // Bills
        for bi in bills.indices {
            let b = bills[bi]
            let r = b.rule
            let accounts = [chequing, savings, visa, mastercard, carLoan, tfsa]
            guard let from = accounts.first(where: { $0.id == r.accountID }) else { continue }
            for o in r.schedule.occurrences(from: start, through: yesterday, calendar: cal) {
                var amt = r.amount.amount(on: o.nominal)
                if b.jitter > 0 { amt = Cents((Double(amt) * (1 + rng.range(-b.jitter, b.jitter))).rounded()) }
                let catName = cats.first { $0.id == r.categoryID }?.name
                switch r.direction {
                case .income:
                    add(from, o.actual, r.name, amt, catName, rule: r.id, fulfills: o.nominal)
                case .expense:
                    if let t = r.bill {
                        let bill = DemoBills.bill(t, nominal: o.nominal, start: start, rng: &rng)
                        bills[bi].rule.bills?.append(bill)
                        add(from, o.actual, r.name, -bill.total, catName, rule: r.id, fulfills: o.nominal, lines: bill.lines)
                    } else {
                        add(from, o.actual, r.name, -amt, catName, rule: r.id, fulfills: o.nominal)
                    }
                case .transfer:
                    add(from, o.actual, r.name, -amt, r.toAccountID == carLoan.id ? catName : nil, transfer: true,
                        rule: r.id, fulfills: o.nominal)
                    if let to = accounts.first(where: { $0.id == r.toAccountID }), to.wealthsimpleID == nil {
                        add(to, o.actual, "Transfer from Everyday Chequing", amt, transfer: true)
                    }
                }
            }
        }
        // Mortgage payments and the yearly lump sum
        for o in mortgage.paymentSchedule.occurrences(from: start, through: yesterday, calendar: cal) {
            let amt = mortgage.payment(on: o.nominal)?.amount ?? 0
            add(chequing, o.actual, "Mortgage payment", -amt, "Mortgage", transfer: true, rule: mortgage.paymentRuleID, fulfills: o.nominal)
        }
        for o in mortgage.extras[0].schedule.occurrences(from: start, through: yesterday, calendar: cal) {
            add(chequing, o.actual, "Mortgage prepayment", -c(2_500), transfer: true)
        }
        // Day to day: groceries, takeout, coffee, gas, and the odd bigger purchase.
        let groceries = ["Safeway", "Sobeys", "Real Canadian Superstore", "Costco Wholesale", "Calgary Co-op", "Save-On-Foods"]
        let takeout = ["SkipTheDishes", "A&W", "Pho Hoai", "Boston Pizza", "Mucho Burrito", "Uber Eats"]
        let coffee = ["Tim Hortons", "Starbucks", "Phil & Sebastian", "Monogram Coffee"]
        let gas = ["Shell", "Petro-Canada", "Esso", "Costco Gas"]
        let health = ["Shoppers Drug Mart", "London Drugs", "Physio Plus"]
        let home = ["Canadian Tire", "Home Depot", "IKEA", "Walmart", "Amazon.ca"]
        var items: [CatalogItem] = []
        /// A shop with its receipt: most trips have one, so their lines show in Items and the budget.
        func shop(_ a: Account, _ d: Day, _ store: String, big: Bool, fallback: Cents, _ cat: String) {
            guard rng.chance(0.88) else { add(a, d, store, -fallback, cat); return }
            let lines = DemoShop.trip(store: store, day: d, start: start, big: big, rng: &rng, cid: cid, items: &items)
            add(a, d, store, -lines.reduce(0) { $0 + $1.amount }, cat, memo: "Receipt from \(store)", lines: lines)
        }
        var day = start
        while day <= yesterday {
            func card() -> Account { rng.chance(0.7) ? visa : mastercard }
            if rng.chance(day.weekday >= 6 ? 0.75 : 0.32) {
                let big = day.weekday >= 6
                shop(card(), day, rng.pick(groceries), big: big, fallback: c(rng.range(big ? 90 : 18, big ? 260 : 85)), "Groceries")
            }
            if rng.chance(day.weekday == 5 || day.weekday == 6 ? 0.55 : 0.12) {
                add(card(), day, rng.pick(takeout), -c(rng.range(18, 68)), "Takeout")
            }
            if day.weekday <= 5 && rng.chance(0.35) { add(mastercard, day, rng.pick(coffee), -c(rng.range(3.5, 9.75)), "Coffee") }
            if rng.chance(0.14) { add(card(), day, rng.pick(gas), -c(rng.range(48, 92)), "Gas & parking") }
            if rng.chance(0.05) {
                let store = rng.pick(health)
                if store == "Physio Plus" { add(card(), day, store, -c(rng.range(85, 140)), "Health & wellness") }
                else { shop(card(), day, store, big: false, fallback: c(rng.range(12, 60)), "Health & wellness") }
            }
            if rng.chance(0.07) { add(card(), day, rng.pick(home), -c(rng.range(15, 180)), "Home") }
            if day.weekday == 6 && rng.chance(0.12) { add(card(), day, rng.pick(["RONA", "Trail Appliances", "Tree Time Nursery"]),
                                                     -c(rng.range(60, 420)), "Home & yard") }
            if rng.chance(0.012) { add(visa, day, rng.pick(["Kal Tire", "Midas", "Jiffy Lube"]), -c(rng.range(90, 780)), "Car") }
            day = day.adding(days: 1)
        }
        // Trips, gifts, a tax refund and some side work.
        for y in [start.year, today.year] {
            for (m, d, payee, amount, cat) in [(3, 14, "WestJet", 1_386.40, "Travel"), (7, 9, "Banff Lodging Co", 942.18, "Travel"),
                                               (7, 11, "Parks Canada", 151.20, "Travel"), (12, 6, "Indigo", 186.55, "Gifts & donations"),
                                               (12, 13, "Toys R Us", 248.90, "Gifts & donations")] {
                let dd = Day(y, m, d)
                if dd <= yesterday { add(visa, dd, payee, -c(amount), cat) }
            }
            let refund = Day(y, 4, 24)
            if refund <= yesterday { add(chequing, refund, "CRA tax refund", c(y == start.year ? 1_412.36 : 1_688.02), "Tax refunds") }
            for m in [2, 5, 9, 11] where Day(y, m, 26) <= yesterday {
                add(chequing, Day(y, m, 26), "e-Transfer from Maple Leaf Design", c(rng.range(350, 900).rounded()), "Side income",
                    memo: "Freelance drafting")
            }
        }
        // Card payments: the Visa's statement in full, the Mastercard every few days.
        for m in stride(from: 0, through: 30, by: 1) {
            let due = Day(start.year, 1, 12).adding(months: m)
            guard due <= yesterday else { break }
            let stmtEnd = Day(due.adding(months: -1).year, due.adding(months: -1).month, 18)
            let spent = -tx.filter { $0.accountID == visa.id && $0.amount < 0 && $0.date <= stmtEnd && $0.date > stmtEnd.adding(months: -1) }
                .reduce(0) { $0 + $1.amount }
            guard spent > 0 else { continue }
            add(chequing, due, "Visa payment", -spent, transfer: true)
            add(visa, due, "Payment, thank you", spent, transfer: true)
        }
        var since = start
        for d in stride(from: start.serial + 4, through: yesterday.serial, by: 4).map(Day.init(serial:)) {
            let spent = -tx.filter { $0.accountID == mastercard.id && $0.amount < 0 && $0.date >= since && $0.date < d }.reduce(0) { $0 + $1.amount }
            since = d
            guard spent > 0 else { continue }
            add(chequing, d, "Mastercard payment", -spent, transfer: true)
            add(mastercard, d, "Payment, thank you", spent, transfer: true)
        }
        // Each card started the demo owing nothing, so it owes every purchase on it less every payment.
        func owed(_ card: Account) -> Cents { tx.filter { $0.accountID == card.id }.reduce(0) { $0 + $1.amount } }
        visa.balance = owed(visa)
        mastercard.balance = owed(mastercard)
        // Savings interest
        for m in 0..<30 {
            let d = start.adding(months: m).lastOfMonth
            guard d <= yesterday else { break }
            add(savings, d, "Interest", c(rng.range(21, 29)), "Investment income")
        }

        // Investments: weekly values for two years, holdings and income.
        func walk(_ id: String, startValue: Double, deposit: Double, every weeks: Int, drift: Double, vol: Double) -> [WSHistoryPoint] {
            var v = startValue, dep = startValue
            var out: [WSHistoryPoint] = []
            var d = start
            var i = 0
            while d <= today {
                if i > 0 {
                    v *= 1 + drift / 52 + rng.normal() * vol / sqrt(52)
                    if i % weeks == 0 { v += deposit; dep += deposit }
                }
                out.append(WSHistoryPoint(date: d, value: c(v), netDeposits: c(dep)))
                d = d.adding(days: 7); i += 1
            }
            return out
        }
        let history = [
            WSHistory(accountID: "demo-tfsa", points: walk("demo-tfsa", startValue: 28_400, deposit: 500, every: 4, drift: 0.07, vol: 0.09)),
            WSHistory(accountID: "demo-rrsp", points: walk("demo-rrsp", startValue: 46_900, deposit: 0, every: 4, drift: 0.085, vol: 0.12)),
            WSHistory(accountID: "group-demo-rrsp", points: walk("group-demo-rrsp", startValue: 15_200, deposit: 303.34, every: 2, drift: 0.07, vol: 0.10)),
            WSHistory(accountID: "demo-cash", points: walk("demo-cash", startValue: 2_400, deposit: 0, every: 4, drift: 0.03, vol: 0.0))
        ]
        func last(_ id: String) -> WSHistoryPoint { history.first { $0.accountID == id }!.points.last! }
        let wsAccounts = [
            WSAccount(id: "demo-tfsa", name: "TFSA", number: "HQ4X21T7", type: "MANAGED_TFSA",
                      value: last("demo-tfsa").value, netDeposits: last("demo-tfsa").netDeposits),
            WSAccount(id: "demo-rrsp", name: "RRSP", number: "HQ8M55R2", type: "SELF_DIRECTED_RRSP",
                      value: last("demo-rrsp").value, netDeposits: last("demo-rrsp").netDeposits),
            WSAccount(id: "group-demo-rrsp", name: "Group RRSP", type: "GROUP_RRSP",
                      value: last("group-demo-rrsp").value, netDeposits: last("group-demo-rrsp").netDeposits),
            WSAccount(id: "demo-cash", name: "Cash", number: "HQ1C08K4", type: "CASH",
                      value: last("demo-cash").value, netDeposits: last("demo-cash").netDeposits)
        ]
        tfsa.balance = last("demo-tfsa").value
        rrsp.balance = last("demo-rrsp").value
        groupRRSP.balance = last("group-demo-rrsp").value
        wsCash.balance = last("demo-cash").value
        // Expected returns, with the RRSP's range set by hand (the others use the app's defaults).
        tfsa.interestRate = 0.055
        rrsp.interestRate = 0.06; rrsp.interestRateLow = 0.025; rrsp.interestRateHigh = 0.085
        groupRRSP.interestRate = 0.055
        wsCash.interestRate = 0.0225
        let rrspValue = Double(rrsp.balance) / 100
        let holdings = [("XEQT", "iShares Core Equity ETF Portfolio", 0.58, 34.12, 0.86),
                        ("VFV", "Vanguard S&P 500 Index ETF", 0.24, 151.40, 0.79),
                        ("ZAG", "BMO Aggregate Bond Index ETF", 0.15, 13.88, 1.03),
                        ("CASH", "Global X High Interest Savings ETF", 0.03, 50.02, 1.0)].map { sym, name, share, price, cost in
            let value = rrspValue * share
            return WSHolding(accountID: "demo-rrsp", securityID: "sec-demo-\(sym.lowercased())", symbol: sym, name: name,
                             securityType: "EXCHANGE_TRADED_FUND", quantity: (value / price * 100).rounded() / 100,
                             value: c(value), bookValue: c(value * cost))
        }
        // Dividends and fees in the TFSA, interest in Cash.
        for q in 0..<12 {
            let d = Day(start.year, 3, 28).adding(months: q * 3)
            guard d <= yesterday else { break }
            for (fund, amount) in [("VEQT", 61.0), ("VCN", 22.0), ("ZAG", 18.0)] {
                add(tfsa, d, InvestmentActivity.dividend(fund: fund).payee, c(amount * rng.range(0.85, 1.15)), "Investment income", hash: "ext|ws:demo-div-\(q)-\(fund)")
            }
            add(rrsp, d, InvestmentActivity.dividend(fund: "XEQT").payee, c(rng.range(170, 230)), "Investment income", hash: "ext|ws:demo-rdiv-\(q)")
        }
        for m in 0..<30 {
            let d = start.adding(months: m).lastOfMonth
            guard d <= yesterday else { break }
            add(wsCash, d, InvestmentActivity.interest.payee, c(rng.range(5.4, 7.8)), "Investment income", hash: "ext|ws:demo-int-\(m)")
            add(tfsa, d, InvestmentActivity.managementFee.payee, -c(rng.range(14, 19)), "Bank fees", hash: "ext|ws:demo-fee-\(m)")
        }
        var link = WealthsimpleLink(email: nil)
        link.accounts = wsAccounts
        link.throughPayroll = ["group-demo-rrsp"]
        link.importFrom = start
        link.history = history
        link.holdings = holdings
        link.holdingsAsOf = today.date
        link.tfsaRoom = c(31_500); link.tfsaRoomYear = today.year
        link.tax = [start.year, today.year].map { y in
            var t = WSTaxYear(year: y, rrspContributions: y == start.year ? c(2_000) : 0,
                              interest: tx.filter { $0.accountID == wsCash.id && $0.date.year == y }.reduce(0) { $0 + $1.amount })
            t.tfsaContributions = c(500) * Cents(tx.filter { $0.ruleID != nil && $0.payee == "TFSA contribution" && $0.date.year == y }.count)
            t.tfsaWithdrawals = 0
            return t
        }

        // Import rules
        func pr(_ t: [String], _ cat: String? = nil, transfer: Bool = false) -> PayeeRule {
            PayeeRule(contains: t, categoryID: cat.flatMap(cid), isTransfer: transfer)
        }
        let payeeRules = [
            pr(["prairie ridge"], "Salary"),
            pr(["mortgage payment"], "Mortgage", transfer: true),
            pr(["visa payment", "mastercard payment", "payment, thank you"], transfer: true),
            pr(["safeway", "sobeys", "superstore", "costco wholesale", "co-op", "save-on-foods"], "Groceries"),
            pr(["skipthedishes", "uber eats", "a&w", "pizza", "burrito", "pho"], "Takeout"),
            pr(["tim hortons", "starbucks", "coffee", "phil & sebastian"], "Coffee"),
            pr(["shell", "petro-canada", "esso", "costco gas"], "Gas & parking"),
            pr(["enmax", "telus", "city of calgary"], "Utilities"),
            pr(["netflix", "spotify", "icloud"], "Subscriptions"),
            pr(["intact"], "Insurance"),
            pr(["ccb", "child benefit"], "Child benefit"),
            pr(["cra tax refund"], "Tax refunds")
        ]

        var house = Account(name: "Home", kind: .asset, balance: c(585_000), balanceDate: today, includeInCash: false)
        house.interestRate = 0.03
        var mortgageAccount = mortgageAcct
        mortgageAccount.balance = -mortgage.balance
        var data = AppData(accounts: [chequing, savings, visa, mastercard, mortgageAccount, carLoan, tfsa, rrsp, groupRRSP, wsCash, house],
                           transactions: tx.sorted { $0.date < $1.date }, categories: cats,
                           rules: [payRule] + bills.map(\.rule) + [estimate], payeeRules: payeeRules, mortgage: mortgage)
        data.payroll = payroll
        data.items = items.sorted { $0.name < $1.name }
        data.wealthsimple = link
        data.version = 1
        data.migrate()
        data.addPayrollCategories()
        // Split the pays again now that Salary, Income tax, CPP and the rest exist.
        for i in data.transactions.indices where data.transactions[i].ruleID == payRule.id { data.transactions[i].lines = nil }
        data.applyPayStatements()
        data.refreshBillEstimates()
        // The group RRSP contributions taken from each pay (Jordan's and the employer's) go into the group RRSP.
        data.payroll?.rrspAccountID = groupRRSP.id
        data.payroll?.yearlyRaise = 0.025
        // A retirement plan: born in 1987, hoping to stop at 62, with a small pension from an earlier job.
        data.retirement = RetirementPlan(
            birth: Day(1987, 4, 14), retireAge: 62, lifeExpectancy: 92, cppStartAge: 65, oasStartAge: 67,
            pensions: [RetirementIncome(name: "Former employer pension", annual: c(6_480), fromAge: 62, indexed: false)])
        // Jordan's last day at Prairie Ridge is the end of April 2049, just after turning 62. Saving into the TFSA and
        // RRSP stops then too.
        data.setLastDayOfWork(Day(2049, 4, 30))
        // Casey stops then too.
        for i in data.rules.indices where data.rules[i].name == "Bow Valley Health" { data.rules[i].schedule.end = .on(Day(2049, 4, 30)) }
        // Everyday spending, utilities and insurance follow prices; subscriptions and the loan stay as they are.
        for i in data.rules.indices where ["Day-to-day spending", "Enmax", "City of Calgary", "Intact Insurance"].contains(data.rules[i].name) {
            data.rules[i].rises = AmountRise(from: today)
        }
        // The child benefit stops when the youngest turns 18, and daycare well before.
        for i in data.rules.indices where data.rules[i].name == "Canada Child Benefit" { data.rules[i].schedule.end = .on(Day(2040, 12, 31)) }
        for i in data.rules.indices where data.rules[i].name == "Little Explorers Daycare" { data.rules[i].schedule.end = .on(Day(2029, 8, 31)) }
        for i in data.rules.indices where data.rules[i].direction == .transfer
            && [tfsa.id, rrsp.id, savings.id].contains(data.rules[i].toAccountID ?? UUID()) {
            data.rules[i].schedule.end = .on(Day(2049, 4, 30))
        }
        // $8,000 in chequing is comfortable, and extra goes into savings.
        data.retirement?.moves = AutoMoves(cushion: c(8_000), accountID: chequing.id, extraInto: savings.id)
        // At 82 the house is sold and they move to a retirement residence: $3,800 a month in today's dollars. Utilities
        // stop with the sale.
        data.retirement?.homeSale = HomeSale(homeAccountID: house.id, age: 82, intoAccountID: savings.id, rentMonthly: c(3_800),
                                             stops: data.rules.filter { ["Enmax", "City of Calgary"].contains($0.name) }.map(\.id))
        data.completePlan(today: today)
        // From the day Jordan stops they live on $6,800 a month while they're active and $5,600 from 75: what they spend
        // now carries on, and the rest is an expense of its own.
        if let plan = data.resolvedRetirement {
            let now = data.openEndedSpending(plan, today: today), later = plan.birthday(75)
            for (name, monthly, from, to) in [("Active years", c(6_800), plan.retireDay, later.adding(days: -1) as Day?),
                                              ("Later years", c(5_600), later, nil)] {
                var r = RecurringRule(name: "Extra spending: \(name)", detail: "On top of what you spend now", direction: .expense,
                                      amount: .fixed(monthly - now),
                                      schedule: Schedule(.monthly(.day(1)), start: from, end: to.map { .on($0) } ?? .never),
                                      accountID: chequing.id, isEstimate: true)
                r.rises = AmountRise(from: today)
                if to == nil { r.runsForLife = true }
                data.rules.append(r)
            }
        }
        data.suggestTransfers(today: today)
        return data
    }
}

/// A small seeded random generator (SplitMix64), so the demo comes out the same each time.
struct DemoRandom {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    mutating func range(_ a: Double, _ b: Double) -> Double { a + (b - a) * unit() }
    mutating func chance(_ p: Double) -> Bool { unit() < p }
    mutating func pick<T>(_ xs: [T]) -> T { xs[Int(next() % UInt64(xs.count))] }
    mutating func normal() -> Double {
        let u = max(unit(), 1e-12), v = unit()
        return sqrt(-2 * log(u)) * cos(2 * .pi * v)
    }
}
