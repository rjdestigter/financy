import Foundation

/// What's scheduled to leave an investment or a registered account, or go into a loan, isn't known until its day:
/// what's there, what a LIF's yearly maximum allows, the tax held back, and what's left of the loan.
struct Leaving {
    /// The items, by their place in the forecast's items, by day from today.
    var byDay: [Int: [Int]] = [:]
    /// What each withdrawal of yours is counted on for, toward its year's minimum: for a loan, what will be left on it.
    var announced: [Int: Cents] = [:]

    /// Finds them in `items`, and schedules your own withdrawals toward their year's minimum in `out`, also those after
    /// the forecast's end (`afterEnd`).
    static func find(in items: [ProjectedItem], afterEnd: [LaterWithdrawal], accounts: [UUID: Account], all: [Account],
                     start: [UUID: Cents], plan: RetirementPlan?, today: Day, days nDays: Int, out: inout MoneyOut) -> Leaving {
        var found = Leaving()
        var owed = Dictionary(all.filter { $0.kind == .loan }.map { ($0.id, max(0, -(start[$0.id] ?? $0.balance))) },
                              uniquingKeysWith: { a, _ in a })
        func counted(_ gross: Cents, from: UUID, to: UUID?, on d: Day) -> Cents {
            var gross = gross
            if let to, let left = owed[to] { gross = min(gross, left); owed[to] = left - gross }
            guard plan != nil, let a = accounts[from], a.taxedWithdrawals,
                  MoneyOut.way(from: a, to: to.flatMap { accounts[$0] }) == .withdrawal else { return 0 }
            out.schedule(gross, from: from, year: d.year)
            return gross
        }
        for i in items.indices {
            let it = items[i], day = today.days(until: it.date)
            guard it.amount < 0, day >= 0, day <= nDays, let from = accounts[it.accountID] else { continue }
            guard from.stopsAtZero || it.toAccountID.flatMap({ owed[$0] }) != nil else { continue }
            found.byDay[day, default: []].append(i)
            found.announced[i] = counted(-it.amount, from: from.id, to: it.toAccountID, on: it.date)
        }
        for x in afterEnd.sorted(by: { $0.on < $1.on }) { _ = counted(x.gross, from: x.from, to: x.to, on: x.on) }
        return found
    }
}

/// The forecast a day at a time across the accounts: what's scheduled, then what's only known on its day (what leaves
/// an investment, whole-balance and as-needed transfers, the plan's minimums, GIS, the home sale, last year's tax), and
/// interest. Transfers credit the destination too.
struct DailyForecast {
    /// What came of taking money out of an account: `paidOff`, it covered what was left of a loan; `by`, the account it
    /// came out of. That's the everyday account for a bill this one couldn't pay, and nil when no account could.
    typealias Passed = (taken: MoneyOut.Taken, paidOff: Bool, by: Int?)
    typealias TestIncome = [(net: Double, pay: Double)]

    /// A transfer with no set amount, or of everything in an account, by the days it's due.
    struct Need {
        var rule: RecurringRule
        var from: Int
        var to: Int
        var days: [Int: Day]
    }

    /// What stays the same while it runs. Accounts are worked with by their place in `list`. A class, so each day's
    /// steps share it rather than copy it.
    final class Setup {
        let data: AppData
        let today: Day, through: Day, nDays: Int
        let plan: RetirementPlan?
        let scenario: RateScenario
        let accounts: [UUID: Account]
        let skips: Settlements
        let mortgage: MortgageProjection?
        let list: [Account]
        let slot: [UUID: Int]
        let sale: (date: Day, sale: HomeSale)?
        let saleIndex: Int?, saleInto: UUID?, saleSlot: Int?
        /// The home's account, sold on day `saleIndex`.
        let homeSlot: Int?
        /// The everyday account, where the plan's income lands.
        let intoSlot: Int?
        /// A bill still has to be paid when the account it's paid from can't: it comes out of the everyday account.
        /// With no account that can go below zero, it's left unpaid and the day is short.
        let otherwise: Int?
        /// Each account's daily rate of interest or growth.
        let rate: [Double]
        let needs: [Need], wholes: [Need]
        let spendable: [Int]
        let minimums: [(k: Int, from: Int)], maximums: [Int]
        let minimumDay: Int
        let seniors: [AppData.RetirementBenefits]
        let firstTest: TestIncome
        let otherIncome: UUID?

