import Foundation

/// How day-to-day spending is going against the month, for the sentence at the top of the Budget screen.
public struct BudgetPace: Sendable {
    public enum Status: Equatable, Sendable {
        /// A month still to come.
        case ahead
        /// A month that's over: what was left (negative: overspent).
        case finished(left: Cents)
        /// More spent and scheduled than there is.
        case over(by: Cents)
        /// Spending faster than the month is going, mostly in this category.
        case fast(by: Cents, mostly: String?)
        /// Spending more slowly than the month is going.
        case slow(by: Cents)
        case onPace
        /// Nothing to spend this month: bills and set-asides take everything coming in.
        case nothingToSpend
    }
    public var status: Status
    /// Where day-to-day spending would be by the end of today if it went evenly through the month.
    public var expectedByToday: Cents
    /// Days left in the month, today included.
    public var daysLeft: Int
    /// What's left, a week at a time, to the end of the month.
    public var perWeek: Cents
    /// Day of the month today is (0 before the month, its length after it).
    public var dayOfMonth: Int
}

/// Money set aside for a cost that comes once or twice a year, and how it's doing.
public struct BudgetPot: Identifiable, Sendable {
    public var category: Category
    public var path: String
    /// Set aside each month.
    public var monthly: Cents
    /// In the pot now: everything set aside since it started, less what's been spent from it.
    public var balance: Cents
    public var spentThisMonth: Cents
    /// The next time the schedule pays out of it, and how much, within the coming year.
    public var target: Cents?
    public var due: Day?
    /// Short of the target by its date, at the monthly amount (0 when on track).
    public var short: Cents
    /// What a month would cover the target in time.
    public var neededMonthly: Cents?
    public var id: UUID { category.id }
    public var onTrack: Bool { target != nil && short == 0 }
}

public extension Array where Element == Int {
    /// The middle value, or the two middle ones averaged (rounded toward zero); nil when empty.
    var median: Int? {
        let s = sorted()
        guard !s.isEmpty else { return nil }
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
}

/// A category's spending in past months, to plan from.
public struct SpendingHistory: Sendable {
    /// Full months before the one being planned, oldest first, from when there's data.
    public var months: [(month: Day, spent: Cents)]
    public var lastThreeAverage: Cents? {
        let last = months.suffix(3)
        return last.isEmpty ? nil : last.reduce(0) { $0 + $1.spent } / last.count
    }
    public var median: Cents? { months.map(\.spent).median }
    /// The same month a year before.
    public func sameMonthLastYear(as month: Day) -> Cents? {
        let target = month.firstOfMonth.adding(months: -12)
        return months.first { $0.month == target }?.spent
    }
}

/// A day-to-day amount offered when a budget is built from what you spend.
public struct BudgetSuggestion: Identifiable, Sendable {
    public var category: Category
    /// The middle month of the last three, rounded up to ten dollars.
    public var typical: Cents
    /// The day-to-day categories it plans for: itself and those inside it.
    public var covers: Set<UUID>
    public var id: UUID { category.id }
}

/// A bill paid for more than the schedule had it at.
public struct BillOverrun: Identifiable, Sendable {
    public var ruleID: UUID
    public var name: String
    /// The scheduled date of the payment it made.
    public var due: Day
    /// Positive: what left the account.
    public var paid: Cents
    /// What the schedule had it at: the bill template's estimate, or the item's amount.
    public var expected: Cents
    /// The category the bill is filed under: the item's own, or else its template's first line's.
    public var categoryID: UUID?
    public var over: Cents { paid - expected }
    public var id: String { "\(ruleID)|\(due)" }
}

/// One bill or fixed payment in a month: a transaction, or a scheduled item, with its lines added together.
public struct BudgetPayment: Identifiable, Hashable, Sendable {
    public var id: String
    public var date: Day
    public var name: String
    public var amount: Cents
    public var isPaid: Bool
}

/// What's yours to spend until the next pay, and what goes out before it that's already counted.
public struct UntilPayday: Sendable {
    public var payday: Day
    /// What lands that day.
    public var pay: Cents
    /// Days until then, today included.
    public var days: Int
    /// Those days' share of what's left for the month.
    public var toSpend: Cents
    public var perDay: Cents
    /// Bills and fixed payments still to come before payday, largest first.
    public var goingOut: [BudgetPayment]
    /// Transfers into savings still to come before payday.
    public var toSavings: Cents
}

extension UntilPayday {
    /// How many of the bills before payday the line names; the rest are counted but not named.
    public static let billsNamed = 2

