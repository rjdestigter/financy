import Foundation

/// The forecast's scheduled items, before anything that's only known on its day, and the ones you skipped.
struct ScheduledItems {
    let skips: Settlements
    let accounts: [UUID: Account]
    let today: Day
    var items: [ProjectedItem] = []
    var skipped: [ProjectedItem] = []
    /// Occurrences from the matching window that an account's balance already counts, on their own day. They feed no
    /// balance: they only tell what happened, like a pay that's in the balance but not in the transactions yet.
    var inBalance: [ProjectedItem] = []

    init(skips: Settlements, accounts: [UUID: Account], today: Day) {
        self.skips = skips
        self.accounts = accounts
        self.today = today
    }

    /// Occurrences from here on can still be matched to a recorded transaction.
    var lookBack: Day { today.adding(days: -ProjectionEngine.matchWindowDays) }

    /// Puts an occurrence in, unless it's recorded or already in its account's balance. A late one is due today (a late
    /// estimate just didn't happen); a skipped one goes with the skipped ones, unless it's late.
    mutating func add(_ source: ProjectedItem.Source, key: UUID, o: Occurrence, name: String, detail: String, account: UUID,
                      amount: Cents, to: UUID?, category: UUID?, estimate: Bool, transfer: Bool,
                      lines: [LineItem]? = nil, billID: UUID? = nil) {
        let id = "\(key)|\(o.key)"
        guard !skips.isMatched(id) else { return }
        let late = o.actual < today
        if late && estimate { return }
        let skip = skips.isSkipped(id)
        if skip && late { return }
        let counted = accounts[account]?.balanceCounts(o.actual) ?? false
        if counted && (skip || o.actual > today) { return }
        let item = ProjectedItem(id: id, date: counted || !late ? o.actual : today, nominal: o.nominal, name: name, detail: detail,
                                 accountID: account, amount: amount, toAccountID: to, categoryID: category,
                                 source: source, isEstimate: estimate, isTransfer: transfer, isLate: late && !counted,
                                 movedReason: o.movedReason, lines: lines, billID: billID,
                                 moved: o.planned.map { MovedPayment(planned: $0, to: o.actual) })
        if counted { inBalance.append(item) } else if skip { skipped.append(item) } else { items.append(item) }
    }

    /// Puts in one occurrence of a recurring item, `e` signed by its direction. A pay's lines go with it; it's no estimate.
    mutating func add(_ r: RecurringRule, o: Occurrence, _ e: ExpectedPayment, isPay: Bool) {
        switch r.direction {
        case .income:
            add(.rule(r.id), key: r.id, o: o, name: r.name, detail: r.detail, account: r.accountID, amount: e.amount,
                to: nil, category: r.categoryID, estimate: r.isEstimate && !isPay, transfer: false, lines: isPay ? e.lines : nil)
        case .expense:
            add(.rule(r.id), key: r.id, o: o, name: r.name, detail: r.detail, account: r.accountID, amount: -e.amount,
                to: nil, category: r.categoryID, estimate: r.isEstimate, transfer: false, lines: e.lines, billID: e.billID)
        case .transfer:
            add(.rule(r.id), key: r.id, o: o, name: r.name, detail: r.detail, account: r.accountID, amount: -e.amount,
                to: r.toAccountID, category: r.categoryID, estimate: r.isEstimate, transfer: true)
        }
    }

    /// Your budget's day-to-day plan in place of the spending estimates it replaces, except in a month it keeps them.
    mutating func spend(_ budget: (items: [ProjectedItem], summary: BudgetSpending, keep: Set<Day>)) {
        let gone = Set(budget.summary.replaced)
        func replaced(_ it: ProjectedItem) -> Bool {
            if case .rule(let r) = it.source { gone.contains(r) && !budget.keep.contains(it.date.firstOfMonth) } else { false }
        }
        items.removeAll(where: replaced)
        skipped.removeAll(where: replaced)
        inBalance.removeAll(where: replaced)
        items += budget.items
    }
}

extension Account {
    /// Whether the balance already counts what happens on `day`: a balance "as of" a date includes everything up to it.
    func balanceCounts(_ day: Day) -> Bool { day <= balanceDate }
}

