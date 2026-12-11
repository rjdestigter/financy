import Foundation

extension AppData {
    /// What the app does to a data file when it opens it: bill estimates worked out again, and an older file
    /// brought up to date. True when anything about the file changed and it should be saved.
    ///
    /// Kept here rather than in the app, so anything that opens a data file (the app, the checks, the
    /// documented states in `AppStates`) sees the same thing.
    public mutating func bringUpToDate(today: Day) -> Bool {
        // Bill estimates follow the bills received (they're worked out again in case the rules changed).
        refreshBillEstimates()
        let before = retirement
        // Retirement plans from before withdrawal periods (cheap, and does nothing once done).
        migrateRetirementPlan()
        // Plans with withdrawals you scheduled become automatic ones: a spending figure, and money moved by rules.
        _ = makeRetirementAutomatic(today: today)
        // And automatic plans become one forecast: nothing replaced when you stop working, rules from today.
        _ = makeOneForecast(today: today)
        _ = makeMovesScheduled(today: today)
        // Jobs from when a bonus was taken for salary (does nothing once done).
        let paid = jobs
        for i in paid.indices { updateJob(i) { $0.takeOneTimePayOutOfSalary() } }
        var changed = retirement != before || jobs != paid
        if version < AppData.currentVersion {
            migrate()
            changed = true
        }
        return changed
    }
}
