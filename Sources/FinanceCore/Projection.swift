import Foundation

/// A future money movement the projection expects.
public struct ProjectedItem: Identifiable, Hashable, Sendable {
    public enum Source: Hashable, Sendable {
        case rule(UUID)
        case mortgagePayment
        case mortgageExtra(UUID)
        case cardPayment(UUID)
        /// Estimated interest on savings, growth on an investment, or the change in an asset's value.
        case interest(UUID)
        /// Retirement income from the plan on the Retirement screen: withdrawals, tax, CPP, OAS and pensions.
        case retirement(RetirementKind)
        /// Day-to-day spending from your budget's plan, spread over each week.
        case budget

        /// What a retirement item is; nil for anything else.
        public var retirement: RetirementKind? { if case .retirement(let k) = self { k } else { nil } }
    }
    /// Which of the plan's items a retirement item is, so nothing has to be read from its id.
    public enum RetirementKind: Hashable, Sendable {
        case cpp(partner: Bool)
        case oas(partner: Bool)
        /// A pension or other income from the plan, by its own id.
        case planIncome(UUID, partner: Bool)
        case gis(partner: Bool)
        /// The province's supplement for seniors, paid with GIS.
        case supplement(partner: Bool)
        /// Rent once the home's sold.
        case rent
        /// The home's value leaving its account when it's sold, and what the sale brings in.
        case homeSold, homeSale
        /// Part of a year's minimum coming out of a registered account.
        case minimum
        /// Tax held back from the item with id `from`; `rule`, the recurring item that one comes from.
        case held(from: String, rule: UUID?)
        /// A retired year's tax, settled the April after.
        case tax(year: Int)

        /// Whether it's the partner's, on the partner's return.
        public var isPartner: Bool {
            switch self {
            case .cpp(let p), .oas(let p), .planIncome(_, let p), .gis(let p), .supplement(let p): p
            default: false
            }
        }
    }
    public var id: String
    public var date: Day
    public var nominal: Day
    public var name: String
    public var detail: String
    public var accountID: UUID
    /// Signed for `accountID`.
    public var amount: Cents
    public var toAccountID: UUID?
    public var categoryID: UUID?
    public var source: Source
    public var isEstimate: Bool
    public var isTransfer: Bool
    public var isLate: Bool
    public var movedReason: String?
    /// A utility bill's lines: the bill's own once it's arrived, otherwise estimated from its template.
    public var lines: [LineItem]? = nil
    /// The bill received for this payment, when there is one.
    public var billID: UUID? = nil
    /// What comes off a pay into the group RRSP: it stands for that pay, not a payment of its own.
    public var comesWithPay: Bool = false
    /// The other side of a transfer, as `Projection.items(for:)` lists it for the account it goes to: the transfer's id.
    public var sideOf: String? = nil
}

public struct BalancePoint: Hashable, Sendable {
    public var day: Day
    public var balance: Cents
}

public struct LowPoint: Hashable, Sendable {
    public var accountID: UUID
    public var day: Day
    public var balance: Cents
    public var alert: Cents?
    public var isBelowAlert: Bool { alert.map { balance < $0 } ?? false }
    /// First day the balance comes within 2x the alert, to describe a "tight stretch".
    public var tightFrom: Day?
}

public struct Projection: Sendable {
    public var today: Day
    public var through: Day
    public var items: [ProjectedItem]
    /// End-of-day balances per account, today through `through`.
    public var daily: [UUID: [BalancePoint]]
    public var mortgage: MortgageProjection?
    public var mortgageBaseline: MortgageProjection?
    /// Occurrences you chose to skip, kept so they can be shown and restored. Not in `items` or balances.
    public var skipped: [ProjectedItem] = []
    /// The rates interest and growth were worked out with.
    public var scenario: RateScenario = .expected
    /// With a retirement plan, the days the money's gone: everything you could spend adds up to less than zero.
    public var shortfalls: [Day] = []
    /// How day-to-day spending is forecast when it follows your budget. Nil: it follows your spending estimates.
    public var budgetSpending: BudgetSpending? = nil
    /// What GIS goes by in the first year: next year's scheduled income, for each person.
    var firstTest: [(net: Double, pay: Double)] = []

    /// A recurring item's next payment: its own, not the payroll RRSP contribution that comes off a pay the same day.
    public func next(ofRule id: UUID) -> ProjectedItem? {
        items.first { $0.source == .rule(id) && !$0.comesWithPay }
    }