    /// What goes out before payday that's already counted, for the line under Yours to spend.
    public var alreadyCounted: String {
        Self.alreadyCounted(bills: goingOut.map { (name: $0.name, amount: $0.amount) }, toSavings: toSavings)
    }

    /// The sentence itself: bills largest first, then savings, with "goes" and "is" when there's only one of them.
    public static func alreadyCounted(bills: [(name: String, amount: Cents)], toSavings: Cents) -> String {
        func dollars(_ c: Cents) -> String { Money.format(c, decimals: false) }
        var parts = bills.prefix(billsNamed).map { "\($0.name) (\(dollars($0.amount)))" }
        if toSavings > 0 { parts.append("the \(dollars(toSavings)) to savings") }
        guard let last = parts.last else { return "Nothing fixed goes out before then." }
        let list = parts.count == 1 ? last : parts.dropLast().joined(separator: ", ") + " and " + last
        let one = parts.count == 1
        return list.prefix(1).uppercased() + list.dropFirst()
            + " \(one ? "goes" : "go") out before then and \(one ? "is" : "are") already counted."
    }
}

/// Spending this month with no category, and the category its payee went under last time.
public struct UnfiledSpending: Identifiable, Sendable {
    public var transaction: Transaction
    /// The part with no category (all of it, unless it's split and some lines are filed).
    public var amount: Cents
    public var suggestion: UUID?
    public var id: UUID { transaction.id }
}

extension BudgetEngine {
    public static func pace(_ b: BudgetMonth, today: Day) -> BudgetPace {
        let days = b.daysInMonth
        let dayOfMonth = today < b.month ? 0 : today > b.month.lastOfMonth ? days : today.day
        let daysLeft = days - max(dayOfMonth, 1) + 1
        let left = b.left
        let perWeek = dayOfMonth >= days && today > b.month.lastOfMonth ? 0 : max(left, 0) * 7 / max(daysLeft, 1)
        let room = b.yoursToSpend
        let expected = room > 0 ? room * dayOfMonth / days : 0
        let status: BudgetPace.Status
        if today > b.month.lastOfMonth {
            status = .finished(left: left)
        } else if room <= 0 && b.dayToDaySpent == 0 {
            status = .nothingToSpend
        } else if left < 0 {
            status = .over(by: -left)
        } else if dayOfMonth == 0 {
            status = .ahead
        } else {
            let spent = b.dayToDaySpent
            // Within 3% of the month's money (and at least $25) counts as on pace.
            let slack = max(room * 3 / 100, 2_500)
            if spent > expected + slack {
                // The category furthest past where it would be on pace.
                let fraction = Double(dayOfMonth) / Double(days)
                let worst = b.envelopes
                    .map { (name: $0.node.category.name, past: $0.spent - Int(Double($0.planned) * fraction)) }
                    .max { $0.past < $1.past }
                status = .fast(by: spent - expected, mostly: (worst?.past ?? 0) > 0 ? worst?.name : nil)
            } else if spent < expected - slack {
                status = .slow(by: expected - spent)
            } else {
                status = .onPace
            }
        }
        return BudgetPace(status: status, expectedByToday: expected, daysLeft: daysLeft, perWeek: perWeek, dayOfMonth: dayOfMonth)
    }

    /// Income from the schedule smaller than this isn't a pay.
    public static let smallestPay: Cents = 10_000

