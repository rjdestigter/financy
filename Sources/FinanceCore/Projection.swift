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
    /// Which of the plan's items a retirement item is, so nothing has to be read from its id. No ids in it: every item
    /// copies its source, and a `UUID` in one makes each copy and `case` a call into the runtime.
    public enum RetirementKind: Hashable, Sendable {
        case cpp(partner: Bool)
        case oas(partner: Bool)
        /// A pension or other income from the plan: whether it's taxed, and whether it's pension income.
        case planIncome(partner: Bool, taxable: Bool, isPension: Bool)
        case gis(partner: Bool)
        /// The province's supplement for seniors, paid with GIS.
        case supplement(partner: Bool)
        /// Rent once the home's sold.
        case rent
        /// The home's value leaving its account when it's sold, and what the sale brings in.
        case homeSold, homeSale
        /// Part of a year's minimum coming out of a registered account.
        case minimum
        /// Tax held back from another item, `ProjectedItem.heldFrom`.
        case held
        /// A retired year's tax, settled the April after.
        case tax(year: Int)

        /// Whether it's the partner's, on the partner's return.
        public var isPartner: Bool {
            switch self {
            case .cpp(let p), .oas(let p), .planIncome(let p, _, _), .gis(let p), .supplement(let p): p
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
    /// Ends the id of the side a transfer arrives on, after the transfer's own id.
    public static let incomingSuffix = "|in"

    /// The movement an id names as a list shows it: the transfer itself, for the side a transfer arrives on.
    public static func movementID(_ shown: String) -> String {
        shown.hasSuffix(incomingSuffix) ? String(shown.dropLast(incomingSuffix.count)) : shown
    }
    /// For tax held back, the id of the item it's held back from.
    public var heldFrom: String? = nil
    /// The day you moved it to, and the day it was due before (`RecurringRule.moved`).
    public var moved: MovedPayment? = nil
    /// For a card payment that can be moved: which one it is, and the days it can go on.
    public var cardSlot: CardPaymentSlot? = nil

    /// The day it's expected, for one that's late: the day you moved it to, or its scheduled date.
    public var expectedOn: Day { moved?.to ?? nominal }
}

/// A payment you moved: the day it was due, after any weekend shift, and the day you picked.
public struct MovedPayment: Hashable, Sendable {
    public var planned: Day
    public var to: Day
    public init(planned: Day, to: Day) { self.planned = planned; self.to = to }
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
    /// Scheduled items from the matching window that an account's balance already counts, so they aren't in `items`.
    public var inBalance: [ProjectedItem] = []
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
            m.id += ProjectedItem.incomingSuffix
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
        let skips = data.settlements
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
                                           today: today, calendar: cal, through: through, ruleName: { data.rule($0)?.name })
        }

        items.sort { inForecastOrder($0, $1) }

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
            items.sort { inForecastOrder($0, $1) }
        }

        // 3e. What's scheduled to leave an investment or a registered account, or go into a loan, isn't known until its
        //     day. 4. Then the forecast a day at a time across the accounts.
        let leaving = Leaving.find(in: items, afterEnd: afterEnd, accounts: accounts, all: data.accounts, start: start, plan: plan,
                                   today: today, days: nDays, out: &r.out)
        var days = DailyForecast(data, today: today, through: through, plan: plan, scenario: scenario, calendar: cal,
                                 accounts: accounts, skips: skips, mortgage: mortgage?.schedule, sale: sale, items: items,
                                 leaving: leaving, start: start, state: r, firstTest: given)
        days.run()
        items = days.items
        var daily = days.daily
        if !days.gone.isEmpty { items.removeAll { days.gone.contains($0.id) } }
        if !days.made.isEmpty {
            items += days.made
            items.sort { inForecastOrder($0, $1) }
        }
        if let m = data.mortgage, let mp = mortgage {
            daily[m.accountID] = MortgageForecast.daily(m, mp.schedule, today: today, days: nDays, saleDate: sale?.date)
        }
        skippedItems += days.skipped

        var out = Projection(today: today, through: through, items: items, daily: daily,
                             mortgage: mortgage?.schedule, mortgageBaseline: mortgage?.baseline,
                             skipped: skippedItems.sorted { ($0.date, $0.name) < ($1.date, $1.name) }, scenario: scenario)
        out.shortfalls = days.shortDays
        out.budgetSpending = budget?.summary
        out.inBalance = scheduled.inBalance
        out.firstTest = days.s.firstTest
        return out
    }

    /// The forecast's order: by day, money coming in first, then by name.
    static func inForecastOrder(_ a: ProjectedItem, _ b: ProjectedItem) -> Bool {
        (a.date, a.amount > 0 ? 0 : 1, a.name) < (b.date, b.amount > 0 ? 0 : 1, b.name)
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