        init(data: AppData, today: Day, through: Day, nDays: Int, plan: RetirementPlan?, scenario: RateScenario,
             accounts: [UUID: Account], skips: Settlements, mortgage: MortgageProjection?, list: [Account], slot: [UUID: Int],
             sale: (date: Day, sale: HomeSale)?, saleIndex: Int?, saleInto: UUID?, saleSlot: Int?, homeSlot: Int?, intoSlot: Int?,
             otherwise: Int?,
             rate: [Double], needs: [Need], wholes: [Need], spendable: [Int], minimums: [(k: Int, from: Int)], maximums: [Int],
             minimumDay: Int, seniors: [AppData.RetirementBenefits], firstTest: TestIncome, otherIncome: UUID?) {
            self.data = data; self.today = today; self.through = through; self.nDays = nDays; self.plan = plan
            self.scenario = scenario; self.accounts = accounts; self.skips = skips; self.mortgage = mortgage; self.list = list
            self.slot = slot; self.sale = sale; self.saleIndex = saleIndex; self.saleInto = saleInto; self.saleSlot = saleSlot
            self.homeSlot = homeSlot
            self.intoSlot = intoSlot; self.otherwise = otherwise; self.rate = rate; self.needs = needs; self.wholes = wholes
            self.spendable = spendable; self.minimums = minimums; self.maximums = maximums; self.minimumDay = minimumDay
            self.seniors = seniors; self.firstTest = firstTest; self.otherIncome = otherIncome
        }

        /// Each year's minimum and maximum, from what's in the account as it starts, by its owner's age then.
        func startYear(_ d: Day, _ bal: [Cents], _ out: inout MoneyOut) {
            guard let plan else { return }
            for m in minimums where d.year >= m.from && d > today { out.setMinimum(of: list[m.k], holding: bal[m.k], on: d, plan: plan) }
            for k in maximums { out.setMaximum(of: list[k], holding: bal[k], on: d, plan: plan) }
        }

        /// Takes money out of an account on its day, and puts what arrives where it goes. No more goes into a loan than
        /// what's owed on it.
        func pass(_ wanted: Cents, from f: Int, to t: Int?, _ bal: inout [Cents], _ out: inout MoneyOut, year: Int,
                  announced: Cents? = nil) -> Passed {
            let a = list[f], b = t.map { list[$0] }, owed = b?.kind == .loan ? max(0, -bal[t!]) : nil
            guard owed != 0 else {
                if let announced { out.schedule(-announced, from: a.id, year: year) }
                return (MoneyOut.Taken(gross: 0), false, f)
            }
            let before = out
            var taken = out.take(wanted, from: a, to: b, holding: bal[f], year: year, announced: announced), paidOff = false
            if let owed, taken.net > owed {
                out = before
                taken = out.pay(owed, from: a, to: b, holding: bal[f], year: year, announced: announced)
                paidOff = true
            }
            bal[f] -= taken.gross
            if let t { bal[t] += taken.net }
            return (taken, paidOff, f)
        }

        /// A scheduled item that leaves an investment or goes into a loan, on its day, counted on for `counted`. Your own
        /// transfer brings what's left after tax, but a bill, a card or a mortgage has to be paid in full.
        func pass(item it: ProjectedItem, counted: Cents, _ bal: inout [Cents], _ out: inout MoneyOut, year: Int) -> Passed {
            let f = slot[it.accountID]!, t = it.toAccountID.flatMap { slot[$0] }, wanted = -it.amount
            if it.isTransfer, case .rule = it.source { return pass(wanted, from: f, to: t, &bal, &out, year: year, announced: counted) }
            let before = out
            var taken = out.pay(wanted, from: list[f], to: t.map { list[$0] }, holding: bal[f], year: year, announced: counted)
            let by = taken.net == wanted ? f : otherwise
            if taken.net < wanted {
                out = before
                out.schedule(-counted, from: it.accountID, year: year)
                taken = MoneyOut.Taken(gross: 0)
            }
            if let by {
                bal[by] -= by == f ? taken.gross : wanted
                if let t { bal[t] += wanted }
            }
            return (taken, false, by)
        }