    /// The next pay after today (income from the schedule), within the month or, `beyondMonth`, whenever it comes: its
    /// day and what lands.
    public static func nextPay(_ data: AppData, projection p: Projection, month: Day,
                               beyondMonth: Bool = false) -> (day: Day, amount: Cents)? {
        let income = Set(data.categories.filter(\.isIncome).map(\.id))
        guard let first = p.items.first(where: { it in
            it.date > p.today && (beyondMonth || it.date <= month.lastOfMonth) && it.amount >= smallestPay && !it.isTransfer
                && it.categoryID.map(income.contains) == true
        }) else { return nil }
        // Everything that lands from the schedule that day, less what comes off it.
        let amount = p.items.filter { $0.date == first.date && $0.categoryID.map(income.contains) == true && !$0.isTransfer }
            .reduce(0) { $0 + $1.amount }
        return (first.date, amount)
    }

    /// The month's bills and fixed payments, done and still to come, by date and then name.
    public static func fixedPayments(_ data: AppData, projection p: Projection, in b: BudgetMonth) -> [BudgetPayment] {
        let payroll = data.payrollCategories
        var order: [String] = []
        var byKey: [String: BudgetPayment] = [:]
        for e in entries(data, projection: p, month: b.month, categories: b.fixedCategories) {
            let key = e.itemID
            if byKey[key] == nil {
                order.append(key)
                // What comes off a pay is named for the pay, not as if the employer were billing you.
                let name = e.categoryID.map(payroll.contains) == true ? "Off your pay from \(e.payee)" : e.payee
                byKey[key] = BudgetPayment(id: key, date: e.date, name: name, amount: 0, isPaid: !e.isScheduled)
            }
            byKey[key]?.amount += e.spent
        }
        return order.compactMap { byKey[$0] }.sorted { ($0.date, $0.name) < ($1.date, $1.name) }
    }

    /// The stretch from today to the next pay, or nil when no pay is due in the rest of the month. Only today's month has
    /// one: another month's next pay after today isn't in it.
    public static func untilPayday(_ data: AppData, projection p: Projection, in b: BudgetMonth, today: Day) -> UntilPayday? {
        guard b.month == today.firstOfMonth, let pay = nextPay(data, projection: p, month: b.month) else { return nil }
        let days = max(today.days(until: pay.day), 1)
        let amount: Cents = max(b.left, 0) * days / max(pace(b, today: today).daysLeft, 1)
        let bills = fixedPayments(data, projection: p, in: b)
            .filter { !$0.isPaid && $0.date < pay.day && $0.amount > 0 }
            .sorted { $0.amount > $1.amount }
        let saving = b.savings.filter { !$0.done && $0.date < pay.day }.reduce(0) { $0 + $1.amount }
        return UntilPayday(payday: pay.day, pay: pay.amount, days: days, toSpend: amount, perDay: amount / days,
                           goingOut: bills, toSavings: saving)
    }

    /// What was spent under each of these categories by month, for the months `included` says, and the day of the
    /// first transaction at all (money moved into savings too, months not included, and accounts `accounts` leaves out).
    private static func spentByMonth(_ data: AppData, categories: Set<UUID>, accounts: AccountFilter = .all,
                                     included: (Day) -> Bool)
        -> (first: Day?, spent: [UUID: [Day: Cents]]) {
        let scope = BudgetScope(data)
        var first: Day?
        var spent: [UUID: [Day: Cents]] = [:]
        for t in data.transactions where !scope.isMortgageSide(t) {
            let tm = t.date.firstOfMonth
            if first.map({ t.date < $0 }) ?? true { first = t.date }
            guard included(tm), scope.savingsTransfer(t) == nil, accounts.includes(t.accountID) else { continue }
            for a in t.allocations {
                guard let c = a.categoryID, categories.contains(c) else { continue }
                spent[c, default: [:]][tm, default: 0] += -a.amount
            }
        }
        return (first, spent)
    }

    /// What was spent under these categories in one month, counted as `history` counts it.
    public static func spent(_ data: AppData, categories: Set<UUID>, in month: Day, accounts: AccountFilter = .all) -> Cents {
        let m = month.firstOfMonth
        return spentByMonth(data, categories: categories, accounts: accounts) { $0 == m }.spent.values.reduce(0) { $0 + ($1[m] ?? 0) }
    }

