import Foundation
import FinanceCore

/// Undo puts all the data back, so it's offered only while nothing else has changed it.
struct DataUndoChecks {
    let today = Day(2026, 12, 8)

    /// The demo with Takeout's plan raised to $320, and the way back.
    func planned() -> (undo: DataUndo, data: AppData) {
        let before = Demo.make(today: today)
        var after = before
        after.setPlan(before.categoryID(named: "Takeout")!, to: 32_000, month: today.firstOfMonth, onlyThisMonth: false)
        return (DataUndo(before: before, after: after), after)
    }

    func onlyItsOwnChange() {
        let (undo, after) = planned()
        expect(undo.isSafe(on: after), "Undo works right after its change")
        expect(undo.before != after, "Undo has a change to take back")

        func changed(_ what: String, _ change: (inout AppData) -> Void) {
            var now = after
            change(&now)
            expect(!undo.isSafe(on: now), "Undo would also take back \(what)")
        }
        let chequing = after.accounts.first { $0.kind == .chequing }!.id, coffee = after.categoryID(named: "Coffee")!
        changed("a transaction recorded since") {
            _ = Manual.record(.init(kind: .spending, accountID: chequing, amount: 8_500, date: today, payee: "Corner Hardware"), in: &$0)
        }
        changed("a balance updated since") { Manual.setBalance(chequing, to: 200_000, today: today, in: &$0) }
        changed("a category archived since") { $0.setArchived(coffee, true) }
        changed("a setting changed since") { $0.settings.lookAheadDays += 1 }
        changed("a file that couldn't be read since") { $0.imports.insert(ImportRecord(fileName: "bank.csv", problem: "Empty"), at: 0) }
        changed("another category planned since") { $0.setPlan(coffee, to: 9_000, month: today.firstOfMonth, onlyThisMonth: true) }
    }

    /// A field writing back what it already shows isn't a change.
    func sameValuesAgain() {
        let (undo, after) = planned()
        var now = after
        now.settings.lookAheadDays = after.settings.lookAheadDays
        now.accounts = after.accounts.map { $0 }
        expect(undo.isSafe(on: now), "Undo went though nothing changed")
    }
}

extension DataUndoChecks: CheckList {
    static var checks: [Check] {
        [
            ("onlyItsOwnChange", { DataUndoChecks().onlyItsOwnChange() }),
            ("sameValuesAgain", { DataUndoChecks().sameValuesAgain() }),
        ]
    }
}
