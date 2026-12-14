import Foundation

/// Overview's check-in after a pay lands in the everyday account: what came in, what goes out before the next pay,
/// and what's extra, with the accounts it could go to. Worked out from the forecast, so nothing new is saved.
public struct PaydayCheckIn: Sendable {
    /// One pay on the payday: recorded from the bank, or still only on the schedule.
    public struct Pay: Sendable, Hashable {
        public var name: String
        public var amount: Cents
        public var isRecorded: Bool
        /// The day it reached the account, or is forecast to.
        public var landed: Day
    }

    /// What's extra is shown in whole tens of dollars, and not at all below this much.
    public static let roundTo: Cents = 1_000
    public static let smallestExtra: Cents = 5_000
    /// Daily interest is a year's rate over this many days, as the forecast works it out.
    static let interestDaysPerYear = 365.0

    public var today: Day
    /// The pays' day on the schedule, before any weekend shift: the check-in is done once per payday.
    public var payday: Day
    public var pays: [Pay]
    public var account: Account
    public var nextPay: (day: Day, amount: Cents)?
    /// Payments out of the account before the next pay, largest first; transfers to savings are counted apart.
    public var goingOut: [(name: String, amount: Cents)]
    public var toSavings: Cents
    /// Budget's "Until payday" figure, when the next pay is this month.
    public var forSpending: Cents?
    /// What the account can spare: its lowest point ahead above its low-balance alert, no more than what landed.
    public var extra: Cents
    /// The low-balance alert kept on top, or zero.
    public var keep: Cents
    /// Where the extra can go: savings first, then investments outside a TFSA or RRSP.
    public var choices: [Account]

    /// The check-in for the latest payday on or before today, unless it's handled (`handled` is that payday or later),
    /// nothing is extra, or there's nowhere for it to go.
    public static func now(_ data: AppData, projection p: Projection, today: Day, handled: Day?) -> PaydayCheckIn? {
        guard let account = data.everydayAccount else { return nil }
        let pays = latestPays(data, projection: p, account: account.id, today: today)
        guard let payday = pays.day, handled.map({ $0 < payday }) ?? true else { return nil }
        let landed = pays.list.reduce(0) { $0 + $1.amount }
        let keep = max(account.lowBalanceAlert ?? 0, 0)
        let window = today.adding(days: data.settings.lookAheadDays)
        // A forecast shorter than the look-ahead can't show a bill near its end, so nothing is called extra.
        guard p.through >= window, let low = p.lowest(account.id, from: today, through: window) else { return nil }
        let spare = min(low.balance - keep, landed)
        let extra = (spare - interest(on: spare, in: account, from: today, until: low.day)) / roundTo * roundTo
        let choices = data.extraChoices(from: account.id)
        guard extra >= smallestExtra, !choices.isEmpty else { return nil }

        let next = BudgetEngine.nextPay(data, projection: p, month: today.firstOfMonth, beyondMonth: true)
        let before = next?.day ?? window
        let out = p.items.filter { $0.accountID == account.id && $0.date >= today && $0.date < before && $0.amount < 0 }
        let saving = Set(choices.map(\.id))
        let bills = out.filter { $0.source != .budget && !($0.toAccountID.map(saving.contains) ?? false) }
            .map { (name: $0.name, amount: -$0.amount) }.sorted { $0.amount > $1.amount }
        let toSavings = out.filter { $0.toAccountID.map(saving.contains) ?? false }.reduce(0) { $0 - $1.amount }
        let b = BudgetEngine.month(data, projection: p, month: today.firstOfMonth)
        let spending = BudgetEngine.untilPayday(data, projection: p, in: b, today: today).map(\.toSpend)
        return PaydayCheckIn(today: today, payday: payday, pays: pays.list, account: account, nextPay: next,
                             goingOut: bills, toSavings: toSavings, forSpending: spending, extra: extra, keep: keep,
                             choices: choices)
    }

    /// What `amount` would earn in the account by `day`, at its highest rate: moving it gives that up, so it stays too.
    static func interest(on amount: Cents, in a: Account, from today: Day, until day: Day) -> Cents {
        let rate = [a.interestRate, a.interestRateHigh].compactMap { $0 }.max() ?? 0
        guard rate > 0, amount > 0, day > today else { return 0 }
        let grown = Double(amount) * (pow(1 + rate / interestDaysPerYear, Double(today.days(until: day))) - 1)
        return Cents(grown.rounded(.up))
    }

    /// The latest payday whose pays landed in the account, or are due and aren't recorded yet, within the forecast's
    /// matching window, and each pay that day. Paydays are scheduled dates, so a weekend shift or a late import keeps one.
    static func latestPays(_ data: AppData, projection p: Projection, account: UUID, today: Day) -> (day: Day?, list: [Pay]) {
        let income = Set(data.categories.filter(\.isIncome).map(\.id))
        let payRules = Dictionary(data.rules.filter { $0.direction == .income }.map { ($0.id, $0) }) { a, _ in a }
        let recorded = data.transactions.filter { t in
            t.accountID == account && t.date <= today && t.amount >= BudgetEngine.smallestPay && !t.isTransfer
                && t.ruleID.map { payRules[$0] != nil } == true
        }.map { t in
            (day: t.fulfills ?? t.date, pay: Pay(name: t.ruleID.flatMap { payRules[$0]?.name } ?? t.payee, amount: t.amount,
                                                 isRecorded: true, landed: t.date))
        }
        // Due today, or already in a balance set before the pay was imported.
        let due = (p.items.filter { $0.date == today } + p.inBalance.filter { $0.date <= today }).filter { it in
            it.accountID == account && it.amount >= BudgetEngine.smallestPay && !it.isTransfer
                && it.categoryID.map(income.contains) == true
        }.map { it in (day: it.nominal, pay: Pay(name: it.name, amount: it.amount, isRecorded: false, landed: it.date)) }
        // An unrecorded pay leaves the forecast after the matching window, so older paydays are left alone too.
        let since = today.adding(days: -ProjectionEngine.matchWindowDays)
        let pays = (recorded + due).filter { $0.day >= since }
        guard let day = pays.map(\.day).max() else { return (nil, []) }
        return (day, pays.filter { $0.day == day }.map(\.pay))
    }