    /// Money set aside in each irregular category, as of the end of `month` (today, for this month).
    public static func pots(_ data: AppData, projection p: Projection, month: Day) -> [BudgetPot] {
        let m = month.firstOfMonth
        let potCats = data.categories.filter { c in
            !c.isIncome && data.budgetKind(c, auto: false, regularMonthly: 0) == .setAside
                && (!c.isArchived || c.monthlyBudget != 0)
        }
        let ids = Set(potCats.map(\.id))
        guard !ids.isEmpty else { return [] }
        let (firstDay, spent) = spentByMonth(data, categories: ids) { $0 <= m }
        let firstMonth = firstDay?.firstOfMonth
        var out: [BudgetPot] = []
        let headings = Set(data.categories.filter { !$0.isArchived }.compactMap(\.parentID))
        for c in potCats {
            // A heading with categories inside it holds a pot only when it's planned or spent from; a category with
            // none inside it holds one even empty, so it shows under Set aside to be planned.
            let own = spent[c.id] ?? [:]
            let funded = c.monthlyBudget != 0 || c.potOpening != nil
                || (c.monthPlans ?? [:]).values.contains { $0 != 0 } || (c.planHistory ?? [:]).values.contains { $0 != 0 }
                || data.budgetMentions(c.id)
            guard funded || !own.isEmpty || (!headings.contains(c.id) && !c.isArchived) else { continue }
            let start = c.potStart?.firstOfMonth ?? firstMonth ?? m
            var balance = c.potOpening ?? 0
            var cur = start
            while cur <= m {
                balance += data.planned(c, in: cur) + (data.budgetBook?.total(.pot(c.id), in: cur) ?? 0) - (own[cur] ?? 0)
                cur = cur.adding(months: 1)
            }
            // The next payment the schedule makes from it: one due today, or overdue and moved to today, counts.
            let next = p.items.first { it in
                it.date >= p.today && !it.isTransfer && it.amount < 0
                    && it.allocations.contains { $0.categoryID == c.id }
            }
            var target: Cents?, due: Day?, short: Cents = 0, needed: Cents?
            if let next {
                let amount = -next.allocations.filter { $0.categoryID == c.id }.reduce(0) { $0 + $1.amount }
                target = amount; due = next.date
                // Months still to set aside before it's due, counting the month it's due in.
                let months = max(monthsBetween(m, next.date.firstOfMonth), 0)
                let toCome = months == 0 ? 0 : (1...months).reduce(0) { $0 + data.planned(c, in: m.adding(months: $1)) }
                let byThen = balance + toCome
                short = max(amount - byThen, 0)
                if short > 0 && months > 0 { needed = (amount - balance + months - 1) / months }
            }
            out.append(BudgetPot(category: c, path: data.path(of: c.id), monthly: data.planned(c, in: m), balance: balance,
                                 spentThisMonth: own[m] ?? 0, target: target, due: due, short: short, neededMonthly: needed))
        }
        return out
    }

    /// The first month planning `month` can't plan from: the month today is in isn't over, so a later month plans
    /// from the months before it.
    public static func historyEnd(before month: Day, today: Day) -> Day {
        min(month.firstOfMonth, today.firstOfMonth)
    }

    /// The first month planning counts, from the day of the household's first transaction: its month, or the month
    /// after when records start part way through it and that next month is over before `end`.
    public static func firstFullMonth(firstDay: Day, end: Day) -> Day {
        let next = firstDay.firstOfMonth.adding(months: 1)
        return firstDay != firstDay.firstOfMonth && next < end ? next : firstDay.firstOfMonth
    }

    /// `firstFullMonth` for this data, for planning up to `end`; nil when it has no transactions.
    public static func historyStart(_ data: AppData, end: Day) -> Day? {
        spentByMonth(data, categories: []) { _ in false }.first.map { firstFullMonth(firstDay: $0, end: end) }
    }

