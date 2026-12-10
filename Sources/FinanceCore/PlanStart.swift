import Foundation

// Starting a retirement plan, and clearing it to start over.

extension AppData {
    /// Starts a plan from what's already here: "Start My Plan". Work ends the day before the birthday you stop at, and
    /// money moves between accounts by a few as-needed transfers (see `suggestTransfers`), which you can change like
    /// any other. Fixed transfers you set up yourself stay.
    public mutating func startPlan(_ plan: RetirementPlan, today: Day) {
        retirement = plan
        // Your main job ends then, unless it has a last day already.
        if payrollRule != nil, lastDayOfWork == nil, plan.birthday(plan.retireAge) > today {
            setLastDayOfWork(plan.lastDay(before: plan.retireAge))
        }
        // So does pay that's only a deposit from your statements, with no job behind it.
        endTakeHomePay(before: plan.retireAge, plan: plan, today: today)
        makeRetirementAutomatic(today: today)
        makeOneForecast(today: today)
        // There was no plan before this one, so there's nothing to say has changed.
        retirement?.oneForecastNotes = nil
        retirement?.moves?.scheduled = true
        suggestTransfers(today: today)
    }

    /// Clears the plan, and the transfers the app made for it: "Start over". Any as-needed transfer goes, as only a
    /// plan's forecast works out what one moves. Fixed transfers you set up yourself stay.
    public mutating func clearPlan() {
        startPlayOver()
        retirement = nil
    }
}