/// One of your own withdrawals that falls after the forecast ends, in its last year: it still counts toward that
/// year's minimum.
struct LaterWithdrawal {
    var from: UUID
    var to: UUID?
    var on: Day
    var gross: Cents
}

/// Recurring items in the forecast. Pay deposits follow the pay calculator; items set to rise grow each year.
enum RuleForecast {
    /// Adds every active recurring item's occurrences through `through`, and what comes off each pay into the group
    /// RRSP. `stops`: the home sale's day and the items it stops. Gives your own withdrawals after the end.
    static func add(_ data: AppData, to s: inout ScheduledItems, calendar cal: BusinessCalendar, through: Day,
                    plan: RetirementPlan?, stops: (from: Day, rules: Set<UUID>)?) -> [LaterWithdrawal] {
        let accounts = s.accounts, today = s.today, lookBack = s.lookBack
        // With a plan, your own withdrawals from an RRSP, RRIF, LIF or FHSA count toward the year's minimum, whenever
        // they fall: also the ones in the forecast's last year that come after the forecast itself ends.
        func isOwnDraw(_ r: RecurringRule) -> Bool {
            guard plan != nil, r.direction != .income, let from = accounts[r.accountID], from.taxedWithdrawals else { return false }
            return MoneyOut.way(from: from, to: r.direction == .transfer ? r.toAccountID.flatMap { accounts[$0] } : nil) == .withdrawal
        }
        var later: [LaterWithdrawal] = []
        let lastYearEnd = Day(through.year, 12, 31)
        let inflation = data.inflationRate
        let jobs = Dictionary(data.jobs.compactMap { j in j.ruleID.map { ($0, j) } }, uniquingKeysWith: { a, _ in a })
        for r in data.rules where schedules(r) {
            let job = jobs[r.id], isPay = job != nil
            let pays = job.map { data.pays(of: $0, through: through) } ?? [:]
            let payrollRRSP = job?.rrspAccountID.flatMap { accounts[$0] }
            // The main job's keep their old ids.
            let rrspID = r.id == data.payroll?.ruleID ? "payrollRRSP" : "payrollRRSP|\(r.id)"
            // A utility bill: the bill's own amount once it's arrived, otherwise the template's estimate.
            let received = r.amountFromBills ? r.billsByPayment(calendar: cal) : [:]
            let ownDraw = isOwnDraw(r)
            for o in r.occurrences(from: lookBack, through: ownDraw ? lastYearEnd : through, calendar: cal) {
                if let stops, stops.rules.contains(r.id), o.actual >= stops.from { continue }
                var e = r.expectedPayment(on: o.nominal, received: received, inflation: inflation)
                if isPay, let p = pays[o.nominal] {
                    e = ExpectedPayment(amount: p.pay.net, lines: data.payLines(p.pay))
                    // What comes off the pay into the group RRSP (yours and your employer's) lands there the same day,
                    // unless the pay is skipped.
                    let into = p.pay.total(.rrsp) + p.pay.items.filter(\.isEmployerRRSP).reduce(0) { $0 + $1.amount }
                    let payKey = "\(r.id)|\(o.key)"
                    if let a = payrollRRSP, into > 0, !a.balanceCounts(o.actual), o.actual >= today,
                       !s.skips.isMatched(payKey), !s.skips.isSkipped(payKey) {
                        s.items.append(ProjectedItem(id: "\(rrspID)|\(o.key)", date: o.actual, nominal: o.nominal,
                                                     name: "Payroll RRSP contribution", detail: "Yours and your employer's, from each pay",
                                                     accountID: a.id, amount: into, toAccountID: nil,
                                                     categoryID: data.categoryID(role: .rrspContribution),
                                                     source: .rule(r.id), isEstimate: false, isTransfer: false, isLate: false,
                                                     movedReason: o.movedReason, comesWithPay: true))
                    }
                }
                let amt = e.amount, lines = e.lines, billID = e.billID
                guard amt != 0 else { continue }
                if o.actual > through {
                    // Past the end: only counted toward the year's minimum.
                    let id = "\(r.id)|\(o.key)"
                    if amt > 0, !s.skips.isMatched(id), !s.skips.isSkipped(id) {
                        later.append(LaterWithdrawal(from: r.accountID, to: r.direction == .transfer ? r.toAccountID : nil,
                                                     on: o.actual, gross: amt))
                    }
                    continue
                }
                s.add(r, o: o, ExpectedPayment(amount: amt, lines: lines, billID: billID), isPay: isPay)
            }
        }
        return later
    }