    /// What was spent under these categories in up to `n` full months before `historyEnd`, back as far as there's data,
    /// from `firstFullMonth`.
    public static func history(_ data: AppData, categories: Set<UUID>, before month: Day, today: Day,
                               months n: Int = 12, accounts: AccountFilter = .all) -> SpendingHistory {
        let m = historyEnd(before: month, today: today)
        let from = m.adding(months: -n)
        let (firstDay, spent) = spentByMonth(data, categories: categories, accounts: accounts) { $0 >= from && $0 < m }
        guard let firstDay else { return SpendingHistory(months: []) }
        var out: [(month: Day, spent: Cents)] = []
        var cur = max(from, firstFullMonth(firstDay: firstDay, end: m))
        while cur < m {
            out.append((cur, spent.values.reduce(0) { $0 + ($1[cur] ?? 0) }))
            cur = cur.adding(months: 1)
        }
        return SpendingHistory(months: out)
    }

    /// How many months a suggestion looks back over.
    public static let suggestionMonths = 3

    /// A starting plan for each day-to-day category without one: the middle of its last three months.
    /// Categories with others inside them are planned as one, with everything inside counted.
    public static func suggestions(_ data: AppData, projection p: Projection, month: Day) -> [BudgetSuggestion] {
        let b = BudgetEngine.month(data, projection: p, month: month)
        // Each day-to-day category with no day-to-day category above it, with the day-to-day ones below it that are
        // reached without passing through bills or set-asides.
        func reach(_ n: BudgetNode) -> [UUID] { [n.id] + n.children.filter { $0.kind == .dayToDay }.flatMap(reach) }
        var out: [BudgetSuggestion] = []
        func walk(_ n: BudgetNode, underDayToDay: Bool) {
            if n.kind == .dayToDay && !underDayToDay {
                let ids = Set(reach(n))
                let h = history(data, categories: ids, before: month, today: p.today, months: suggestionMonths)
                let s = h.months.map(\.spent).sorted()
                let mid = s.isEmpty ? 0 : s[s.count / 2]
                out.append(BudgetSuggestion(category: n.category, typical: max(0, (mid + 999) / 1_000 * 1_000), covers: ids))
            }
            for c in n.children { walk(c, underDayToDay: n.kind == .dayToDay) }
        }
        for g in b.groups { walk(g, underDayToDay: false) }
        return out
    }

    /// Plans day-to-day spending from what was spent: each suggestion goes on its category, and anything inside it
    /// is planned as part of it. A cushion for surprises is added as a category of its own when asked for.
    /// Plans start in `month`; earlier months keep theirs, and later months planned on their own follow these. A new
    /// Cushion plans nothing before `month`.
    public static func apply(_ plans: [(suggestion: BudgetSuggestion, amount: Cents)], cushion: Cents, from month: Day,
                             to data: inout AppData) {
        func plan(_ id: UUID, _ amount: Cents) { data.replacePlans(id, with: amount, from: month) }
        for (s, amount) in plans {
            for id in s.covers {
                plan(id, id == s.id ? amount : 0)
                // Kept where they are: a category planned as part of another stays day to day, sharing its plan. One
                // the app kept there from a month keeps that month, or this one if it's earlier.
                if id != s.id, let i = data.categories.firstIndex(where: { $0.id == id }) {
                    let since = data.categories[i].budgetKind == .dayToDay ? data.categories[i].budgetKindSince : nil
                    data.categories[i].budgetKind = .dayToDay
                    data.categories[i].budgetKindSince = since.map { min($0, AppData.monthKey(month)) }
                }
            }
        }
        if let c = data.categories.first(where: { $0.name == "Cushion" && $0.parentID == nil }) {
            plan(c.id, cushion)
        } else if cushion > 0, let id = data.addCategory(name: "Cushion", under: nil),
                  let i = data.categories.firstIndex(where: { $0.id == id }) {
            // Planned from `month`, the way a category added from the Budget is: months before it plan nothing (#171).
            data.categories[i].budgetKind = .dayToDay
            data.categories[i].budgetKindSince = nil
            plan(id, cushion)
        }
    }

