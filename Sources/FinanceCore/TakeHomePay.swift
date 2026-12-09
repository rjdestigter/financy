import Foundation

// Pay that's known only as a deposit: the first-run setup finds it repeating in a bank statement and schedules it,
// and there's no job behind it on the Pay screen. What arrives is take-home, with the tax already off, and it stops
// when you stop working. The retirement plan needs to know both.

extension AppData {
    /// Words in an item's name that say it's pay.
    static let payWords: Set<String> = ["pay", "payroll", "paycheque", "paycheck", "salary", "wages", "paie", "salaire"]

    /// Whether an income item with no job behind it looks like take-home pay: it's filed under Salary, it comes
    /// weekly, every few weeks or twice a month, or its name says so. Monthly income with another name could be
    /// rent, a benefit or interest as easily, so it isn't taken for pay.
    public func isTakeHomePay(_ r: RecurringRule) -> Bool {
        guard r.direction == .income, !jobRuleIDs.contains(r.id), let into = account(r.accountID), into.kind.isCash,
              into.registration == nil else { return false }
        // Filed under Salary: the category with that role, or before a job has given one the role, the income
        // category of that name.
        if let c = categories.first(where: { $0.id == r.categoryID }), c.role == .salary || (c.isIncome && c.role == nil && c.name == "Salary") {
            return true
        }
        switch r.schedule.recurrence {
        case .weekly, .twiceMonthly: return true
        default: break
        }
        let words = ([r.name] + r.matchText).joined(separator: " ").lowercased()
            .split(whereSeparator: { !$0.isLetter }).map(String.init)
        return words.contains(where: AppData.payWords.contains)
    }

    /// The scheduled items that are take-home pay with no job behind them.
    public var takeHomePayIDs: Set<UUID> { Set(rules.filter(isTakeHomePay).map(\.id)) }

}