    /// The same forecast, ending sooner.
    func cut(to end: Day) -> Projection {
        guard end < through else { return self }
        var out = self
        out.through = end
        out.items = items.filter { $0.date <= end }
        out.skipped = skipped.filter { $0.date <= end }
        let n = today.days(until: end) + 1
        out.daily = daily.mapValues { Array($0.prefix(n)) }
        out.shortfalls = shortfalls.filter { $0 <= end }
        return out
    }

    /// Everything that moves this account's balance, including transfers coming in from other accounts
    /// (shown with the sign flipped, from this account's point of view).
    public func items(for account: UUID) -> [ProjectedItem] {
        items.compactMap { it in
            if it.accountID == account { return it }
            guard it.toAccountID == account else { return nil }
            var m = it
            m.id += "|in"
            m.sideOf = it.id
            m.amount = -it.amount
            m.accountID = account
            m.toAccountID = it.accountID
            return m
        }
    }

    /// First day the end-of-day balance drops below `threshold`, if it does within the projection.
    public func firstDay(_ account: UUID, below threshold: Cents) -> BalancePoint? {
        daily[account]?.first { $0.balance < threshold }
    }

    public func balance(_ account: UUID, on day: Day) -> Cents? {
        guard let pts = daily[account], !pts.isEmpty else { return nil }
        let i = today.days(until: day)
        return pts[max(0, min(i, pts.count - 1))].balance
    }

    /// Lowest end-of-day balance within the look-ahead window.
    public func lowPoint(_ account: UUID, within days: Int, alert: Cents?) -> LowPoint? {
        guard let all = daily[account] else { return nil }
        let pts = Array(all.prefix(days + 1))
        guard let lowIdx = pts.indices.min(by: { pts[$0].balance < pts[$1].balance }) else { return nil }
        let low = pts[lowIdx]
        // The tight stretch: walk back from the low point while the balance stays under
        // twice the alert (or within $1,000 of the low when there's no alert).
        let ceiling = alert.map { max($0 * 2, low.balance + 1) } ?? low.balance + 100_000
        var j = lowIdx
        while j > 0 && pts[j - 1].balance < ceiling { j -= 1 }
        return LowPoint(accountID: account, day: low.day, balance: low.balance, alert: alert, tightFrom: pts[j].day)
    }
}

public enum ProjectionEngine {
    /// Window for matching an imported transaction to a scheduled occurrence.
    public static let matchWindowDays = 6

    /// How far ahead putting extra away looks before you've stopped working: ten years, or to the day you stop.
    public static let extraLookAheadDays = 3653

    /// `scenario` picks the rates for interest and growth; without one, the one chosen in settings.
    /// `withoutThisMonthsPlan`: as if nothing more were spent day to day this month, to see what the plan does.
    public static func project(_ data: AppData, today: Day, months: Int? = nil, scenario: RateScenario? = nil,
                               withoutThisMonthsPlan: Bool = false) -> Projection {
        let scenario = scenario ?? data.settings.rateScenario ?? .expected
        let through = today.adding(months: months ?? data.settings.projectionMonths)
        let plan = data.resolvedRetirement
        // The first year's GIS goes by all of next year's scheduled income. A forecast that ends before next year
        // does is run that far first to find it, when anyone gets OAS in it.
        let nextYearEnd = Day(today.year + 1, 12, 31)
        let getsOAS = plan.map { p in
            ([data.retirementBenefits(p, today: today)] + (data.partnerBenefits(p, today: today).map { [$0] } ?? []))
                .contains { $0.oas($0.plan.age(on: through)) > 0 }
        } ?? false
        let firstTest = through < nextYearEnd && getsOAS
            ? run(data, today: today, through: nextYearEnd, scenario: scenario, plan: plan).firstTest : nil
        return run(data, today: today, through: through, scenario: scenario, plan: plan, trim: withoutThisMonthsPlan,
                   firstTest: firstTest)
    }