    // MARK: Words

    /// "In: $2,450 from Acme Payroll, today." or "In: about $2,450 from Acme Payroll. It isn't in your transactions yet."
    public var inLine: String {
        let list = PaydayCheckIn.list(pays.map { p in
            "\(p.isRecorded ? "" : "about ")\(Money.format(p.amount, decimals: false)) from \(p.name)"
        })
        let missing = pays.filter { !$0.isRecorded }
        if missing.isEmpty, let landed = pays.map(\.landed).max() {
            return "In: \(list), \(PaydayCheckIn.when(landed, today: today))."
        }
        if missing.count == pays.count {
            return "In: \(list). \(pays.count == 1 ? "It isn't" : "They aren't") in your transactions yet."
        }
        let names = PaydayCheckIn.list(missing.map(\.name))
        return "In: \(list). The pay from \(names) \(missing.count == 1 ? "isn't" : "aren't") in your transactions yet."
    }

    /// "Out before your next pay on Fri Dec 28: $1,310. Rent $1,100, Hydro $130 and 2 more."
    public var outLine: String {
        let until = nextPay.map { " on \($0.day.short)" } ?? ""
        guard !goingOut.isEmpty else { return "Nothing is due before your next pay\(until)." }
        let total = goingOut.reduce(0) { $0 + $1.amount }
        let named = goingOut.prefix(2).map { "\($0.name) \(Money.format($0.amount, decimals: false))" }
        let more = goingOut.count > 2 ? " and \(goingOut.count - 2) more" : ""
        let list = named.count == 2 && more.isEmpty ? named.joined(separator: " and ") : named.joined(separator: ", ") + more
        return "Out before your next pay\(until): \(Money.format(total, decimals: false)). \(list)."
    }

    public var savingsLine: String? { toSavings > 0 ? "Going to savings: \(Money.format(toSavings, decimals: false))." : nil }

    public var spendingLine: String? {
        forSpending.flatMap { $0 <= 0 ? nil : $0 }.map { "For day-to-day spending: \(Money.format($0, decimals: false))." }
    }

    public var question: String { "\(Money.format(extra, decimals: false)) is extra. Where should it go?" }

    public var because: String {
        let base = "That's what \(account.name) won't need for bills or everyday spending"
        return keep > 0 ? "\(base), on top of the \(Money.format(keep, decimals: false)) you keep there." : "\(base)."
    }

    public func moveTitle(_ to: Account) -> String { "Move to \(to.name)" }
    public var leaveTitle: String { "Leave it in \(account.name)" }
    public func movedBanner(_ to: Account) -> String {
        let day = moveDay(to)
        let when = day == today ? "today" : "on \(day.short)"
        return "Planned: \(Money.format(extra, decimals: false)) to \(to.name) \(when). Make the same transfer at your bank."
    }

    /// The day the move goes on the schedule: today, or the day after either account's balance was last set, since
    /// a balance already counts everything up to its date.
    public func moveDay(_ to: Account) -> Day {
        max(today, account.balanceDate.adding(days: 1), to.balanceDate.adding(days: 1))
    }
    public var leftBanner: String { "The \(Money.format(extra, decimals: false)) stays in \(account.name)." }

    static func list(_ parts: [String]) -> String {
        parts.count < 2 ? parts.joined() : parts.dropLast().joined(separator: ", ") + " and " + parts.last!
    }

    static func when(_ d: Day, today: Day) -> String {
        switch d.days(until: today) {
        case 0: "today"
        case 1: "yesterday"
        default: "on \(d.short)"
        }
    }
}

extension AppData {
    /// The account pay lands in and day-to-day money comes from: the retirement plan's, or else the first chequing.
    public var everydayAccount: Account? {
        retirement.flatMap { everydayAccount($0) } ?? accounts.first { $0.kind == .chequing }
    }

    /// Where money the everyday account can spare can go: savings accounts, then investments outside a TFSA or RRSP;
    /// within each, the one the account already sends money to on a schedule first, then by name.
    public func extraChoices(from account: UUID) -> [Account] {
        let sent = Set(rules.filter { $0.isActive && $0.accountID == account }.compactMap(\.toAccountID))
        return accounts.filter { ($0.kind == .savings || $0.kind == .investment) && $0.registration == nil && $0.id != account }
            .sorted { a, b in
                let rank = { (x: Account) in (x.kind == .savings ? 0 : 1, sent.contains(x.id) ? 0 : 1) }
                return rank(a) != rank(b) ? rank(a) < rank(b) : a.name < b.name
            }
    }

    /// Plans moving what's extra as a one-time transfer on the schedule, on `day`. Returns the new item's id.
    @discardableResult
    public mutating func planExtraMove(_ amount: Cents, from: UUID, to: UUID, on day: Day) -> UUID {
        let name = "Extra to \(account(to)?.name ?? "savings")"
        let rule = RecurringRule(name: name, direction: .transfer, amount: .fixed(amount),
                                 schedule: Schedule(.once(day), start: day), accountID: from, toAccountID: to)
        rules.append(rule)
        return rule.id
    }
}
