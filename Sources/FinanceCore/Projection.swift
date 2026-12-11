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
        case retirement
        /// Day-to-day spending from your budget's plan, spread over each week.
        case budget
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
    /// Days a planned retirement withdrawal couldn't be paid in full: savings had run out. With an automatic plan,
    /// the days the everyday account was overdrawn with nothing left anywhere to top it up from.
    public var shortfalls: [Day] = []
    /// The day an automatic retirement plan takes over, when there is one.
    public var takeover: Day? = nil
    /// How day-to-day spending is forecast when it follows your budget. Nil: it follows your spending estimates.
    public var budgetSpending: BudgetSpending? = nil
    /// What GIS goes by in the first year: next year's scheduled income, for each person.
    var firstTest: [(net: Double, pay: Double)] = []

    /// A recurring item's next payment: its own, not the payroll RRSP contribution that comes off a pay the same day.
    public func next(ofRule id: UUID) -> ProjectedItem? {
        items.first { $0.source == .rule(id) && !$0.id.hasPrefix("payrollRRSP") }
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
        var items: [ProjectedItem] = []

        // Occurrences already fulfilled by imported transactions.
        var fulfilled = Set<String>()
        for t in data.transactions {
            if let r = t.ruleID, let f = t.fulfills { fulfilled.insert("\(r)|\(f)") }
        }
        let skipKeys = Set(data.rules.flatMap { r in (r.skipped ?? []).map { "\(r.id)|\($0)" } })
        var skippedItems: [ProjectedItem] = []
        let lookBack = today.adding(days: -matchWindowDays)

        func add(_ source: ProjectedItem.Source, key: UUID, o: Occurrence, name: String, detail: String, account: UUID,
                 amount: Cents, to: UUID?, category: UUID?, estimate: Bool, transfer: Bool,
                 lines: [LineItem]? = nil, billID: UUID? = nil) {
            let id = "\(key)|\(o.nominal)"
            guard !fulfilled.contains(id) else { return }
            // A balance "as of" a date already includes everything up to that date.
            if let a = accounts[account], o.actual <= a.balanceDate { return }
            let late = o.actual < today
            if late && estimate { return } // a missed estimate just didn't happen
            let date = late ? today : o.actual
            let skip = skipKeys.contains(id)
            if skip && late { return }
            let item = ProjectedItem(id: id, date: date, nominal: o.nominal, name: name, detail: detail,
                                       accountID: account, amount: amount, toAccountID: to, categoryID: category,
                                       source: source, isEstimate: estimate, isTransfer: transfer, isLate: late,
                                       movedReason: o.movedReason, lines: lines, billID: billID)
            if skip { skippedItems.append(item) } else { items.append(item) }
        }

        // The retirement plan: withdrawals by period, CPP, OAS and pensions by age, selling the home. Jobs end on their
        // own end dates, like any recurring item.
        // An automatic plan takes over the day you've stopped working: from then your open-ended expenses are the
        // plan's spending figure, and it moves money itself, so open-ended transfers into and out of savings stop.
        let takeover = plan.flatMap { $0.takeover(today: today) }
        var replaced = Set<UUID>()
        if let plan, let takeover {
            replaced = Set(data.rules.filter { data.endsAtTakeover($0, plan: plan, takeover: takeover) }.map(\.id))
        }
        // Selling the home: the day, and what stops then.
        let planned: (date: Day, sale: HomeSale)? = plan.flatMap { pl in
            pl.homeSale.flatMap { hs in
                let d = pl.saleDay(hs)
                return d > today && accounts[hs.homeAccountID] != nil ? (d, hs) : nil
            }
        }
        let sale = planned.flatMap { $0.date <= through ? $0 : nil }
        let saleStops = Set(planned?.sale.stops ?? [])

        // With nothing moved by rule, your own transfers out of investments into a bank account are the withdrawals.
        let scheduled = plan?.moves?.scheduled == true
        func isOwnDraw(from: UUID, to: UUID?) -> Bool {
            scheduled && accounts[from]?.kind == .investment && to.flatMap { accounts[$0] }?.kind.isCash == true
        }
        // What they take out of each account in each year: it counts toward that year's minimum whenever it falls, so
        // it's counted to the end of the forecast's last year, past where the forecast itself ends.
        var ownByYear: [UUID: [Int: Cents]] = [:]
        let lastYearEnd = Day(through.year, 12, 31)

        // 1. Recurring rules. Pay deposits follow the pay calculator; items set to rise grow each year.
        let inflation = data.inflationRate
        let jobs = Dictionary(data.jobs.compactMap { j in j.ruleID.map { ($0, j) } }, uniquingKeysWith: { a, _ in a })
        for r in data.rules where r.isActive && r.asNeeded != true && r.wholeBalance != true {
            let job = jobs[r.id], isPay = job != nil
            let pays = job.map { data.pays(of: $0, through: through) } ?? [:]
            let payrollRRSP = job?.rrspAccountID.flatMap { accounts[$0] }
            // The main job's keep their old ids.
            let rrspID = r.id == data.payroll?.ruleID ? "payrollRRSP" : "payrollRRSP|\(r.id)"
            // A utility bill: the bill's own amount once it's arrived, otherwise the template's estimate.
            let received = r.amountFromBills ? r.billsByPayment(calendar: cal) : [:]
            let ownDraw = r.direction == .transfer && isOwnDraw(from: r.accountID, to: r.toAccountID)
            for o in r.schedule.occurrences(from: lookBack, through: ownDraw ? lastYearEnd : through, calendar: cal) {
                if let planned, saleStops.contains(r.id), o.actual >= planned.date { continue }
                if let takeover, o.actual >= takeover, replaced.contains(r.id) { continue }
                var e = r.expectedPayment(on: o.nominal, received: received, inflation: inflation)
                if isPay, let p = pays[o.nominal] {
                    e = ExpectedPayment(amount: p.pay.net, lines: data.payLines(p.pay))
                    // What comes off the pay into the group RRSP (yours and your employer's) lands there the same day,
                    // unless the pay is skipped.
                    let into = p.pay.total(.rrsp) + p.pay.items.filter(\.isEmployerRRSP).reduce(0) { $0 + $1.amount }
                    let payKey = "\(r.id)|\(o.nominal)"
                    if let a = payrollRRSP, into > 0, o.actual > a.balanceDate, o.actual >= today,
                       !fulfilled.contains(payKey), !skipKeys.contains(payKey) {
                        items.append(ProjectedItem(id: "\(rrspID)|\(o.nominal)", date: o.actual, nominal: o.nominal,
                                                   name: "Payroll RRSP contribution", detail: "Yours and your employer's, from each pay",
                                                   accountID: a.id, amount: into, toAccountID: nil,
                                                   categoryID: data.categoryID(role: .rrspContribution),
                                                   source: .rule(r.id), isEstimate: false, isTransfer: false, isLate: false,
                                                   movedReason: o.movedReason))
                    }
                }
                let amt = e.amount, lines = e.lines, billID = e.billID
                guard amt != 0 else { continue }
                if o.actual > through {
                    // Past the end: only counted toward the year's minimum.
                    let id = "\(r.id)|\(o.nominal)"
                    if amt > 0, !fulfilled.contains(id), !skipKeys.contains(id) {
                        ownByYear[r.accountID, default: [:]][o.actual.year, default: 0] += amt
                    }
                    continue
                }
                switch r.direction {
                case .income:
                    add(.rule(r.id), key: r.id, o: o, name: r.name, detail: r.detail, account: r.accountID, amount: amt,
                        to: nil, category: r.categoryID, estimate: r.isEstimate && !isPay, transfer: false, lines: isPay ? lines : nil)
                case .expense:
                    add(.rule(r.id), key: r.id, o: o, name: r.name, detail: r.detail, account: r.accountID, amount: -amt,
                        to: nil, category: r.categoryID, estimate: r.isEstimate, transfer: false, lines: lines, billID: billID)
                case .transfer:
                    add(.rule(r.id), key: r.id, o: o, name: r.name, detail: r.detail, account: r.accountID, amount: -amt,
                        to: r.toAccountID, category: r.categoryID, estimate: r.isEstimate, transfer: true)
                }
            }
        }

        // 2. Mortgage payments leave the paying account until it's paid off. The property tax that was
        //    part of each payment carries on after that.
        var mortgage: MortgageProjection?, baseline: MortgageProjection?
        if let m = data.mortgage {
            let mp = MortgageEngine.project(m, calendar: cal)
            mortgage = mp
            baseline = MortgageEngine.project(m, calendar: cal, includeExtras: false)
            let paidOff = mp.payoffDate
            let mortgageCat = data.categoryID(role: .mortgage)
            let splitter = MortgageSplitter(m, transactions: data.transactions, calendar: cal, through: through)
            for o in m.paymentSchedule.occurrences(from: lookBack, through: through, calendar: cal) {
                if let sale, o.actual >= sale.date { break }
                let pay = m.payment(on: o.actual)
                if let paidOff, o.actual > paidOff {
                    let tax = pay?.taxPortion ?? 0
                    guard tax > 0 else { continue }
                    add(.mortgagePayment, key: m.paymentRuleID, o: o, name: "Property tax", detail: "Mortgage paid off",
                        account: m.payFromAccountID, amount: -tax, to: nil, category: mortgageCat,
                        estimate: false, transfer: false)
                    continue
                }
                var amount = pay?.amount ?? 0
                if o.actual == paidOff, let last = mp.rows.last(where: { $0.date == o.actual && $0.kind == .regular }) {
                    amount = last.payment
                }
                let before = items.count
                add(.mortgagePayment, key: m.paymentRuleID, o: o, name: "Mortgage payment",
                    detail: o.actual == paidOff ? "Final payment, includes property tax" : "Includes property tax",
                    account: m.payFromAccountID, amount: -amount, to: m.accountID, category: mortgageCat,
                    estimate: false, transfer: true)
                // Split into interest, principal and property tax, like the payment once it's recorded.
                if items.count > before {
                    items[before].lines = data.mortgageLines(splitter.split(nominal: o.nominal, amount: amount))
                }
            }
            for plan in m.extras where plan.enabled {
                for o in plan.schedule.occurrences(from: lookBack, through: through, calendar: cal) {
                    if let sale, o.actual >= sale.date { break }
                    var amount = plan.amount.amount(on: o.nominal)
                    if let paidOff, o.actual >= paidOff {
                        guard o.actual == paidOff,
                              let row = mp.rows.first(where: { $0.date == o.actual && $0.kind == .extra && $0.planName == plan.name })
                        else { continue }
                        amount = row.payment
                    }
                    add(.mortgageExtra(plan.id), key: plan.id, o: o, name: "Extra mortgage payment", detail: plan.name,
                        account: m.payFromAccountID, amount: -amount, to: m.accountID,
                        category: data.categoryID(role: .extraMortgage), estimate: false, transfer: true)
                }
            }
        }

        // 2b. Day-to-day spending: your budget's plan once you've made one, in place of the spending estimates. It stops
        //     when an automatic retirement plan takes over, like other open-ended spending.
        let stopsAt = plan?.oneForecast == true ? nil : takeover
        let budget = budgetSpending(data, today: today, through: through, items: items, accounts: accounts,
                                    stopsAt: stopsAt, inflation: inflation, trim: trim)
        if let budget {
            let gone = Set(budget.summary.replaced)
            func replaced(_ it: ProjectedItem) -> Bool { if case .rule(let r) = it.source { gone.contains(r) } else { false } }
            items.removeAll(where: replaced)
            skippedItems.removeAll(where: replaced)
            items += budget.items
        }

        // Today's balances: the last known balance plus what's happened since.
        var start: [UUID: Cents] = [:]
        for a in data.accounts { start[a.id] = currentBalance(a, data.transactions, today: today) }

        // 3. Credit card payments follow each card's habit.
        for card in data.accounts where card.kind == .creditCard {
            guard let payer = card.paidFrom, let habit = card.cardHabit else { continue }
            let charges = items.filter { $0.accountID == card.id && $0.amount < 0 }
            let owing = -min(start[card.id] ?? card.balance, 0)
            switch habit {
            case .payAsYouGo(let lag):
                if owing > 0 {
                    let d = cal.adjust(today.adding(days: lag), .after, .bank)
                    items.append(cardPayment(card, payer, d, owing, "Pays off today's balance"))
                }
                for c in charges {
                    let d = cal.adjust(c.date.adding(days: lag), .after, .bank)
                    guard d <= through else { continue }
                    items.append(cardPayment(card, payer, d, -c.amount, "Covers \(c.name.lowercased())"))
                }
            case .statementInFull(let stmtDay, let dueDay):
                // Group charges by statement period; pay each on the following due date.
                func statementDate(after d: Day) -> Day {
                    var s = Day(d.year, d.month, min(stmtDay, Day.daysIn(d.year, d.month)))
                    if s < d { s = s.adding(months: 1) }
                    return s
                }
                func dueDate(after s: Day) -> Day {
                    var x = Day(s.year, s.month, min(dueDay, Day.daysIn(s.year, s.month)))
                    if x <= s { x = Day(s.adding(months: 1).year, s.adding(months: 1).month, min(dueDay, Day.daysIn(s.adding(months: 1).year, s.adding(months: 1).month))) }
                    return cal.adjust(x, .before, .bank)
                }
                if owing > 0 {
                    // Treat what's owed now as the current statement.
                    let firstStmt = statementDate(after: today)
                    let lastStmt = firstStmt.adding(months: -1)
                    let due = dueDate(after: lastStmt) >= today ? dueDate(after: lastStmt) : dueDate(after: firstStmt)
                    items.append(cardPayment(card, payer, due, owing, "Pays the current statement"))
                }
                var byStatement: [Day: Cents] = [:]
                for c in charges { byStatement[statementDate(after: c.date), default: 0] += -c.amount }
                for (s, total) in byStatement {
                    let d = dueDate(after: s)
                    guard d <= through else { continue }
                    items.append(cardPayment(card, payer, d, total, "Pays the statement closing \(s.short)"))
                }
            }
        }

        items.sort { ($0.date, $0.amount > 0 ? 0 : 1, $0.name) < ($1.date, $1.amount > 0 ? 0 : 1, $1.name) }

        // 3b. Payments into a loan stop once it's paid off; the last one covers only what's left.
        for loan in data.accounts where loan.kind == .loan {
            var owed = -(start[loan.id] ?? loan.balance)
            var drop = Set<String>()
            for i in items.indices {
                let it = items[i]
                if it.accountID == loan.id { owed -= it.amount; continue }
                guard it.toAccountID == loan.id, it.amount < 0 else { continue }
                if owed <= 0 { drop.insert(it.id); continue }
                if -it.amount > owed {
                    items[i].amount = -owed
                    items[i].detail = "Final payment"
                }
                owed += items[i].amount
            }
            if !drop.isEmpty { items.removeAll { drop.contains($0.id) } }
        }

        // 3c. Retirement income from the plan: CPP, OAS and pensions paid in each month, and the monthly draw on savings
        //     to take from the accounts in turn as their balances are worked out below.
        let nDays = today.days(until: through)
        var r = RetirementForecastState()
        let d = plan?.drawdown ?? RetirementDrawdown(periods: [])
        let automatic = plan?.isAutomatic ?? false
        if let plan, let into = automatic ? data.everydayAccount(plan) : data.drawdownAccount(d) {
            if automatic {
                r = RetirementForecastState(plan: plan, into: into.id, order: data.moveSources(plan).map(\.id), withhold: true,
                                            drawDetail: "Tops up \(into.name), from your retirement plan")
            } else {
                r = RetirementForecastState(plan: plan, into: into.id, order: data.drawdownOrder(plan, d).map(\.id), withhold: d.withholdTax)
            }
            let periods = d.schedule
            // Yours, then your partner's, each paid by their own age and on their own return.
            let everyone = [data.retirementBenefits(plan, today: today)] + (data.partnerBenefits(plan, today: today).map { [$0] } ?? [])
            let otherIncome = data.categories.first { $0.isIncome && $0.name == "Other income" }?.id
            var m = today.firstOfMonth
            while m <= through {
                // Paid by their age on the day it's paid.
                func pay(_ who: Int, _ name: String, _ detail: String, _ amountAt: (Int) -> Double, _ day: Int, _ taxable: Bool,
                         pension: Bool, oas: Bool = false) {
                    let date = Day(m.year, m.month, min(day, Day.daysIn(m.year, m.month)))
                    guard date >= today, date <= through else { return }
                    let yearly = amountAt(everyone[who].plan.age(on: date))
                    guard yearly > 0 else { return }
                    let amount = Cents((yearly * 100 / 12 * r.inflated(date, today)).rounded())
                    items.append(ProjectedItem(id: "retire|\(name)|\(who == 1 ? "partner|" : "")\(date)", date: date, nominal: date,
                                               name: who == 1 ? plan.partnerItem(name) : name, detail: detail,
                                               accountID: into.id, amount: amount, toAccountID: nil, categoryID: otherIncome,
                                               source: .retirement, isEstimate: true, isTransfer: false, isLate: false, movedReason: nil))
                    if taxable { r.add(who, date.year, taxed: true) { $0.taxable += amount } }
                    if pension { r.add(who, date.year) { $0.pension += amount } }
                    if oas { r.add(who, date.year) { $0.oas += amount } }
                }
                for (who, benefits) in everyone.enumerated() {
                    pay(who, "CPP", "Canada Pension Plan, from your retirement plan", { benefits.cpp($0) }, 27, true, pension: false)
                    pay(who, "OAS", "Old Age Security, from your retirement plan", { benefits.oas($0) }, 27, true, pension: false, oas: true)
                    for pen in benefits.plan.pensions {
                        pay(who, pen.name, "Pension, from your retirement plan",
                            { a in benefits.pensions(a).first { $0.income.id == pen.id }?.amount ?? 0 }, 25, pen.taxable, pension: pen.isPension)
                    }
                }
                let drawDay = Day(m.year, m.month, min(d.day, Day.daysIn(m.year, m.month)))
                if !automatic, drawDay >= today && drawDay <= through, let period = periods.last(where: { $0.from <= drawDay }), period.monthly > 0 {
                    let real = Double(period.monthly)
                    r.need[today.days(until: drawDay)] = Cents((real * r.inflated(d.risesWithInflation ? drawDay : period.from, today)).rounded())
                }
                // An automatic plan: what you live on, on the first of each month, in today's dollars. The month it
                // takes over in gets the share that's left of it.
                if automatic, let takeover {
                    var day = m, share = 1.0
                    if m < takeover && takeover.firstOfMonth == m {
                        let n = Day.daysIn(m.year, m.month)
                        day = takeover
                        share = Double(n - takeover.day + 1) / Double(n)
                    }
                    if day >= takeover && day <= through, let phase = plan.phase(at: plan.age(on: day)), phase.monthly > 0 {
                        let amount = Cents((Double(phase.monthly) * share * r.inflated(day, today)).rounded())
                        items.append(ProjectedItem(id: "retire|Spend|\(day)", date: day, nominal: day, name: "Living costs",
                                                   detail: "\(phase.name): what you live on, from your retirement plan",
                                                   accountID: into.id, amount: -amount, toAccountID: nil, categoryID: nil,
                                                   source: .retirement, isEstimate: true, isTransfer: false, isLate: false, movedReason: nil))
                    }
                }
                m = m.adding(months: 1)
            }
        }

        // Income from work and other recurring items counts toward each retired year's tax as well. Pay from a job is
        // taken as settled at source, so it only sets the bracket the rest falls in, and so is take-home pay that's
        // only a deposit with no job behind it; anything else is taxed in full from the year you retire, and only
        // sets the bracket before then.
        if let plan = r.plan {
            let pots = automatic ? Set(data.retirementAccounts(plan).map(\.id)) : Set(r.order), jobRules = data.jobRuleIDs
            let takeHome = data.takeHomePayIDs
            let owners = Dictionary(data.rules.map { ($0.id, $0.owner) }, uniquingKeysWith: { a, _ in a })
            for it in items where it.amount > 0 && !it.isTransfer && !pots.contains(it.accountID) && !it.id.hasPrefix("payrollRRSP|") {
                guard case .rule(let id) = it.source else { continue }
                let y = it.date.year
                for (who, share) in plan.returns(owners[id] ?? nil) {
                    func part(_ c: Cents) -> Cents { share == 1 ? c : Cents((Double(c) * share).rounded()) }
                    if jobRules.contains(id), let lines = it.lines, !lines.isEmpty {
                        let gross = part(lines.filter { $0.amount > 0 }.reduce(0) { $0 + $1.amount })
                        r.add(who, y) { $0.pay += gross }
                    } else if takeHome.contains(id) {
                        r.add(who, y) { $0.pay += part(it.amount) }
                    } else {
                        r.add(who, y) { $0.other += part(it.amount) }
                    }
                }
            }
        }

        // 3d. Rent once the home's sold, rising with inflation, from the account the sale goes into.
        let saleInto: UUID? = plan.flatMap { data.homeSaleAccount($0)?.id }
        // (With an automatic plan it's paid from the everyday account, like the rest of what you live on.)
        if let sale, let plan, let into = automatic ? r.into : saleInto, sale.sale.rentMonthly > 0 {
            let rentCat = data.categories.first { !$0.isIncome && $0.name == "Rent" }?.id
            var m = sale.date.firstOfMonth.adding(months: 1)
            while m <= through {
                let f = pow(1 + plan.inflation, Double(today.days(until: m)) / 365.25)
                items.append(ProjectedItem(id: "retire|Rent|\(m)", date: m, nominal: m, name: "Rent", detail: "After selling your home, from your retirement plan",
                                           accountID: into, amount: -Cents((Double(sale.sale.rentMonthly) * f).rounded()), toAccountID: nil,
                                           categoryID: rentCat, source: .retirement, isEstimate: true, isTransfer: false,
                                           isLate: false, movedReason: nil))
                m = m.adding(months: 1)
            }
            items.sort { ($0.date, $0.amount > 0 ? 0 : 1, $0.name) < ($1.date, $1.amount > 0 ? 0 : 1, $1.name) }
        }

        // 3e. With nothing moved by rule, your own withdrawals (`isOwnDraw`) in the forecast: tax is held back
        //     from an RRSP's (or RRIF's, LIF's or FHSA's), and they count toward the year's income the way the plan's
        //     own withdrawals did. That's worked out on each one's day, once the year's minimum is known.
        var ownDraws: [Int: [Int]] = [:]
        var ownSoFar: [UUID: [Int: Cents]] = [:]
        if scheduled {
            for i in items.indices {
                let it = items[i]
                guard it.isTransfer, it.amount < 0, case .rule = it.source, isOwnDraw(from: it.accountID, to: it.toAccountID) else { continue }
                let day = today.days(until: it.date)
                if day >= 0 && day <= nDays {
                    ownDraws[day, default: []].append(i)
                    ownByYear[it.accountID, default: [:]][it.date.year, default: 0] -= it.amount
                }
            }
        }

        // 4. Daily balances, a day at a time across the accounts. Transfers credit the destination too.
        var daily: [UUID: [BalancePoint]] = [:]
        // Accounts drawn on in retirement go first, in order, so each takes what the ones before couldn't; the account
        // they pay into comes after them. The home goes first of all, so what it sells for is known before the account
        // the money goes into.
        var ordered = r.order.compactMap { id in data.accounts.first { $0.id == id } } + data.accounts.filter { !r.order.contains($0.id) }
        if let sale, let i = ordered.firstIndex(where: { $0.id == sale.sale.homeAccountID }) { ordered.insert(ordered.remove(at: i), at: 0) }
        let list = ordered.filter { $0.kind != .mortgage }
        let slot = Dictionary(list.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        var delta = [[Cents]](repeating: [Cents](repeating: 0, count: nDays + 1), count: list.count)
        for it in items {
            let i = today.days(until: it.date)
            guard i >= 0, i <= nDays else { continue }
            if let k = slot[it.accountID] { delta[k][i] += it.amount }
            if let to = it.toAccountID, let k = slot[to] { delta[k][i] -= it.amount }
        }
        var made: [ProjectedItem] = []
        let saleIndex = sale.map { today.days(until: $0.date) }
        let intoSlot = r.into.flatMap { slot[$0] }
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
        // The old way: withdrawals you scheduled, taken from the accounts in turn.
        let draws: [Bool] = list.map { !automatic && r.order.contains($0.id) }

        // An automatic plan, from the day it takes over.
        struct Auto {
            var cash: Int; var extra: Int?; var sources: [Int]; var cover: [Int]; var start: Int; var cushion: Cents; var day: Int
            /// Extra is put away before the plan takes over too.
            var early: Bool
        }
        var auto: Auto?
        if automatic, !scheduled, let plan, let takeover, let moves = plan.moves, let c = intoSlot {
            auto = Auto(cash: c, extra: data.extraAccount(plan).flatMap { slot[$0.id] }, sources: r.order.compactMap { slot[$0] },
                        cover: list.indices.filter { $0 != c && [.chequing, .savings, .cash].contains(list[$0].kind) },
                        start: today.days(until: takeover), cushion: moves.cushion, day: min(max(moves.day, 1), 28),
                        early: moves.extraFromNow == true)
        }
        var shortDays: [Day] = []
        // Transfers with no set amount, by the day each is due.
        struct Need { var rule: RecurringRule; var from: Int; var to: Int; var days: [Int: Day] }
        var needs: [Need] = []
        if scheduled, intoSlot != nil {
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
        // With nothing moved by rule, the money's gone on a day everything you could spend adds up to less than zero.
        let spendable = scheduled ? list.indices.filter {
            [.chequing, .savings, .cash, .investment, .creditCard].contains(list[$0].kind) && list[$0].registration?.isLockedIn != true
        } : []

        // Accounts a yearly minimum comes out of, from the first year it does. It's paid monthly, as most RRIFs pay
        // it, on the plan's day for moving money or paying withdrawals: by each month, that month's twelfth of the
        // year's minimum has come out, counting what the plan took itself, so the year's is out by December. It lands
        // where withdrawals do, like other income.
        let minimums: [(k: Int, from: Int)] = plan.map { plan in
            list.indices.compactMap { k in plan.firstMinimumYear(list[k].registration, owner: list[k].holder, today: today).map { (k, $0) } }
        } ?? []
        // A LIF's yearly maximum, from what's in it as each year starts (this year's from today).
        let maximums: [Int] = plan == nil ? [] : list.indices.filter { list[$0].registration?.hasMaximum == true }
        func setMaximums(_ d: Day) {
            guard let plan else { return }
            for k in maximums {
                let factor = RetirementRules.lifMaximumFactor(age: plan.age(of: list[k].holder, on: d))
                r.maximum[list[k].id, default: [:]][d.year] = Cents((Double(max(bal[k], 0)) * factor).rounded())
            }
        }
        let minimumDay = min(max(automatic ? (plan?.moves?.day ?? 1) : d.day, 1), 28)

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
        /// A transfer with no set amount, worked out on the day it's due.
        func transfer(_ n: Need, _ nominal: Day, on d: Day, from: Int, to: Int, _ amount: Cents, _ detail: String) -> ProjectedItem {
            ProjectedItem(id: "\(n.rule.id)|\(nominal)", date: d, nominal: nominal, name: n.rule.name, detail: detail,
                          accountID: list[from].id, amount: -amount, toAccountID: list[to].id, categoryID: n.rule.categoryID,
                          source: .rule(n.rule.id), isEstimate: true, isTransfer: true, isLate: false, movedReason: nil)
        }

        /// The lowest `c` gets after today (day `i`) through day `end`, by what's scheduled, with `taking` out of
        /// account `k` today first. Your own withdrawals ahead are in `delta` at their gross, since what's cut to a
        /// LIF's yearly maximum and the tax held back are only worked out on their day, so both are taken off here as
        /// they would be then. Every one counts toward its account's minimum and maximum, wherever it goes.
        func lowest(_ c: Int, after i: Int, through end: Int, taking: (k: Int, gross: Cents)? = nil) -> Cents {
            var low = bal[c], run = bal[c]
            guard end > i else { return low }
            var drawn = r.drawn
            if let taking { drawn[list[taking.k].id, default: [:]][today.adding(days: i).year, default: 0] += taking.gross }
            for j in (i + 1)...end {
                run += delta[c][j]
                for x in ownDraws[j] ?? [] {
                    guard let k = slot[items[x].accountID] else { continue }
                    let into = items[x].toAccountID.flatMap({ slot[$0] }) == c
                    let a = list[k], y = today.adding(days: j).year
                    let so = drawn[a.id]?[y] ?? 0
                    var gross = -items[x].amount
                    if let most = r.maximum[a.id]?[y], gross > max(0, most - so) {
                        if into { run -= gross - max(0, most - so) }
                        gross = max(0, most - so)
                    }
                    drawn[a.id, default: [:]][y] = so + gross
                    if into, a.taxedWithdrawals, r.withhold {
                        run -= RetirementDrawdown.withholding(gross - min(gross, max(0, (r.minimum[a.id]?[y] ?? 0) - so)))
                    }
                }
                low = min(low, run)
            }
            return low
        }

        setMaximums(today)
        for i in 0...nDays {
            let d = today.adding(days: i)
            // Last year's tax, less what was held back, is known once the year's over; it's settled on April 30.
            if d.month == 1 && d.day == 1, let k = intoSlot,
               let it = r.settleTax(year: d.year - 1, data: data, today: today, through: through) {
                made.append(it)
                let j = today.days(until: it.date)
                if j <= nDays { delta[k][j] += it.amount }
            }
            // Each year's minimum, from what's in the account as it starts, by its owner's age then.
            if d.month == 1 && d.day == 1, let plan {
                for m in minimums where d.year >= m.from {
                    let factor = RetirementRules.rrifFactor(age: plan.age(of: list[m.k].holder, on: d))
                    r.minimum[list[m.k].id, default: [:]][d.year] = Cents((Double(max(bal[m.k], 0)) * factor).rounded())
                }
                setMaximums(d)
            }
            // Your own withdrawals today: tax held back on what's beyond the year's minimum, and no more out of a LIF
            // than its yearly maximum lets out.
            if let plan, let own = ownDraws[i] {
                for j in own {
                    let it = items[j]
                    guard let k = slot[it.accountID], let t = it.toAccountID.flatMap({ slot[$0] }) else { continue }
                    let from = list[k]
                    var gross = -it.amount
                    var detail = it.detail
                    if let room = r.room(from, d.year), gross > room {
                        delta[k][i] += gross - room
                        delta[t][i] -= gross - room
                        detail = (detail.isEmpty ? "" : detail + " · ") + "Cut to what's left of the LIF's yearly maximum"
                        gross = room
                    }
                    let held = r.income(gross, from: from, on: d, plan: plan)
                    ownSoFar[from.id, default: [:]][d.year, default: 0] += gross
                    if held > 0 {
                        delta[t][i] -= held
                        detail = (detail.isEmpty ? "" : detail + " · ") + "\(Money.format(gross)) less tax held back"
                        made.append(ProjectedItem(id: "retire|held|\(it.id)", date: it.date, nominal: it.nominal, name: "Tax held back",
                                                  detail: "On \(it.name)", accountID: from.id, amount: -held, toAccountID: nil,
                                                  categoryID: data.categoryID(role: .incomeTax), source: .retirement, isEstimate: true,
                                                  isTransfer: false, isLate: false, movedReason: nil))
                    }
                    items[j].amount = -(gross - held)
                    items[j].detail = detail
                }
            }
            // What's scheduled, account by account.
            for k in list.indices {
                let a = list[k]
                bal[k] += delta[k][i]
                if let sale, a.id == sale.sale.homeAccountID, i == saleIndex, bal[k] > 0 {
                    let price = bal[k]
                    let costs = Cents((Double(price) * sale.sale.sellingCosts).rounded())
                    let owed = mortgage.flatMap { mp in mp.payoffDate.map { $0 > sale.date } ?? true
                        ? (mp.rows.last { $0.date <= sale.date }?.balance ?? data.mortgage?.balance) : nil } ?? 0
                    let proceeds = max(0, price - costs - owed)
                    bal[k] = 0
                    accrued[k] = 0
                    made.append(ProjectedItem(id: "retire|HomeSold|\(sale.date)", date: sale.date, nominal: sale.date,
                                              name: "Home sold", detail: "From your retirement plan",
                                              accountID: a.id, amount: -price, toAccountID: nil, categoryID: nil,
                                              source: .retirement, isEstimate: true, isTransfer: false, isLate: false, movedReason: nil))
                    if let into = saleInto, proceeds > 0 {
                        var detail = "Sold for \(Money.format(price, decimals: false)), less \(Money.format(costs, decimals: false)) in costs"
                        if owed > 0 { detail += " and \(Money.format(owed, decimals: false)) left on the mortgage" }
                        made.append(ProjectedItem(id: "retire|HomeSale|\(sale.date)", date: sale.date, nominal: sale.date,
                                                  name: "Home sale", detail: detail,
                                                  accountID: into, amount: proceeds, toAccountID: nil, categoryID: nil,
                                                  source: .retirement, isEstimate: true, isTransfer: false, isLate: false, movedReason: nil))
                        if let t = saleSlot { credit(t, i, proceeds, after: k) }
                    }
                }
                if draws[k], let want = r.need[i], want > 0, bal[k] > 0, case let take = min(want, bal[k], r.room(a, d.year) ?? want), take > 0 {
                    bal[k] -= take
                    r.need[i] = want - take
                    for it in r.withdraw(take, from: a, on: d, data: data) {
                        made.append(it)
                        if let to = it.toAccountID, let t = slot[to] { credit(t, i, -it.amount, after: k) }
                    }
                }
            }
            // The automatic plan's moves, once the day's scheduled money is in.
            if let auto, i >= auto.start {
                let c = auto.cash, cash = list[c]
                // Another bank account that's overdrawn is covered from the everyday account.
                for k in auto.cover where bal[k] < 0 {
                    let amount = -bal[k]
                    bal[k] = 0
                    bal[c] -= amount
                    made.append(ProjectedItem(id: "retire|cover|\(list[k].id)|\(d)", date: d, nominal: d, name: "To \(list[k].name)",
                                              detail: "Covers what's due there, from your retirement plan",
                                              accountID: cash.id, amount: -amount, toAccountID: list[k].id, categoryID: nil,
                                              source: .retirement, isEstimate: true, isTransfer: true, isLate: false, movedReason: nil))
                }
                let cushion = Cents((Double(auto.cushion) * r.inflated(d, today)).rounded())
                // Positive: bring this much in. Negative: this much can be put away.
                var want: Cents = 0
                if d.day == auto.day {
                    // Once a month, look at the month ahead: the lowest the account gets before the next move.
                    let next = d.adding(months: 1)
                    let end = min(nDays, i + d.days(until: next) - 1)
                    var low = bal[c], run = bal[c]
                    if end > i { for j in (i + 1)...end { run += delta[c][j]; low = min(low, run) } }
                    want = cushion - low
                } else if bal[c] < 0 {
                    // Something the month's move didn't see coming: back up to the cushion at once.
                    want = cushion - bal[c]
                }
                if want > 0 {
                    var left = want
                    for s in auto.sources where left > 0 && bal[s] > 0 {
                        let a = list[s]
                        let gross = min(bal[s], r.grossFor(net: left, from: a, year: d.year), r.room(a, d.year) ?? bal[s])
                        guard gross > 0 else { continue }
                        let its = r.withdraw(gross, from: a, on: d, data: data)
                        let got = -(its.first?.amount ?? 0)
                        bal[s] -= gross
                        bal[c] += got
                        left -= got
                        made += its
                    }
                } else if want <= -100, let e = auto.extra {
                    let amount = -want
                    bal[c] -= amount
                    bal[e] += amount
                    made.append(ProjectedItem(id: "retire|away|\(d)", date: d, nominal: d, name: "To \(list[e].name)",
                                              detail: "What's above your cushion, from your retirement plan",
                                              accountID: cash.id, amount: -amount, toAccountID: list[e].id, categoryID: nil,
                                              source: .retirement, isEstimate: true, isTransfer: true, isLate: false, movedReason: nil))
                }
            }
            // Whole-balance transfers: everything in the account goes. Out of an RRSP into a bank account it's a
            // withdrawal, with tax held back; into another investment it isn't.
            for n in wholes {
                guard let nominal = n.days[i], bal[n.from] > 0 else { continue }
                let a = list[n.from], id = "\(n.rule.id)|\(nominal)"
                // Out of a LIF into a bank account, only as much as its yearly maximum lets out.
                let gross = list[n.to].kind.isCash ? min(bal[n.from], r.room(a, d.year) ?? bal[n.from]) : bal[n.from]
                guard gross > 0 else { continue }
                let whole = gross == bal[n.from]
                let what = whole ? "Everything in \(a.name)" : "What's left of \(a.name)'s yearly maximum"
                // Skipped: listed with what it would move, and the money stays where it is.
                if skipKeys.contains(id) {
                    skippedItems.append(transfer(n, nominal, on: d, from: n.from, to: n.to, gross, what))
                    continue
                }
                var held: Cents = 0
                if list[n.to].kind.isCash { held = r.income(gross, from: a, on: d, plan: plan) }
                bal[n.from] -= gross
                bal[n.to] += gross - held
                // The month's growth so far goes with it, so nothing is left behind to be paid in at month end.
                if whole {
                    accrued[n.to] += accrued[n.from]
                    accrued[n.from] = 0
                }
                made.append(transfer(n, nominal, on: d, from: n.from, to: n.to, gross - held,
                                     what + (held > 0 ? " · \(Money.format(gross)) less tax held back" : "")))
                if held > 0 {
                    made.append(ProjectedItem(id: "retire|held|\(id)", date: d, nominal: nominal, name: "Tax held back",
                                              detail: "On \(n.rule.name)", accountID: a.id, amount: -held, toAccountID: nil,
                                              categoryID: data.categoryID(role: .incomeTax), source: .retirement, isEstimate: true,
                                              isTransfer: false, isLate: false, movedReason: nil))
                }
            }
            // As-needed transfers, once the day's scheduled money is in: each looks at the month ahead in the everyday
            // account and moves what brings its lowest point to the comfortable amount, or takes what's above it.
            if let c = intoSlot {
                for n in needs {
                    guard let nominal = n.days[i] else { continue }
                    let cushion = Cents((Double(plan?.moves?.cushion ?? 0) * r.inflated(d, today)).rounded())
                    let end = min(nDays, i + d.days(until: d.adding(months: 1)) - 1)
                    let low = lowest(c, after: i, through: end)
                    let id = "\(n.rule.id)|\(nominal)"
                    if n.to == c {
                        let want = cushion - low
                        guard want >= 100, bal[n.from] > 0 else { continue }
                        let a = list[n.from]
                        var gross = min(bal[n.from], r.grossFor(net: want, from: a, year: d.year), r.room(a, d.year) ?? bal[n.from])
                        // Taking it uses up the source's minimum and maximum for your own withdrawals from it ahead,
                        // which can bring less in: again with it taken, until taking more changes nothing.
                        for _ in 0..<4 {
                            let then = lowest(c, after: i, through: end, taking: (n.from, gross))
                            let more = min(bal[n.from], r.grossFor(net: cushion - then, from: a, year: d.year), r.room(a, d.year) ?? bal[n.from])
                            guard more > gross else { break }
                            gross = more
                        }
                        guard gross > 0 else { continue }
                        let what = "As needed: tops up \(list[c].name)"
                        if skipKeys.contains(id) {
                            skippedItems.append(transfer(n, nominal, on: d, from: n.from, to: c, gross, what))
                            continue
                        }
                        let held = r.income(gross, from: a, on: d, plan: plan)
                        bal[n.from] -= gross
                        bal[c] += gross - held
                        made.append(transfer(n, nominal, on: d, from: n.from, to: c, gross - held,
                                             what + (held > 0 ? " · \(Money.format(gross)) less tax held back" : "")))
                        if held > 0 {
                            made.append(ProjectedItem(id: "retire|held|\(id)", date: d, nominal: nominal, name: "Tax held back",
                                                      detail: "On \(n.rule.name)", accountID: a.id, amount: -held, toAccountID: nil,
                                                      categoryID: data.categoryID(role: .incomeTax), source: .retirement, isEstimate: true,
                                                      isTransfer: false, isLate: false, movedReason: nil))
                        }
                    } else {
                        let extra = low - cushion
                        guard extra >= 100 else { continue }
                        let item = transfer(n, nominal, on: d, from: c, to: n.to, extra,
                                            "As needed: what's above the comfortable amount in \(list[c].name)")
                        if skipKeys.contains(id) { skippedItems.append(item); continue }
                        bal[c] -= extra
                        bal[n.to] += extra
                        made.append(item)
                    }
                }
            }
            if d.day == 27, let plan, let c = intoSlot, !seniors.isEmpty {
                let gets = seniors.map { $0.oas($0.plan.age(on: d)) > 0 }
                if gets.contains(true) {
                    // The year before, once it's all in the forecast; until then, next year's as scheduled.
                    let year = d.year - 1
                    let test = year <= today.year ? firstTest : (tests[year] ?? r.testIncome(year: year, today: today))
                    if year > today.year { tests[year] = test }
                    let people = test.prefix(seniors.count)
                    let income = max(0, people.reduce(0) { $0 + $1.net - SeniorsSupplements.payExempt($1.pay) })
                    let alberta = max(0, people.reduce(0) { $0 + $1.net - min($1.pay, 3_600) })
                    for (who, getsOAS) in gets.enumerated() where getsOAS {
                        let h: Pensioners = seniors.count == 1 ? .single : gets.allSatisfy { $0 } ? .both : .one
                        let gis = SeniorsSupplements.gis(income: income, h)
                        let province = SeniorsSupplements.provincial(data.settings.home, income: income, albertaIncome: alberta, h, gis: gis)
                        for (key, name, monthly) in [("GIS", "GIS", gis), ("Supplement", province?.name ?? "", province?.monthly ?? 0)] where monthly > 0 {
                            let amount = Cents((monthly * 100 * r.inflated(d, today)).rounded())
                            guard amount > 0 else { continue }
                            bal[c] += amount
                            made.append(ProjectedItem(id: "retire|\(key)|\(who == 1 ? "partner|" : "")\(d)", date: d, nominal: d,
                                                      name: who == 1 ? plan.partnerItem(name) : name,
                                                      detail: "Not taxed; by the year before's income, from your retirement plan",
                                                      accountID: list[c].id, amount: amount, toAccountID: nil,
                                                      categoryID: data.categories.first { $0.isIncome && $0.name == "Other income" }?.id,
                                                      source: .retirement, isEstimate: true, isTransfer: false, isLate: false, movedReason: nil))
                        }
                    }
                }
            }
            // What's needed for the year's minimum to be on track, after the plan's own withdrawals today. What you've
            // scheduled out of the account this year counts toward it whenever it falls, so only the rest is spread
            // over the months.
            if d.day == minimumDay, intoSlot != nil {
                for m in minimums where bal[m.k] > 0 {
                    let a = list[m.k]
                    let own = ownByYear[a.id]?[d.year] ?? 0
                    let year = max(0, (r.minimum[a.id]?[d.year] ?? 0) - own)
                    let due = d.month == 12 ? year : Cents((Double(year) * Double(d.month) / 12).rounded())
                    let byPlan = (r.drawn[a.id]?[d.year] ?? 0) - (ownSoFar[a.id]?[d.year] ?? 0)
                    let gross = min(due - byPlan, bal[m.k])
                    guard gross > 0 else { continue }
                    bal[m.k] -= gross
                    for it in r.withdraw(gross, from: a, on: d, data: data, minimum: true) {
                        made.append(it)
                        if let to = it.toAccountID, let t = slot[to] { bal[t] -= it.amount }
                    }
                }
            }
            if scheduled, spendable.reduce(0, { $0 + bal[$1] }) < 0 { shortDays.append(d) }
            // An automatic plan's everyday account still overdrawn once the day's money is in (a minimum, GIS):
            // there's nothing left anywhere to take from.
            if let auto, i >= auto.start, bal[auto.cash] < 0 { shortDays.append(d) }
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
        if !made.isEmpty {
            items += made
            items.sort { ($0.date, $0.amount > 0 ? 0 : 1, $0.name) < ($1.date, $1.amount > 0 ? 0 : 1, $1.name) }
        }
        if let m = data.mortgage, let mp = mortgage {
            var pts: [BalancePoint] = []
            var bal = -m.balance, idx = 0
            for i in 0...nDays {
                let d = today.adding(days: i)
                while idx < mp.rows.count && mp.rows[idx].date <= d { bal = -mp.rows[idx].balance; idx += 1 }
                if let sale, d >= sale.date { bal = 0 }
                pts.append(BalancePoint(day: d, balance: bal))
            }
            daily[m.accountID] = pts
        }

        var out = Projection(today: today, through: through, items: items, daily: daily,
                             mortgage: mortgage, mortgageBaseline: baseline,
                             skipped: skippedItems.sorted { ($0.date, $0.name) < ($1.date, $1.name) }, scenario: scenario)
        // Withdrawals the plan wanted that savings couldn't cover.
        out.shortfalls = automatic ? shortDays : r.need.filter { $0.value > 0 }.keys.sorted().map { today.adding(days: $0) }
        out.takeover = takeover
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

    static func cardPayment(_ card: Account, _ payer: UUID, _ d: Day, _ amount: Cents, _ detail: String) -> ProjectedItem {
        ProjectedItem(id: "card|\(card.id)|\(d)|\(detail)|\(amount)", date: d, nominal: d, name: "\(card.name) payment", detail: detail,
                      accountID: payer, amount: -amount, toAccountID: card.id, categoryID: nil,
                      source: .cardPayment(card.id), isEstimate: false, isTransfer: true, isLate: false, movedReason: nil)
    }
}

/// Working state for retirement income while the forecast runs: what's still to draw each day, and each year's
/// taxable income and tax withheld, for the April settle-up.
struct RetirementForecastState {
    var plan: RetirementPlan?
    var into: UUID?
    var order: [UUID] = []
    /// The bank holds back tax from RRSP withdrawals.
    var withhold = true
    var drawDetail = "Retirement income, from your retirement plan"
    /// Gross still to draw, by day index.
    var need: [Int: Cents] = [:]
    /// A year's income on one person's return.
    struct Income {
        var taxable: Cents = 0
        var pension: Cents = 0
        var oas: Cents = 0
        /// Other income that nothing's taken off.
        var other: Cents = 0
        /// Pay from a job, before anything's taken off it. Its own tax is taken off each pay.
        var pay: Cents = 0
    }
    /// Each year's income: yours, then your partner's.
    var income: [Int: [Income]] = [:]
    /// Years with retirement income to settle: from the plan's pensions or what's taken out of savings.
    var taxedYears: Set<Int> = []
    var withheld: [Int: Cents] = [:]
    /// What has to come out of each RRIF (and LIF, and RRSP from 72) in a year, and what's been taken out so far.
    var minimum: [UUID: [Int: Cents]] = [:]
    var drawn: [UUID: [Int: Cents]] = [:]
    /// The most that can come out of each LIF in a year.
    var maximum: [UUID: [Int: Cents]] = [:]

    /// What can still come out of `a` this year: what's left of a LIF's yearly maximum. Nil: no limit.
    func room(_ a: Account, _ year: Int) -> Cents? {
        guard let most = maximum[a.id]?[year] else { return nil }
        return max(0, most - (drawn[a.id]?[year] ?? 0))
    }

    /// What to take out of `a` for `net` to reach the bank: nothing's held back on what's still owing of the year's
    /// minimum, and tax is on the rest.
    func grossFor(net: Cents, from a: Account, year: Int) -> Cents {
        guard a.taxedWithdrawals, withhold else { return net }
        return RetirementDrawdown.grossFor(net: net, untaxed: (minimum[a.id]?[year] ?? 0) - (drawn[a.id]?[year] ?? 0))
    }

    init() {}
    init(plan: RetirementPlan, into: UUID, order: [UUID], withhold: Bool, drawDetail: String? = nil) {
        self.plan = plan; self.into = into; self.order = order; self.withhold = withhold
        if let drawDetail { self.drawDetail = drawDetail }
    }

    /// A year's income for GIS and the provincial supplements, in today's dollars, for each person: income for tax
    /// less OAS, and pay.
    func testIncome(year: Int, today: Day) -> [(net: Double, pay: Double)] {
        let f = inflated(Day(year, 7, 1), today)
        return (income[year] ?? [Income(), Income()]).map { row in
            (Double(row.taxable + row.other + row.pay - row.oas) / 100 / f, Double(row.pay) / 100 / f)
        }
    }

    mutating func add(_ who: Int, _ year: Int, taxed: Bool = false, _ change: (inout Income) -> Void) {
        var row = income[year] ?? [Income(), Income()]
        change(&row[who])
        income[year] = row
        if taxed { taxedYears.insert(year) }
    }

    /// Today's dollars to dollars on a day.
    func inflated(_ d: Day, _ today: Day) -> Double {
        pow(1 + (plan?.inflation ?? 0), max(0, Double(today.days(until: d)) / 365.25))
    }

    /// Counts taking `gross` out of `a` into a bank account on `d` toward the year's income, and gives the tax the bank
    /// holds back from it. From an RRSP, RRIF, LIF or FHSA it's all income (pension income from 65 for the first
    /// three), with tax held back; from investments outside a plan, a quarter of it, for the growth in them.
    /// It goes on its owner's return, half on each for a joint account.
    mutating func income(_ gross: Cents, from a: Account, on d: Day, plan: RetirementPlan?) -> Cents {
        let y = d.year
        let owners = plan?.returns(a.holder) ?? [(0, 1)]
        func part(_ c: Cents, _ share: Double) -> Cents { share == 1 ? c : Cents((Double(c) * share).rounded()) }
        guard a.taxedWithdrawals else {
            if a.taxedShare > 0 { for (who, share) in owners { add(who, y, taxed: true) { $0.taxable += part(gross / 4, share) } } }
            return 0
        }
        let pension = a.registration?.isPensionIncome == true && plan.map({ $0.age(of: a.holder, on: d) >= 65 }) == true
        for (who, share) in owners {
            add(who, y, taxed: true) { $0.taxable += part(gross, share); if pension { $0.pension += part(gross, share) } }
        }
        // Nothing's held back on what's still owing of the year's minimum.
        let owing = max(0, (minimum[a.id]?[y] ?? 0) - (drawn[a.id]?[y] ?? 0))
        drawn[a.id, default: [:]][y, default: 0] += gross
        let held = withhold ? RetirementDrawdown.withholding(gross - min(gross, owing)) : 0
        withheld[y, default: 0] += held
        return held
    }

    /// A withdrawal from an account: what reaches the cash account, and the tax held back from an RRSP.
    /// `minimum`: part of a year's minimum, which the plan didn't ask for.
    mutating func withdraw(_ gross: Cents, from a: Account, on d: Day, data: AppData, minimum: Bool = false) -> [ProjectedItem] {
        guard let into, gross > 0 else { return [] }
        let held = income(gross, from: a, on: d, plan: plan)
        let tag = minimum ? "|minimum" : ""
        let detail = minimum ? "Part of the year's minimum, from your retirement plan" : drawDetail
        var out = [ProjectedItem(id: "retire|draw|\(a.id)|\(d)\(tag)", date: d, nominal: d, name: "\(a.name) withdrawal",
                                 detail: detail + (held > 0 ? " · \(Money.format(gross)) less tax held back" : ""),
                                 accountID: a.id, amount: -(gross - held), toAccountID: into, categoryID: nil, source: .retirement,
                                 isEstimate: true, isTransfer: true, isLate: false, movedReason: nil)]
        if held > 0 {
            out.append(ProjectedItem(id: "retire|held|\(a.id)|\(d)\(tag)", date: d, nominal: d, name: "Tax held back",
                                     detail: "On the \(a.name) withdrawal", accountID: a.id, amount: -held, toAccountID: nil,
                                     categoryID: data.categoryID(role: .incomeTax), source: .retirement, isEstimate: true,
                                     isTransfer: false, isLate: false, movedReason: nil))
        }
        return out
    }

    /// A retired year's tax, less what was held back, paid (or refunded) on April 30 of the next year. Nil when the
    /// year had no retirement income, or there's nothing to settle.
    func settleTax(year: Int, data: AppData, today: Day, through: Day) -> ProjectedItem? {
        guard let plan, let into, taxedYears.contains(year) else { return nil }
        let rules = plan.rules
        do {
            let due = Day(year + 1, 4, 30)
            guard due <= through, due >= today else { return nil }
            // Work in today's dollars, as the brackets are, then back.
            let f = inflated(Day(year, 7, 1), today)
            let end = Day(year, 12, 31)
            let rows = income[year] ?? [Income(), Income()]
            // Each person's own return. What's owed is what the rest adds on top of the pay. The pay's own tax came off
            // each pay, and any gap between that and this estimate isn't the withdrawal's doing, so it isn't billed
            // here. In a year before you retire the same goes for other income: the forecast takes it as it's entered
            // in every such year, so taking something out of an RRSP doesn't bring a bill for it.
            let people = (plan.partner == nil ? [0] : [0, 1]).map { who -> RetirementRules.ReturnYear in
                let row = rows[who]
                let pay = Double(row.pay) / 100 / f, other = Double(row.other) / 100 / f
                return RetirementRules.ReturnYear(income: Double(row.taxable) / 100 / f + other + pay, pension: Double(row.pension) / 100 / f,
                                                  oas: Double(row.oas) / 100 / f, settled: pay + (end < plan.retireDay ? other : 0),
                                                  age: who == 0 ? plan.age(on: end) : plan.partner!.age(on: end))
            }
            let tables = PayrollTables.year(today.year, data.settings.home)
            let tax = RetirementRules.householdTax(people, split: plan.splitPension != false,
                                                   clawbackFrom: Double(rules.oasClawbackFrom) / 100, in: tables).tax
            let owing = Cents((tax * 100 * f).rounded()) - (withheld[year] ?? 0)
            guard abs(owing) >= 100 else { return nil }
            return ProjectedItem(id: "retire|tax|\(year)", date: due, nominal: due,
                                 name: owing > 0 ? "Income tax owing for \(year)" : "Tax refund for \(year)",
                                 detail: "The year's tax on your income beyond pay from a job, less what was held back, from your retirement plan",
                                 accountID: into, amount: -owing, toAccountID: nil, categoryID: data.categoryID(role: .incomeTax),
                                 source: .retirement, isEstimate: true, isTransfer: false, isLate: false, movedReason: nil)
        }
    }
}