    /// Whether the recurring item's occurrences are scheduled in the forecast: not one paid as needed or by whole balance.
    static func schedules(_ r: RecurringRule) -> Bool { r.isActive && r.asNeeded != true && r.wholeBalance != true }
}

/// The mortgage in the forecast: its payments leave the paying account until it's paid off, and the property tax
/// that was part of each payment carries on after that.
enum MortgageForecast {
    /// Adds the mortgage's payments and extra payments through `through`, none from the home sale on (`saleDate`).
    /// Gives the mortgage's schedule, and the same without extra payments.
    static func add(_ data: AppData, to s: inout ScheduledItems, calendar cal: BusinessCalendar, through: Day,
                    saleDate: Day?) -> (schedule: MortgageProjection, baseline: MortgageProjection)? {
        guard let m = data.mortgage else { return nil }
        let lookBack = s.lookBack
        let mp = MortgageEngine.project(m, calendar: cal)
        let baseline = MortgageEngine.project(m, calendar: cal, includeExtras: false)
        let paidOff = mp.payoffDate
        let mortgageCat = data.categoryID(role: .mortgage)
        let splitter = MortgageSplitter(m, transactions: data.transactions, calendar: cal, through: through)
        for o in m.paymentSchedule.occurrences(from: lookBack, through: through, calendar: cal) {
            if let saleDate, o.actual >= saleDate { break }
            let pay = m.payment(on: o.actual)
            guard let amount = mp.regularPayment(for: o, scheduled: pay?.amount ?? 0) else {
                let tax = pay?.taxPortion ?? 0
                guard tax > 0 else { continue }
                s.add(.mortgagePayment, key: m.paymentRuleID, o: o, name: "Property tax", detail: "Mortgage paid off",
                      account: m.payFromAccountID, amount: -tax, to: nil, category: mortgageCat, estimate: false, transfer: false)
                continue
            }
            let before = s.items.count
            s.add(.mortgagePayment, key: m.paymentRuleID, o: o, name: "Mortgage payment",
                  detail: o.actual == paidOff ? "Final payment, includes property tax" : "Includes property tax",
                  account: m.payFromAccountID, amount: -amount, to: m.accountID, category: mortgageCat,
                  estimate: false, transfer: true)
            // Split into interest, principal and property tax, like the payment once it's recorded.
            if s.items.count > before {
                s.items[before].lines = splitter.split(nominal: o.nominal, turn: o.turn, amount: amount).map(data.mortgageLines)
            }
        }
        for plan in m.extras where plan.enabled {
            for o in plan.schedule.occurrences(from: lookBack, through: through, calendar: cal) {
                if let saleDate, o.actual >= saleDate { break }
                guard let amount = mp.extraPayment(plan, for: o) else { continue }
                s.add(.mortgageExtra(plan.id), key: plan.id, o: o, name: "Extra mortgage payment", detail: plan.name,
                      account: m.payFromAccountID, amount: -amount, to: m.accountID,
                      category: data.categoryID(role: .extraMortgage), estimate: false, transfer: true)
            }
        }
        return (mp, baseline)
    }

    /// What's owed on the mortgage at the end of each day, as a negative balance: nothing from the home sale on.
    static func daily(_ m: MortgageConfig, _ mp: MortgageProjection, today: Day, days: Int, saleDate: Day?) -> [BalancePoint] {
        var pts: [BalancePoint] = []
        var bal = -m.balance, idx = 0
        for i in 0...days {
            let d = today.adding(days: i)
            while idx < mp.rows.count && mp.rows[idx].date <= d { bal = -mp.rows[idx].balance; idx += 1 }
            if let saleDate, d >= saleDate { bal = 0 }
            pts.append(BalancePoint(day: d, balance: bal))
        }
        return pts
    }
}
