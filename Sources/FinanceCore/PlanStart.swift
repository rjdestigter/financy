import Foundation

// Starting a retirement plan, and clearing it to start over.

extension AppData {
    /// Starts a plan from what's already here: "Start My Plan". Work ends the day before the birthday you stop at, and
    /// money moves between accounts by a few as-needed transfers (see `suggestTransfers`), which you can change like
    /// any other. Fixed transfers you set up yourself stay.
    public mutating func startPlan(_ plan: RetirementPlan, today: Day) {
        retirement = plan
        // Your main job ends then, unless it has a last day already.
        if let pay = payrollRule, plan.birthday(plan.retireAge) > today {
            if case .on = pay.schedule.end {} else { setLastDayOfWork(plan.lastDay(before: plan.retireAge)) }
        }
        // So does pay that's only a deposit from your statements, with no job behind it.
        endTakeHomePay(before: plan.retireAge, plan: plan, today: today)
        // And saving with no end date.
        if let stop = resolvedRetirement?.retireDay, stop > today {
            for i in rules.indices where isOpenEndedSaving(rules[i]) && rules[i].schedule.start < stop {
                rules[i].schedule.end = .on(stop.adding(days: -1))
            }
        }
        completePlan(today: today)
        suggestTransfers(today: today)
    }

    /// Fills in what every plan has, where it's missing: a comfortable amount of about two months of what you spend
    /// now, with extra going to your first savings account, and the exact day a home's sold. Does nothing to a plan
    /// that's complete.
    mutating func completePlan(today: Day) {
        guard let plan = resolvedRetirement else { return }
        if plan.moves == nil {
            let everyday = everydayAccount(plan)?.id
            let savings = accounts.first { $0.kind == .savings && $0.registration == nil && $0.id != everyday }
            let monthly = Cents((Double(openEndedSpending(plan, today: today)) / 5_000).rounded()) * 5_000
            retirement?.moves = AutoMoves(cushion: max(200_000, monthly * 2 / 100_000 * 100_000),
                                          extraInto: savings?.id)
        }
        if let hs = plan.homeSale, hs.date == nil { retirement?.homeSale?.date = plan.birthday(hs.age) }
        retirement?.oneForecast = true
        retirement?.moves?.scheduled = true
    }

    /// Saving that repeats and has no end date: a transfer into or out of savings, or money other than pay that lands
    /// straight in an RRSP or TFSA.
    private func isOpenEndedSaving(_ r: RecurringRule) -> Bool {
        guard r.isActive, r.schedule.end == .never, r.schedule.repeats else { return false }
        switch r.direction {
        case .expense: return false
        case .income: return account(r.accountID)?.registration != nil && !jobRuleIDs.contains(r.id)
        case .transfer: return [account(r.accountID), account(r.toAccountID)].contains { $0?.kind == .savings || $0?.kind == .investment }
        }
    }

    /// What your repeating expenses with no end date come to a month over the next year. Ones that stop when the home's
    /// sold, or only start once you've stopped working, aren't counted.
    func openEndedSpending(_ plan: RetirementPlan, today: Day) -> Cents {
        let cal = BusinessCalendar(years: (today.year - 1)...(today.year + 2), settings: settings)
        let through = today.adding(months: 12).adding(days: -1), stop = max(plan.retireDay, today)
        var total: Cents = 0
        for r in rules where r.isActive && r.direction == .expense && r.schedule.end == .never && r.schedule.repeats
            && r.schedule.start < stop && plan.homeSale?.stops.contains(r.id) != true {
            let received = r.amountFromBills ? r.billsByPayment(calendar: cal) : [:]
            for o in r.schedule.occurrences(from: today, through: through, calendar: cal) {
                total += r.expectedPayment(on: o.nominal, received: received).amount
            }
        }
        return total / 12
    }

    /// Clears the plan, and the transfers the app made for it: "Start over". Any as-needed transfer goes, as only a
    /// plan's forecast works out what one moves. Fixed transfers you set up yourself stay.
    /// It has no Undo, so payments matched to those transfers keep their ties.
    public mutating func clearPlan() {
        let made = Set(rules.filter { isAppMadeTransfer($0) }.map(\.id))
        rules.removeAll { made.contains($0.id) }
        retirement = nil
    }
}