    private static func run(_ data: AppData, today: Day, through: Day, scenario: RateScenario, plan: RetirementPlan?,
                            trim: Bool = false, firstTest given: [(net: Double, pay: Double)]? = nil) -> Projection {
        let cal = BusinessCalendar(years: (today.year - 1)...(through.year + 31), settings: data.settings)
        let accounts = Dictionary(uniqueKeysWithValues: data.accounts.map { ($0.id, $0) })
        let skips = ForecastSkips(data)
        var scheduled = ScheduledItems(skips: skips, accounts: accounts, today: today)

        // The retirement plan: CPP, OAS and pensions by age, and selling the home. Every recurring item runs by its own
        // dates, jobs and transfers included: nothing is replaced when you stop working.
        // Selling the home: the day, and what stops then.
        let planned: (date: Day, sale: HomeSale)? = plan.flatMap { pl in
            pl.homeSale.flatMap { hs in
                let d = pl.saleDay(hs)
                return d > today && accounts[hs.homeAccountID] != nil ? (d, hs) : nil
            }
        }
        let sale = planned.flatMap { $0.date <= through ? $0 : nil }

        // 1. Recurring rules, then 2. the mortgage.
        let afterEnd = RuleForecast.add(data, to: &scheduled, calendar: cal, through: through, plan: plan,
                                     stops: planned.map { ($0.date, Set($0.sale.stops)) })
        let mortgage = MortgageForecast.add(data, to: &scheduled, calendar: cal, through: through, saleDate: sale?.date)

        // 2b. Day-to-day spending: your budget's plan once you've made one, in place of the spending estimates, except
        // in a month with no plan of its own.
        let budget = budgetSpending(data, today: today, through: through, items: scheduled.items, accounts: accounts,
                                    inflation: data.inflationRate, trim: trim)
        if let budget { scheduled.spend(budget) }
        var items = scheduled.items, skippedItems = scheduled.skipped

        // Today's balances: the last known balance plus what's happened since.
        var start: [UUID: Cents] = [:]
        for a in data.accounts { start[a.id] = currentBalance(a, data.transactions, today: today) }

        // 3. Credit card payments follow each card's habit.
        for card in data.accounts where card.kind == .creditCard && card.paidFrom != nil && card.cardHabit != nil {
            items += CardPayments.payments(card: card, balance: start[card.id] ?? card.balance,
                                           moves: CardPayments.moves(onto: card.id, in: items), recorded: data.transactions,
                                           today: today, calendar: cal, through: through)
        }

        items.sort { ($0.date, $0.amount > 0 ? 0 : 1, $0.name) < ($1.date, $1.amount > 0 ? 0 : 1, $1.name) }

        // 3c. Retirement income from the plan: CPP, OAS and pensions, paid into the everyday account each month. Income
        // from work and other recurring items counts toward each retired year's tax as well.
        let nDays = today.days(until: through)
        var r = RetirementForecastState()
        if let plan, let into = data.everydayAccount(plan) {
            r = RetirementForecastState(plan: plan, into: into.id)
            items += PlanIncomeForecast.incomes(data, plan: plan, into: into.id, today: today, through: through, state: &r)
        }
        r.countRecurringIncome(items, data: data)

        // 3d. Rent once the home's sold, from the everyday account.
        if let sale, let plan, let into = r.into, sale.sale.rentMonthly > 0 {
            items += PlanIncomeForecast.rent(data, plan: plan, sale: sale, into: into, today: today, through: through)
            items.sort { ($0.date, $0.amount > 0 ? 0 : 1, $0.name) < ($1.date, $1.amount > 0 ? 0 : 1, $1.name) }
        }

        // 3e. What's scheduled to leave an investment or a registered account, or go into a loan, isn't known until its
        //     day: what's there, what a LIF's yearly maximum allows, the tax held back, and what's left of the loan.
        var leaving: [Int: [Int]] = [:]
        // What each withdrawal of yours is counted on for, toward its year's minimum: for a loan, what will be left on it.
        var announced: [Int: Cents] = [:]
        var owed = Dictionary(data.accounts.filter { $0.kind == .loan }.map { ($0.id, max(0, -(start[$0.id] ?? $0.balance))) }, uniquingKeysWith: { a, _ in a })
        func counted(_ gross: Cents, from: UUID, to: UUID?, on d: Day) -> Cents {
            var gross = gross
            if let to, let left = owed[to] { gross = min(gross, left); owed[to] = left - gross }
            guard plan != nil, let a = accounts[from], a.taxedWithdrawals, MoneyOut.way(from: a, to: to.flatMap { accounts[$0] }) == .withdrawal else { return 0 }
            r.out.schedule(gross, from: from, year: d.year)
            return gross
        }
        for i in items.indices {
            let it = items[i], day = today.days(until: it.date)
            guard it.amount < 0, day >= 0, day <= nDays, let from = accounts[it.accountID] else { continue }
            guard from.stopsAtZero || it.toAccountID.flatMap({ owed[$0] }) != nil else { continue }
            leaving[day, default: []].append(i)
            announced[i] = counted(-it.amount, from: from.id, to: it.toAccountID, on: it.date)
        }
        for x in afterEnd.sorted(by: { $0.on < $1.on }) { _ = counted(x.gross, from: x.from, to: x.to, on: x.on) }

        // 4. Daily balances, a day at a time across the accounts. Transfers credit the destination too.
        var daily: [UUID: [BalancePoint]] = [:]
        let list = data.accounts.filter { $0.kind != .mortgage }
        let slot = Dictionary(list.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        var delta = [[Cents]](repeating: [Cents](repeating: 0, count: nDays + 1), count: list.count)
        let later = Set(leaving.values.joined())
        for (x, it) in items.enumerated() where !later.contains(x) {
            let i = today.days(until: it.date)
            guard i >= 0, i <= nDays else { continue }
            if let k = slot[it.accountID] { delta[k][i] += it.amount }
            if let to = it.toAccountID, let k = slot[to] { delta[k][i] -= it.amount }
        }
        var made: [ProjectedItem] = []
        let saleIndex = sale.map { today.days(until: $0.date) }
        let intoSlot = r.into.flatMap { slot[$0] }
        // A bill still has to be paid when the account it's paid from can't: it comes out of the everyday account.
        // With no account that can go below zero, it's left unpaid and the day is short.
        let canPay = list.indices.filter { list[$0].kind.isCash && !list[$0].stopsAtZero }
        let otherwise = canPay.first { $0 == intoSlot } ?? canPay.first { list[$0].kind == .chequing } ?? canPay.first
        let saleInto: UUID? = plan.flatMap { data.homeSaleAccount($0)?.id }
        let saleSlot = saleInto.flatMap { slot[$0] }

        // Interest accrues on each day's closing balance and is paid on the last day of the month.
        // For savings, days already gone this month are taken at today's balance. An investment's balance is its
        // market value, which already includes them. Its return is an effective yearly rate.
        // An asset can lose value too (a car), so its rate may be negative.
        var bal = list.map { start[$0.id] ?? $0.balance }
        let rate: [Double] = list.map { a in
            let yearly = a.kind.isAsset ? max(a.rate(scenario) ?? 0, -0.99) : a.kind.earns ? max(a.rate(scenario) ?? 0, 0) : 0
            return a.kind.isValuedByHand ? pow(1 + yearly, 1.0 / 365) - 1 : yearly / 365
        }
        var accrued: [Double] = list.indices.map { k in
            list[k].kind.isValuedByHand ? 0 : rate[k] * Double(max(bal[k], 0)) * Double(today.day - 1)
        }
        var points = [[BalancePoint]](repeating: [], count: list.count)
        for k in list.indices { points[k].reserveCapacity(nDays + 1) }
        var shortDays: [Day] = []
        // Transfers with no set amount, by the day each is due.
        struct Need { var rule: RecurringRule; var from: Int; var to: Int; var days: [Int: Day] }
        var needs: [Need] = []
        if intoSlot != nil {
            for rule in data.rules where rule.isActive && rule.asNeeded == true && rule.direction == .transfer {
                guard let f = slot[rule.accountID], let t = rule.toAccountID.flatMap({ slot[$0] }), f != t, f == intoSlot || t == intoSlot else { continue }
                var days: [Int: Day] = [:]
                for o in rule.schedule.occurrences(from: today, through: through, calendar: cal) { days[today.days(until: o.actual)] = o.nominal }
                if !days.isEmpty { needs.append(Need(rule: rule, from: f, to: t, days: days)) }
            }
        }
        // Transfers of everything in an account, by the day each is due.
        var wholes: [Need] = []
        for rule in data.rules where rule.isActive && rule.wholeBalance == true && rule.direction == .transfer {
            guard let f = slot[rule.accountID], let t = rule.toAccountID.flatMap({ slot[$0] }), f != t else { continue }
            var days: [Int: Day] = [:]
            for o in rule.schedule.occurrences(from: today, through: through, calendar: cal) { days[today.days(until: o.actual)] = o.nominal }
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
            list.indices.compactMap { k in plan.firstMinimumYear(list[k].registration, owner: list[k].holder, today: today).map { (k, $0) } }
        } ?? []
        // A LIF's yearly maximum, from what's in it as each year starts (this year's from today).
        let maximums: [Int] = plan == nil ? [] : list.indices.filter { list[$0].registration?.hasMaximum == true }
        /// Each year's minimum and maximum, from what's in the account as it starts, by its owner's age then.
        func startYear(_ d: Day, _ bal: [Cents], _ out: inout MoneyOut) {
            guard let plan else { return }
            for m in minimums where d.year >= m.from && d > today { out.setMinimum(of: list[m.k], holding: bal[m.k], on: d, plan: plan) }
            for k in maximums { out.setMaximum(of: list[k], holding: bal[k], on: d, plan: plan) }
        }
        let minimumDay = min(max(plan?.moves?.day ?? 1, 1), 28)

        // GIS and the province's supplement, paid with OAS to whoever gets it, by the year before's income. That's only
        // known once the year's over, so the first year goes by next year's income as scheduled (pensions, CPP, pay),
        // before anything's taken from savings: all of it, even when this forecast ends sooner (`given`).
        let seniors: [AppData.RetirementBenefits] = plan.map { [data.retirementBenefits($0, today: today)] + (data.partnerBenefits($0, today: today).map { [$0] } ?? []) } ?? []
        let firstTest = given ?? r.testIncome(year: today.year + 1, today: today)
        var tests: [Int: [(net: Double, pay: Double)]] = [:]

        /// Money put into an account today by something worked out on the day.
        func credit(_ k: Int, _ i: Int, _ amount: Cents, after current: Int) {
            if k > current { delta[k][i] += amount } else { bal[k] += amount }
        }
        /// The tax held back from a transfer, listed beside it: `item`'s id and the recurring item it comes from.
        func heldBack(_ taken: MoneyOut.Taken, id: String, item: String, rule: UUID?, from a: Account, on d: Day, nominal: Day,
                      name: String) -> ProjectedItem {
            ProjectedItem(id: "retire|held|\(id)", date: d, nominal: nominal, name: "Tax held back", detail: "On \(name)",
                          accountID: a.id, amount: -taken.held, toAccountID: nil, categoryID: data.categoryID(role: .incomeTax),
                          source: .retirement(.held(from: item, rule: rule)), isEstimate: true, isTransfer: false, isLate: false,
                          movedReason: nil)
        }
        /// What came of taking money out of an account: `paidOff`, it covered what was left of a loan; `by`, the
        /// account it came out of. That's the everyday account for a bill this one couldn't pay, and nil when no account could.
        typealias Passed = (taken: MoneyOut.Taken, paidOff: Bool, by: Int?)
        /// Takes money out of an account on its day, and puts what arrives where it goes. No more goes into a loan than
        /// what's owed on it.
        func pass(_ wanted: Cents, from f: Int, to t: Int?, _ bal: inout [Cents], _ out: inout MoneyOut, year: Int, announced: Cents? = nil) -> Passed {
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
        /// The scheduled item `i` that leaves an investment or goes into a loan (`leaving`), on its day. Your own transfer
        /// brings what's left after tax, but a bill, a card or a mortgage has to be paid in full.
        func pass(_ i: Int, _ bal: inout [Cents], _ out: inout MoneyOut, year: Int) -> Passed {
            let it = items[i], counted = announced[i] ?? 0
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
        /// Makes a transfer with no set amount, once it's known: up to `wanted`, less any tax held back. A skipped one
        /// is listed with what it would move, and the money stays where it is. Gives what left the account.
        func move(_ wanted: Cents, by n: Need, on d: Day, nominal: Day, detail: (_ gross: Cents) -> String) -> Cents {
            let a = list[n.from], id = "\(n.rule.id)|\(nominal)", skipped = skips.skips(n.rule.id, on: nominal)
            var after = bal, out = r.out
            let taken = pass(wanted, from: n.from, to: n.to, &after, &out, year: d.year).taken
            guard taken.gross > 0 else { return 0 }
            let arrives = skipped ? taken.gross : taken.net
            let item = ProjectedItem(id: id, date: d, nominal: nominal, name: n.rule.name,
                                     detail: ([detail(taken.gross)] + (skipped ? [] : [taken.note].compactMap { $0 })).joined(separator: " · "),
                                     accountID: a.id, amount: -arrives, toAccountID: list[n.to].id, categoryID: n.rule.categoryID,
                                     source: .rule(n.rule.id), isEstimate: true, isTransfer: true, isLate: false, movedReason: nil)
            if skipped { skippedItems.append(item); return 0 }
            bal = after
            r.out = out
            r.count(taken, from: a, on: d, plan: plan)
            made.append(item)
            if taken.held > 0 { made.append(heldBack(taken, id: id, item: id, rule: n.rule.id, from: a, on: d, nominal: nominal, name: n.rule.name)) }
            return taken.gross
        }
        /// GIS and the province's supplement due on a day, by the year before's income: once it's all in the forecast,
        /// and until then next year's as scheduled.
        func supplements(on d: Day, _ r: RetirementForecastState)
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
            let owed = mortgage.flatMap { mp in mp.schedule.payoffDate.map { $0 > sale.date } ?? true
                ? (mp.schedule.rows.last { $0.date <= sale.date }?.balance ?? data.mortgage?.balance) : nil } ?? 0
            return (costs, owed, max(0, price - costs - owed))
        }

        /// The lowest `c` gets after today (day `i`) through day `end`, with everything that will come in and go out by
        /// then, worked out on a copy the way its own day will: what's scheduled, whole-balance transfers, each year's
        /// minimum, GIS and a home sale. `taking`: out of account `k` today first. Other as-needed transfers aren't in it, as what
        /// they move depends on this.
        func lowest(_ c: Int, after i: Int, through end: Int, taking: (k: Int, gross: Cents)? = nil) -> Cents {
            var bal = bal, r = r
            var low = bal[c]
            guard end > i else { return low }
            /// What's taken counts as income too, which the next year's GIS goes by.
            func count(_ p: Passed, from k: Int, on d: Day) { r.count(p.taken, from: list[k], on: d, plan: plan) }
            if let taking {
                let d = today.adding(days: i)
                count(pass(taking.gross, from: taking.k, to: c, &bal, &r.out, year: d.year), from: taking.k, on: d)
                bal[c] = low
            }
            for j in (i + 1)...end {
                let d = today.adding(days: j)
                if d.month == 1 && d.day == 1 { startYear(d, bal, &r.out) }
                for k in list.indices { bal[k] += delta[k][j] }
                if let sale, j == saleIndex, let home = slot[sale.sale.homeAccountID], bal[home] > 0 {
                    let proceeds = homeSale(sale, at: bal[home]).proceeds
                    bal[home] = 0
                    if let saleSlot { bal[saleSlot] += proceeds }
                }
                for x in leaving[j] ?? [] { count(pass(x, &bal, &r.out, year: d.year), from: slot[items[x].accountID]!, on: d) }
                for n in wholes where bal[n.from] > 0 {
                    guard let nominal = n.days[j], !skips.skips(n.rule.id, on: nominal) else { continue }
                    count(pass(bal[n.from], from: n.from, to: n.to, &bal, &r.out, year: d.year), from: n.from, on: d)
                }
                if intoSlot != nil {
                    for x in supplements(on: d, r) { bal[c] += x.amount }
                    if d.day == minimumDay {
                        for m in minimums where bal[m.k] > 0 {
                            let due = min(r.out.minimumDue(from: list[m.k], on: d), bal[m.k])
                            if due > 0 { count(pass(due, from: m.k, to: c, &bal, &r.out, year: d.year), from: m.k, on: d) }
                        }
                    }
                }
                low = min(low, bal[c])
            }
            return low
        }

        startYear(today, bal, &r.out)
        var gone = Set<String>()
        for i in 0...nDays {
            let d = today.adding(days: i)
            // Last year's tax, less what was held back, is known once the year's over; it's settled on April 30.
            if d.month == 1 && d.day == 1, let k = intoSlot,
               let it = r.settleTax(year: d.year - 1, data: data, today: today, through: through) {
                made.append(it)
                let j = today.days(until: it.date)
                if j <= nDays { delta[k][j] += it.amount }
            }
            if d.month == 1 && d.day == 1 && i > 0 { startYear(d, bal, &r.out) }
            // What's scheduled, account by account.
            for k in list.indices {
                let a = list[k]
                bal[k] += delta[k][i]
                if let sale, a.id == sale.sale.homeAccountID, i == saleIndex, bal[k] > 0 {
                    let price = bal[k], (costs, owed, proceeds) = homeSale(sale, at: price)
                    bal[k] = 0
                    accrued[k] = 0
                    made.append(ProjectedItem(id: "retire|HomeSold|\(sale.date)", date: sale.date, nominal: sale.date,
                                              name: "Home sold", detail: "From your retirement plan",
                                              accountID: a.id, amount: -price, toAccountID: nil, categoryID: nil,
                                              source: .retirement(.homeSold), isEstimate: true, isTransfer: false, isLate: false,
                                              movedReason: nil))
                    if let into = saleInto, proceeds > 0 {
                        var detail = "Sold for \(Money.format(price, decimals: false)), less \(Money.format(costs, decimals: false)) in costs"
                        if owed > 0 { detail += " and \(Money.format(owed, decimals: false)) left on the mortgage" }
                        made.append(ProjectedItem(id: "retire|HomeSale|\(sale.date)", date: sale.date, nominal: sale.date,
                                                  name: "Home sale", detail: detail,
                                                  accountID: into, amount: proceeds, toAccountID: nil, categoryID: nil,
                                                  source: .retirement(.homeSale), isEstimate: true, isTransfer: false, isLate: false, movedReason: nil))
                        if let t = saleSlot { credit(t, i, proceeds, after: k) }
                    }
                }
            }
            // What's scheduled to leave an investment or go into a loan, now that it's known what's there.
            var unpaid = false
            for j in leaving[i] ?? [] {
                let it = items[j], a = accounts[it.accountID]!
                let (taken, paidOff, by) = pass(j, &bal, &r.out, year: d.year)
                guard let by else { gone.insert(it.id); unpaid = true; continue }
                if list[by].id != a.id {
                    items[j].accountID = list[by].id
                    items[j].detail = [it.detail, "\(a.name) can't pay it"].filter { !$0.isEmpty }.joined(separator: " · ")
                    continue
                }
                guard taken.net > 0 else { gone.insert(it.id); continue }
                r.count(taken, from: a, on: d, plan: plan)
                let why: String? = switch taken.cut {
                case .empty: "What's left in \(a.name)"
                case .yearlyMaximum: "Cut to what's left of the LIF's yearly maximum"
                case nil: nil
                }
                items[j].amount = -taken.net
                items[j].detail = [paidOff ? "Final payment" : it.detail, why ?? "", taken.note ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
                if taken.held > 0 {
                    let rule: UUID? = if case .rule(let r) = it.source { r } else { nil }
                    made.append(heldBack(taken, id: it.id, item: it.id, rule: rule, from: a, on: it.date, nominal: it.nominal, name: it.name))
                }
            }
            // Whole-balance transfers: everything in the account goes.
            for n in wholes {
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
            if let plan, let into = r.into, let c = intoSlot {
                let supplements = supplements(on: d, r)
                if !supplements.isEmpty, d.year - 1 > today.year, tests[d.year - 1] == nil { tests[d.year - 1] = r.testIncome(year: d.year - 1, today: today) }
                for x in supplements {
                    bal[c] += x.amount
                    made.append(ProjectedItem(id: "retire|\(x.key)|\(x.who == 1 ? "partner|" : "")\(d)", date: d, nominal: d,
                                              name: x.who == 1 ? plan.partnerItem(x.name) : x.name,
                                              detail: "Not taxed; by the year before's income, from your retirement plan",
                                              accountID: into, amount: x.amount, toAccountID: nil,
                                              categoryID: data.categories.first { $0.isIncome && $0.name == "Other income" }?.id,
                                              source: .retirement(x.kind), isEstimate: true, isTransfer: false, isLate: false, movedReason: nil))
                }
                // What's needed for the year's minimum to be on track, after today's withdrawals.
                for m in minimums where d.day == minimumDay && bal[m.k] > 0 {
                    let a = list[m.k], due = min(r.out.minimumDue(from: a, on: d), bal[m.k])
                    guard due > 0 else { continue }
                    let taken = pass(due, from: m.k, to: c, &bal, &r.out, year: d.year).taken, id = "\(a.id)|\(d)|minimum"
                    r.count(taken, from: a, on: d, plan: plan)
                    made.append(ProjectedItem(id: "retire|draw|\(id)", date: d, nominal: d, name: "\(a.name) withdrawal",
                                              detail: (["Part of the year's minimum, from your retirement plan"] + [taken.note].compactMap { $0 })
                                                  .joined(separator: " · "),
                                              accountID: a.id, amount: -taken.net, toAccountID: into, categoryID: nil,
                                              source: .retirement(.minimum), isEstimate: true, isTransfer: true, isLate: false, movedReason: nil))
                    if taken.held > 0 {
                        made.append(heldBack(taken, id: id, item: "retire|draw|\(id)", rule: nil, from: a, on: d, nominal: d,
                                             name: "the \(a.name) withdrawal"))
                    }
                }
            }
            // As-needed transfers, once the day's other money is in: each looks at the month ahead in the everyday
            // account and moves what brings its lowest point to the comfortable amount, or takes what's above it.
            if let c = intoSlot {
                for n in needs {
                    guard let nominal = n.days[i] else { continue }
                    let cushion = Cents((Double(plan?.moves?.cushion ?? 0) * r.inflated(d, today)).rounded())
                    let end = min(nDays, i + d.days(until: d.adding(months: 1)) - 1)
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
                        _ = move(take, by: n, on: d, nominal: nominal) { _ in "As needed: tops up \(list[c].name)" }
                    } else if low - cushion >= 100 {
                        _ = move(low - cushion, by: n, on: d, nominal: nominal) { _ in
                            "As needed: what's above the comfortable amount in \(list[c].name)"
                        }
                    }
                }
            }
            if unpaid || spendable.reduce(0, { $0 + r.out.canTake(from: list[$1], holding: bal[$1], year: d.year) }) < 0 { shortDays.append(d) }
            // Interest, and the day's closing balances.
            let monthEnd = d.day == Day.daysIn(d.year, d.month)
            for k in list.indices {
                if rate[k] != 0 {
                    accrued[k] += rate[k] * Double(max(bal[k], 0))
                    if monthEnd {
                        let amount = Cents(accrued[k].rounded())
                        if amount != 0 {
                            bal[k] += amount
                            made.append(interestItem(list[k], d, amount, data, scenario: scenario))
                        }
                        accrued[k] = 0
                    }
                }
                points[k].append(BalancePoint(day: d, balance: bal[k]))
            }
        }
        for k in list.indices { daily[list[k].id] = points[k] }
        if !gone.isEmpty { items.removeAll { gone.contains($0.id) } }
        if !made.isEmpty {
            items += made
            items.sort { ($0.date, $0.amount > 0 ? 0 : 1, $0.name) < ($1.date, $1.amount > 0 ? 0 : 1, $1.name) }
        }
        if let m = data.mortgage, let mp = mortgage {
            daily[m.accountID] = MortgageForecast.daily(m, mp.schedule, today: today, days: nDays, saleDate: sale?.date)
        }

        var out = Projection(today: today, through: through, items: items, daily: daily,
                             mortgage: mortgage?.schedule, mortgageBaseline: mortgage?.baseline,
                             skipped: skippedItems.sorted { ($0.date, $0.name) < ($1.date, $1.name) }, scenario: scenario)
        out.shortfalls = shortDays
        out.budgetSpending = budget?.summary
        out.firstTest = firstTest
        return out
    }

    /// How far before the balance date a typed-in entry can be and still count: a statement can lag a few days.
    /// Anything older was already in the balance (an old receipt recorded for the record, say).
    public static let typedInWindow = 7

    /// Whether a transaction has moved the balance beyond the account's last known balance: it's dated after
    /// that balance, or it was typed in after the balance was set and is dated within a week before it.
    public static func countsSinceBalance(_ t: Transaction, _ a: Account, today: Day) -> Bool {
        guard t.accountID == a.id, t.date <= today else { return false }
        if t.date > a.balanceDate { return true }
        if let r = t.recordedAt, a.balanceDate.days(until: t.date) >= -typedInWindow {
            return r > (a.balanceSetAt ?? .distantPast)
        }
        return false
    }

    /// The last known balance plus every transaction since.
    public static func currentBalance(_ a: Account, _ transactions: [Transaction], today: Day) -> Cents {
        transactions.reduce(a.balance) { countsSinceBalance($1, a, today: today) ? $0 + $1.amount : $0 }
    }

    static func interestItem(_ a: Account, _ d: Day, _ amount: Cents, _ data: AppData, scenario: RateScenario) -> ProjectedItem {
        let pct = ((a.rate(scenario) ?? 0) * 100).formatted(.number.precision(.fractionLength(0...3)))
        let which = scenario == .expected || !a.kind.hasScenarioRates ? "Estimate" : "\(scenario.label) estimate"
        let name = a.kind == .asset ? "Change in value" : a.kind == .investment ? "Expected growth" : "Interest"
        return ProjectedItem(id: "interest|\(a.id)|\(d)", date: d, nominal: d, name: name, detail: "\(which) at \(pct)% a year",
                             accountID: a.id, amount: amount, toAccountID: nil, categoryID: data.categoryID(role: .interest),
                             source: .interest(a.id), isEstimate: true, isTransfer: false, isLate: false, movedReason: nil)
    }
}