        /// GIS and the province's supplement due on a day, by the year before's income: once it's all in the forecast
        /// (`tests`), and until then next year's as scheduled.
        func supplements(on d: Day, _ r: RetirementForecastState, tests: [Int: TestIncome])
            -> [(who: Int, key: String, kind: ProjectedItem.RetirementKind, name: String, amount: Cents)] {
            guard d.day == 27, !seniors.isEmpty else { return [] }
            let gets = seniors.map { $0.oas($0.plan.age(on: d)) > 0 }
            guard gets.contains(true) else { return [] }
            let year = d.year - 1
            let test = year <= today.year ? firstTest : (tests[year] ?? r.testIncome(year: year, today: today))
            let people = test.prefix(seniors.count)
            let income = max(0, people.reduce(0) { $0 + $1.net - SeniorsSupplements.payExempt($1.pay) })
            let alberta = max(0, people.reduce(0) { $0 + $1.net - min($1.pay, 3_600) })
            var out: [(who: Int, key: String, kind: ProjectedItem.RetirementKind, name: String, amount: Cents)] = []
            for (who, getsOAS) in gets.enumerated() where getsOAS {
                let h: Pensioners = seniors.count == 1 ? .single : gets.allSatisfy { $0 } ? .both : .one
                let gis = SeniorsSupplements.gis(income: income, h)
                let province = SeniorsSupplements.provincial(data.settings.home, income: income, albertaIncome: alberta, h, gis: gis)
                let partner = who == 1
                let paid: [(String, ProjectedItem.RetirementKind, String, Double)] = [
                    ("GIS", .gis(partner: partner), "GIS", gis),
                    ("Supplement", .supplement(partner: partner), province?.name ?? "", province?.monthly ?? 0),
                ]
                for (key, kind, name, monthly) in paid where monthly > 0 {
                    let amount = Cents((monthly * 100 * r.inflated(d, today)).rounded())
                    if amount > 0 { out.append((who, key, kind, name, amount)) }
                }
            }
            return out
        }

        /// What selling the home brings in, after its costs and what's left on the mortgage.
        func homeSale(_ sale: (date: Day, sale: HomeSale), at price: Cents) -> (costs: Cents, owed: Cents, proceeds: Cents) {
            let costs = Cents((Double(price) * sale.sale.sellingCosts).rounded())
            let owed = mortgage.flatMap { mp in mp.payoffDate.map { $0 > sale.date } ?? true
                ? (mp.rows.last { $0.date <= sale.date }?.balance ?? data.mortgage?.balance) : nil } ?? 0
            return (costs, owed, max(0, price - costs - owed))
        }

        /// The tax held back from a transfer, listed beside it, the item with id `item`.
        func heldBack(_ taken: MoneyOut.Taken, id: String, item: String, from a: Account, on d: Day, nominal: Day,
                      name: String) -> ProjectedItem {
            ProjectedItem(id: "retire|held|\(id)", date: d, nominal: nominal, name: "Tax held back", detail: "On \(name)",
                          accountID: a.id, amount: -taken.held, toAccountID: nil, categoryID: data.categoryID(role: .incomeTax),
                          source: .retirement(.held), isEstimate: true, isTransfer: false, isLate: false,
                          movedReason: nil, heldFrom: item)
        }
    }

    let s: Setup
    let leaving: Leaving
    /// The forecast's items so far. What leaves an investment or goes into a loan is settled on its day.
    var items: [ProjectedItem]
    var r: RetirementForecastState
    /// Each account's balance, and what's scheduled to change it on each day.
    var bal: [Cents]
    var delta: [[Cents]]
    /// Interest and growth so far this month, paid on its last day.
    var accrued: [Double]
    var points: [[BalancePoint]]
    /// Items only known on their day, and transfers worked out on their day that you skipped.
    var made: [ProjectedItem] = []
    var skipped: [ProjectedItem] = []
    var shortDays: [Day] = []
    /// Each year's income for GIS once it's all in the forecast.
    var tests: [Int: TestIncome] = [:]
    /// Items nothing could pay, or that took nothing, which come out of the forecast.
    var gone = Set<String>()