    /// Bills paid this month for more than they were scheduled for, most over first. A bill with a template is held
    /// to its estimate as it stood before that bill came in, not to the bill itself. One paid for less, one with
    /// nothing scheduled, or a difference under a dollar isn't listed. With `categories`, only bills filed under one
    /// of them, or under nothing: one with no category shows nowhere else on the Budget.
    public static func billsOver(_ data: AppData, month: Day, categories: Set<UUID>? = nil) -> [BillOverrun] {
        let first = month.firstOfMonth, last = month.lastOfMonth
        let mortgageAccounts = Set(data.accounts.filter { $0.kind == .mortgage }.map(\.id))
        let savings = data.savingsRules
        var paid: [String: (rule: RecurringRule, due: Day, paid: Cents, payments: Int)] = [:]
        for t in data.transactions where t.date >= first && t.date <= last && !mortgageAccounts.contains(t.accountID) {
            // Only a payment that fulfilled a bill on the schedule, for a set amount: not an estimate of spending,
            // a card's whole balance, or one paid as needed.
            guard let r = data.rule(t.ruleID), let due = t.fulfills, r.direction == .expense, !r.isEstimate,
                  r.asNeeded != true, r.wholeBalance != true, savings[r.id] == nil else { continue }
            if let categories {
                let filed = Set(t.allocations.compactMap(\.categoryID) + [r.categoryID].compactMap { $0 })
                guard filed.isEmpty || !filed.isDisjoint(with: categories) else { continue }
            }
            let key = "\(r.id)|\(due)"
            paid[key, default: (r, due, 0, 0)].paid += -t.amount
            paid[key]?.payments += 1
        }
        let cal = BusinessCalendar(years: (first.year - 2)...(last.year + 1), settings: data.settings)
        func scheduled(_ r: RecurringRule, _ due: Day) -> Cents {
            var before = r
            // A template that follows the bills has learned from this one too: fitted again to the bills before it,
            // it says what was expected.
            if r.amountFromBills, r.bill?.followsBills == true, let paidBill = r.billsByPayment(calendar: cal)[due] {
                before.bills = (r.bills ?? []).filter { $0.date < paidBill.date }
                if !(before.bills ?? []).isEmpty, let t = before.fittedBill(calendar: cal) { before.bill = t }
            }
            return before.expectedPayment(on: due, received: [:], inflation: data.inflationRate).amount
        }
        return paid.values.compactMap { p -> BillOverrun? in
            // Two payments due the same day are held to what both were scheduled for.
            let payments = min(p.payments, max(1, p.rule.schedule.payments(on: p.due, calendar: cal)))
            let expected = scheduled(p.rule, p.due) * payments
            guard expected > 0, p.paid - expected >= 100 else { return nil }
            return BillOverrun(ruleID: p.rule.id, name: p.rule.name, due: p.due, paid: p.paid, expected: expected,
                               categoryID: p.rule.categoryID ?? p.rule.bill?.lines.lazy.compactMap(\.categoryID).first)
        }
        .sorted { ($0.over, $1.name) > ($1.over, $0.name) }
    }

    /// Spending this month that has no category, newest first, with the category its payee went under last time.
    public static func unfiled(_ data: AppData, month: Day) -> [UnfiledSpending] {
        let first = month.firstOfMonth, last = month.lastOfMonth
        func key(_ s: String) -> String { s.lowercased().trimmingCharacters(in: .whitespaces) }
        var lastFiled: [String: (day: Day, category: UUID)] = [:]
        for t in data.transactions where !t.isTransfer {
            guard let c = t.categoryID, data.category(c)?.isArchived != true else { continue }
            let k = key(t.payee)
            if lastFiled[k].map({ $0.day <= t.date }) ?? true { lastFiled[k] = (t.date, c) }
        }
        let scope = BudgetScope(data)
        return data.transactions.filter { t in
            t.date >= first && t.date <= last && !t.isTransfer && !t.isFiled && scope.counts(t)
        }
        .sorted { $0.date > $1.date }
        .compactMap { t in
            let open = t.allocations.reduce(0) { $0 + ($1.categoryID == nil && $1.amount < 0 ? -$1.amount : 0) }
            return open > 0 ? UnfiledSpending(transaction: t, amount: open, suggestion: lastFiled[key(t.payee)]?.category) : nil
        }
    }
}

/// Whole months from one month to another.
func monthsBetween(_ a: Day, _ b: Day) -> Int { (b.year - a.year) * 12 + (b.month - a.month) }
