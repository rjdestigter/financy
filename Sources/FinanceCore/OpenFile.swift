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
        migrateRetirementPlan()
        // A plan from before 0.1 gets what every plan has now. Its recurring items are left as they are.
        completePlan(today: today)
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