    /// `given`: the first year's income for GIS, from a longer forecast, when this one ends before next year does.
    init(_ data: AppData, today: Day, through: Day, plan: RetirementPlan?, scenario: RateScenario, calendar cal: BusinessCalendar,
         accounts: [UUID: Account], skips: Settlements, mortgage: MortgageProjection?, sale: (date: Day, sale: HomeSale)?,
         items: [ProjectedItem], leaving: Leaving, start: [UUID: Cents], state r: RetirementForecastState, firstTest given: TestIncome?) {
        let nDays = today.days(until: through)
        let list = data.accounts.filter { $0.kind != .mortgage }
        let slot = Dictionary(list.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        var delta = [[Cents]](repeating: [Cents](repeating: 0, count: nDays + 1), count: list.count)
        let later = Set(leaving.byDay.values.joined())
        for (x, it) in items.enumerated() where !later.contains(x) {
            let i = today.days(until: it.date)
            guard i >= 0, i <= nDays else { continue }
            if let k = slot[it.accountID] { delta[k][i] += it.amount }
            if let to = it.toAccountID, let k = slot[to] { delta[k][i] -= it.amount }
        }
        let intoSlot = r.into.flatMap { slot[$0] }
        let canPay = list.indices.filter { list[$0].kind.isCash && !list[$0].stopsAtZero }
        let saleInto: UUID? = plan.flatMap { data.homeSaleAccount($0)?.id }

        // Interest accrues on each day's closing balance and is paid on the last day of the month.
        // For savings, days already gone this month are taken at today's balance. An investment's balance is its
        // market value, which already includes them. Its return is an effective yearly rate.
        // An asset can lose value too (a car), so its rate may be negative.
        let bal = list.map { start[$0.id] ?? $0.balance }
        let rate: [Double] = list.map { a in
            let yearly = a.kind.isAsset ? max(a.rate(scenario) ?? 0, -0.99) : a.kind.earns ? max(a.rate(scenario) ?? 0, 0) : 0
            return a.kind.isValuedByHand ? pow(1 + yearly, 1.0 / 365) - 1 : yearly / 365
        }
        accrued = list.indices.map { k in
            list[k].kind.isValuedByHand ? 0 : rate[k] * Double(max(bal[k], 0)) * Double(today.day - 1)
        }
        points = [[BalancePoint]](repeating: [], count: list.count)
        for k in list.indices { points[k].reserveCapacity(nDays + 1) }

        // Transfers with no set amount, by the day each is due, and transfers of everything in an account.
        func dueDays(_ rule: RecurringRule) -> [Int: Day] {
            var days: [Int: Day] = [:]
            for o in rule.schedule.occurrences(from: today, through: through, calendar: cal) {
                days[today.days(until: o.actual)] = o.nominal
            }
            return days
        }
        var needs: [Need] = []
        if intoSlot != nil {
            for rule in data.rules where rule.isActive && rule.asNeeded == true && rule.direction == .transfer {
                guard let f = slot[rule.accountID], let t = rule.toAccountID.flatMap({ slot[$0] }), f != t,
                      f == intoSlot || t == intoSlot else { continue }
                let days = dueDays(rule)
                if !days.isEmpty { needs.append(Need(rule: rule, from: f, to: t, days: days)) }
            }
        }
        var wholes: [Need] = []
        for rule in data.rules where rule.isActive && rule.wholeBalance == true && rule.direction == .transfer {
            guard let f = slot[rule.accountID], let t = rule.toAccountID.flatMap({ slot[$0] }), f != t else { continue }
            let days = dueDays(rule)
            if !days.isEmpty { wholes.append(Need(rule: rule, from: f, to: t, days: days)) }
        }
        // The money's gone on a day everything you could spend adds up to less than zero. A LIF counts only up to what's
        // left of the year's maximum, which is all that can come out of it before January.
        let spendable = plan == nil ? [] : list.indices.filter {
            [.chequing, .savings, .cash, .investment, .creditCard].contains(list[$0].kind) && list[$0].registration?.isLockedIn != true
        }
        // Accounts a yearly minimum comes out of, from the first year it does. It's paid monthly, as most RRIFs pay
        // it, on the plan's day for moving money: by each month, that month's twelfth of the year's minimum has come
        // out, counting your own withdrawals, so the year's is out by December. It lands in the everyday account, like
        // other income.
        let minimums: [(k: Int, from: Int)] = plan.map { plan in
            list.indices.compactMap { k in
                plan.firstMinimumYear(list[k].registration, owner: list[k].holder, today: today).map { (k, $0) }
            }
        } ?? []
        // A LIF's yearly maximum, from what's in it as each year starts (this year's from today).
        let maximums: [Int] = plan == nil ? [] : list.indices.filter { list[$0].registration?.hasMaximum == true }
        // GIS and the province's supplement, paid with OAS to whoever gets it, by the year before's income. That's only
        // known once the year's over, so the first year goes by next year's income as scheduled (pensions, CPP, pay),
        // before anything's taken from savings: all of it, even when this forecast ends sooner (`given`).
        let seniors: [AppData.RetirementBenefits] = plan.map {
            [data.retirementBenefits($0, today: today)] + (data.partnerBenefits($0, today: today).map { [$0] } ?? [])
        } ?? []

        s = Setup(data: data, today: today, through: through, nDays: nDays, plan: plan, scenario: scenario, accounts: accounts,
                  skips: skips, mortgage: mortgage, list: list, slot: slot, sale: sale,
                  saleIndex: sale.map { today.days(until: $0.date) }, saleInto: saleInto, saleSlot: saleInto.flatMap { slot[$0] },
                  homeSlot: sale.flatMap { slot[$0.sale.homeAccountID] }, intoSlot: intoSlot,
                  otherwise: canPay.first { $0 == intoSlot } ?? canPay.first { list[$0].kind == .chequing } ?? canPay.first,
                  rate: rate, needs: needs, wholes: wholes, spendable: spendable, minimums: minimums, maximums: maximums,
                  minimumDay: min(max(plan?.moves?.day ?? 1, 1), 28), seniors: seniors,
                  firstTest: given ?? r.testIncome(year: today.year + 1, today: today),
                  otherIncome: data.categories.first { $0.isIncome && $0.name == "Other income" }?.id)
        self.leaving = leaving
        self.items = items
        self.r = r
        self.bal = bal
        self.delta = delta
    }

    /// Runs every day from today through the end.
    mutating func run() {
        s.startYear(s.today, bal, &r.out)
        for i in 0...s.nDays {
            let d = s.today.adding(days: i)
            if d.month == 1 && d.day == 1 { settleLastYearsTax(on: d) }
            if d.month == 1 && d.day == 1 && i > 0 { s.startYear(d, bal, &r.out) }
            scheduled(i)
            let unpaid = payLeaving(i, on: d)
            moveWholeBalances(i, on: d)
            planIncome(on: d)
            moveAsNeeded(i, on: d)
            close(on: d, unpaid: unpaid)
        }
    }

    /// The forecast's balances, by account.
    var daily: [UUID: [BalancePoint]] {
        var out: [UUID: [BalancePoint]] = [:]
        for k in s.list.indices { out[s.list[k].id] = points[k] }
        return out
    }

    // MARK: - Each day's steps

    /// Last year's tax, less what was held back, is known once the year's over; it's settled on April 30.
    mutating func settleLastYearsTax(on d: Day) {
        guard let k = s.intoSlot, let it = r.settleTax(year: d.year - 1, data: s.data, today: s.today, through: s.through) else { return }
        made.append(it)
        let j = s.today.days(until: it.date)
        if j <= s.nDays { delta[k][j] += it.amount }
    }

    /// What's scheduled, account by account, and the home sale on its day.
    mutating func scheduled(_ i: Int) {
        let home = s.homeSlot, saleIndex = s.saleIndex
        for k in bal.indices {
            bal[k] += delta[k][i]
            guard k == home, i == saleIndex, bal[k] > 0, let sale = s.sale else { continue }
            let a = s.list[k], price = bal[k], (costs, owed, proceeds) = s.homeSale(sale, at: price)
            bal[k] = 0
            accrued[k] = 0
            made.append(ProjectedItem(id: "retire|HomeSold|\(sale.date)", date: sale.date, nominal: sale.date,
                                      name: "Home sold", detail: "From your retirement plan",
                                      accountID: a.id, amount: -price, toAccountID: nil, categoryID: nil,
                                      source: .retirement(.homeSold), isEstimate: true, isTransfer: false, isLate: false,
                                      movedReason: nil))
            if let into = s.saleInto, proceeds > 0 {
                var detail = "Sold for \(Money.format(price, decimals: false)), less \(Money.format(costs, decimals: false)) in costs"
                if owed > 0 { detail += " and \(Money.format(owed, decimals: false)) left on the mortgage" }
                made.append(ProjectedItem(id: "retire|HomeSale|\(sale.date)", date: sale.date, nominal: sale.date,
                                          name: "Home sale", detail: detail,
                                          accountID: into, amount: proceeds, toAccountID: nil, categoryID: nil,
                                          source: .retirement(.homeSale), isEstimate: true, isTransfer: false, isLate: false,
                                          movedReason: nil))
                if let t = s.saleSlot { credit(t, i, proceeds, after: k) }
            }
        }
    }

    /// What's scheduled to leave an investment or go into a loan, now that it's known what's there. Gives whether
    /// something couldn't be paid at all.
    mutating func payLeaving(_ i: Int, on d: Day) -> Bool {
        let list = s.list
        var unpaid = false
        for j in leaving.byDay[i] ?? [] {
            let it = items[j], a = s.accounts[it.accountID]!
            let (taken, paidOff, by) = s.pass(item: it, counted: leaving.announced[j] ?? 0, &bal, &r.out, year: d.year)
            guard let by else { gone.insert(it.id); unpaid = true; continue }
            if list[by].id != a.id {
                items[j].accountID = list[by].id
                items[j].detail = [it.detail, "\(a.name) can't pay it"].filter { !$0.isEmpty }.joined(separator: " · ")
                continue
            }
            guard taken.net > 0 else { gone.insert(it.id); continue }
            r.count(taken, from: a, on: d, plan: s.plan)
            let why: String? = switch taken.cut {
            case .empty: "What's left in \(a.name)"
            case .yearlyMaximum: "Cut to what's left of the LIF's yearly maximum"
            case nil: nil
            }
            items[j].amount = -taken.net
            items[j].detail = [paidOff ? "Final payment" : it.detail, why ?? "", taken.note ?? ""].filter { !$0.isEmpty }
                .joined(separator: " · ")
            if taken.held > 0 {
                made.append(s.heldBack(taken, id: it.id, item: it.id, from: a, on: it.date, nominal: it.nominal, name: it.name))
            }
        }
        return unpaid
    }

    /// Whole-balance transfers: everything in the account goes.
    mutating func moveWholeBalances(_ i: Int, on d: Day) {
        let list = s.list
        for n in s.wholes {
            guard let nominal = n.days[i], bal[n.from] > 0 else { continue }
            let all = bal[n.from], a = list[n.from]
            let gross = move(all, by: n, on: d, nominal: nominal) {
                $0 == all ? "Everything in \(a.name)" : "What's left of \(a.name)'s yearly maximum"
            }
            // The month's growth so far goes with it, so nothing is left behind to be paid in at month end.
            if gross == all {
                accrued[n.to] += accrued[n.from]
                accrued[n.from] = 0
            }
        }
    }

    /// GIS and the province's supplement, and what's needed for each year's minimum to be on track after today's
    /// withdrawals, into the everyday account.
    mutating func planIncome(on d: Day) {
        let list = s.list
        guard let plan = s.plan, let into = r.into, let c = s.intoSlot else { return }
        let supplements = s.supplements(on: d, r, tests: tests)
        if !supplements.isEmpty, d.year - 1 > s.today.year, tests[d.year - 1] == nil {
            tests[d.year - 1] = r.testIncome(year: d.year - 1, today: s.today)
        }
        for x in supplements {
            bal[c] += x.amount
            made.append(ProjectedItem(id: "retire|\(x.key)|\(x.who == 1 ? "partner|" : "")\(d)", date: d, nominal: d,
                                      name: x.who == 1 ? plan.partnerItem(x.name) : x.name,
                                      detail: "Not taxed; by the year before's income, from your retirement plan",
                                      accountID: into, amount: x.amount, toAccountID: nil, categoryID: s.otherIncome,
                                      source: .retirement(x.kind), isEstimate: true, isTransfer: false, isLate: false, movedReason: nil))
        }
        for m in s.minimums where d.day == s.minimumDay && bal[m.k] > 0 {
            let a = list[m.k], due = min(r.out.minimumDue(from: a, on: d), bal[m.k])
            guard due > 0 else { continue }
            let taken = s.pass(due, from: m.k, to: c, &bal, &r.out, year: d.year).taken, id = "\(a.id)|\(d)|minimum"
            r.count(taken, from: a, on: d, plan: plan)
            made.append(ProjectedItem(id: "retire|draw|\(id)", date: d, nominal: d, name: "\(a.name) withdrawal",
                                      detail: (["Part of the year's minimum, from your retirement plan"] + [taken.note].compactMap { $0 })
                                          .joined(separator: " · "),
                                      accountID: a.id, amount: -taken.net, toAccountID: into, categoryID: nil,
                                      source: .retirement(.minimum), isEstimate: true, isTransfer: true, isLate: false, movedReason: nil))
            if taken.held > 0 {
                made.append(s.heldBack(taken, id: id, item: "retire|draw|\(id)", from: a, on: d, nominal: d,
                                       name: "the \(a.name) withdrawal"))
            }
        }
    }

    /// As-needed transfers, once the day's other money is in: each looks at the month ahead in the everyday account
    /// and moves what brings its lowest point to the comfortable amount, or takes what's above it.
    mutating func moveAsNeeded(_ i: Int, on d: Day) {
        let list = s.list
        guard let c = s.intoSlot else { return }
        for n in s.needs {
            guard let nominal = n.days[i] else { continue }
            let cushion = Cents((Double(s.plan?.moves?.cushion ?? 0) * r.inflated(d, s.today)).rounded())
            let end = min(s.nDays, i + d.days(until: d.adding(months: 1)) - 1)
            let low = lowest(c, after: i, through: end)
            if n.to == c {
                let want = cushion - low
                guard want >= 100, bal[n.from] > 0 else { continue }
                func gross(for net: Cents) -> Cents { r.out.gross(for: net, from: list[n.from], holding: bal[n.from], year: d.year) }
                var take = gross(for: want)
                // Taking it uses up the source's minimum and maximum for your own withdrawals from it ahead,
                // which can bring less in: again with it taken, until taking more changes nothing.
                for _ in 0..<4 {
                    let more = gross(for: cushion - lowest(c, after: i, through: end, taking: (n.from, take)))
                    guard more > take else { break }
                    take = more
                }
                let name = list[c].name
                _ = move(take, by: n, on: d, nominal: nominal) { _ in "As needed: tops up \(name)" }
            } else if low - cushion >= 100 {
                let name = list[c].name
                _ = move(low - cushion, by: n, on: d, nominal: nominal) { _ in
                    "As needed: what's above the comfortable amount in \(name)"
                }
            }
        }
    }

    /// Whether the day's short, then interest, and the day's closing balances.
    mutating func close(on d: Day, unpaid: Bool) {
        let list = s.list, rate = s.rate, spendable = s.spendable
        if unpaid || spendable.reduce(0, { $0 + r.out.canTake(from: list[$1], holding: bal[$1], year: d.year) }) < 0 {
            shortDays.append(d)
        }
        let monthEnd = d.day == Day.daysIn(d.year, d.month)
        for k in list.indices {
            if rate[k] != 0 {
                accrued[k] += rate[k] * Double(max(bal[k], 0))
                if monthEnd {
                    let amount = Cents(accrued[k].rounded())
                    if amount != 0 {
                        bal[k] += amount
                        made.append(ProjectionEngine.interestItem(list[k], d, amount, s.data, scenario: s.scenario))
                    }
                    accrued[k] = 0
                }
            }
            points[k].append(BalancePoint(day: d, balance: bal[k]))
        }
    }

    // MARK: - Helpers

    /// Money put into an account today by something worked out on the day.
    mutating func credit(_ k: Int, _ i: Int, _ amount: Cents, after current: Int) {
        if k > current { delta[k][i] += amount } else { bal[k] += amount }
    }

    /// Makes a transfer with no set amount, once it's known: up to `wanted`, less any tax held back. A skipped one
    /// is listed with what it would move, and the money stays where it is. Gives what left the account.
    mutating func move(_ wanted: Cents, by n: Need, on d: Day, nominal: Day, detail: (_ gross: Cents) -> String) -> Cents {
        let list = s.list
        let a = list[n.from], id = "\(n.rule.id)|\(nominal)", isSkipped = s.skips.isSkipped(n.rule.id, on: nominal)
        var after = bal, out = r.out
        let taken = s.pass(wanted, from: n.from, to: n.to, &after, &out, year: d.year).taken
        guard taken.gross > 0 else { return 0 }
        let arrives = isSkipped ? taken.gross : taken.net
        let item = ProjectedItem(id: id, date: d, nominal: nominal, name: n.rule.name,
                                 detail: ([detail(taken.gross)] + (isSkipped ? [] : [taken.note].compactMap { $0 }))
                                     .joined(separator: " · "),
                                 accountID: a.id, amount: -arrives, toAccountID: list[n.to].id, categoryID: n.rule.categoryID,
                                 source: .rule(n.rule.id), isEstimate: true, isTransfer: true, isLate: false, movedReason: nil)
        if isSkipped { skipped.append(item); return 0 }
        bal = after
        r.out = out
        r.count(taken, from: a, on: d, plan: s.plan)
        made.append(item)
        if taken.held > 0 {
            made.append(s.heldBack(taken, id: id, item: id, from: a, on: d, nominal: nominal, name: n.rule.name))
        }
        return taken.gross
    }

    /// The lowest `c` gets after day `i` through day `end`, worked out on a copy the way each day will, but for other
    /// as-needed transfers: what they move depends on this. `taking`: out of account `k` today first.
    func lowest(_ c: Int, after i: Int, through end: Int, taking: (k: Int, gross: Cents)? = nil) -> Cents {
        let list = s.list
        var bal = bal, r = r
        var low = bal[c]
        guard end > i else { return low }
        /// What's taken counts as income too, which the next year's GIS goes by.
        func count(_ p: Passed, from k: Int, on d: Day) { r.count(p.taken, from: list[k], on: d, plan: s.plan) }
        if let taking {
            let d = s.today.adding(days: i)
            count(s.pass(taking.gross, from: taking.k, to: c, &bal, &r.out, year: d.year), from: taking.k, on: d)
            bal[c] = low
        }
        for j in (i + 1)...end {
            let d = s.today.adding(days: j)
            if d.month == 1 && d.day == 1 { s.startYear(d, bal, &r.out) }
            for k in list.indices { bal[k] += delta[k][j] }
            if let sale = s.sale, j == s.saleIndex, let home = s.slot[sale.sale.homeAccountID], bal[home] > 0 {
                let proceeds = s.homeSale(sale, at: bal[home]).proceeds
                bal[home] = 0
                if let saleSlot = s.saleSlot { bal[saleSlot] += proceeds }
            }
            for x in leaving.byDay[j] ?? [] {
                let it = items[x]
                count(s.pass(item: it, counted: leaving.announced[x] ?? 0, &bal, &r.out, year: d.year), from: s.slot[it.accountID]!, on: d)
            }
            for n in s.wholes where bal[n.from] > 0 {
                guard let nominal = n.days[j], !s.skips.isSkipped(n.rule.id, on: nominal) else { continue }
                count(s.pass(bal[n.from], from: n.from, to: n.to, &bal, &r.out, year: d.year), from: n.from, on: d)
            }
            if s.intoSlot != nil {
                for x in s.supplements(on: d, r, tests: tests) { bal[c] += x.amount }
                if d.day == s.minimumDay {
                    for m in s.minimums where bal[m.k] > 0 {
                        let due = min(r.out.minimumDue(from: list[m.k], on: d), bal[m.k])
                        if due > 0 { count(s.pass(due, from: m.k, to: c, &bal, &r.out, year: d.year), from: m.k, on: d) }
                    }
                }
            }
            low = min(low, bal[c])
        }
        return low
    }
}
