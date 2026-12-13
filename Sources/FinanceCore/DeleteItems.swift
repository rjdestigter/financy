import Foundation

extension AppData {
    /// Deletes scheduled items. The transactions matched to them stay, with their amounts, dates and categories, but
    /// lose the link (`ruleID` and `fulfills`), so they're open again: offered as a regular item, free for another
    /// item to match (#145). Pausing or ending an item isn't deleting it, and keeps its links.
    public mutating func deleteRules(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        rules.removeAll { ids.contains($0.id) }
        for i in transactions.indices where transactions[i].ruleID.map(ids.contains) ?? false {
            transactions[i].ruleID = nil
            transactions[i].fulfills = nil
        }
    }
}
