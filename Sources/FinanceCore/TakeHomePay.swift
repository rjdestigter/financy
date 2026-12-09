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

    /// Ends take-home pay that has no end date the day before your birthday at the age you stop working, which can be
    /// today. Jobs have their own last day; this is for pay that's only a deposit. Pay you've said runs for life is
    /// left as it is. The names of what it ended come back.
    @discardableResult
    public mutating func endTakeHomePay(before age: Int, plan: RetirementPlan, today: Day) -> [String] {
        let day = plan.lastDay(before: age)
        guard day >= today else { return [] }
        var ended: [String] = []
        for i in rules.indices where rules[i].isActive && rules[i].schedule.end == .never && rules[i].runsForLife != true
            && isTakeHomePay(rules[i]) {
            switch rules[i].schedule.recurrence {
            case .once, .dates: continue
            default: break
            }
            rules[i].schedule.end = .on(day)
            ended.append(rules[i].name)
        }
        return ended
    }

    /// Income with no end date and no job behind it, largest first: in one forecast it's paid for the rest of the
    /// plan. A job with no last day has its own notice, and money going into a registered account is saving.
    public func openEndedIncome(_ plan: RetirementPlan, today: Day) -> [RecurringRule] {
        let jobs = jobRuleIDs
        return rules.filter { r in
            guard r.isActive, r.direction == .income, r.schedule.end == .never, r.runsForLife != true, !jobs.contains(r.id),
                  account(r.accountID)?.registration == nil else { return false }
            switch r.schedule.recurrence {
            case .once, .dates: return false
            default: return true
            }
        }
        .sorted { $0.amount.amount(on: today) * Cents($0.schedule.recurrence.perYear ?? 12) > $1.amount.amount(on: today) * Cents($1.schedule.recurrence.perYear ?? 12) }
    }
}
