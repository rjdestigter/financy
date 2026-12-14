import Foundation
import FinanceCore

/// Deleting a scheduled item leaves the transactions matched to it in place, without the link, so they're offered as a
/// regular item again (#145). Made-up households only.
struct DeleteItemChecks {
    let today = Day(2026, 12, 7)

    /// Chequing with Iron Gym $60.00 monthly on the 15th and Rent $1,800.00 on the 1st, scheduled, and a statement with
    /// six months of each and of Cableco Internet $80.00, which isn't scheduled.
    func household() -> (data: AppData, gym: UUID, rent: UUID) {
        var d = Seed.blank(today: today)
        let chequing = d.accounts[0].id
        let gym = RecurringRule(name: "Iron Gym", direction: .expense, amount: .fixed(6_000),
                                schedule: Schedule(.monthly(.day(15)), start: Day(2026, 1, 15)), accountID: chequing,
                                categoryID: d.categoryID(named: "Health & wellness"), matchText: ["iron gym"])
        let rent = RecurringRule(name: "Rent", direction: .expense, amount: .fixed(180_000),
                                 schedule: Schedule(.monthly(.day(1)), start: Day(2026, 1, 1)), accountID: chequing,
                                 categoryID: d.categoryID(named: "Rent"), matchText: ["maple property"])
        d.rules = [gym, rent]
        func row(_ day: Day, _ text: String, _ amount: Cents) -> ParsedRow {
            var r = ParsedRow(accountText: "", date: day, description: text, amount: amount)
            r.accountID = chequing
            return r
        }
        let rows = (6...11).flatMap { m in
            [row(Day(2026, m, 1), "MAPLE PROPERTY RENT", -180_000), row(Day(2026, m, 15), "IRON GYM MEMBERSHIP", -6_000),
             row(Day(2026, m, 20), "CABLECO INTERNET", -8_000)]
        }
        let out = Importer.apply(rows, fileName: "chequing.csv", to: &d, today: today)
        expect(out.record.added == 18 && out.record.matched == 12, "added \(out.record.added), matched \(out.record.matched)")
        return (d, gym.id, rent.id)
    }

    func gymRows(_ d: AppData) -> [Transaction] { d.transactions.filter { $0.payee.uppercased().hasPrefix("IRON GYM") } }
    func offered(_ d: AppData) -> [String] { RegularItems.find(in: d).map(\.name).sorted() }

    /// The issue's steps: once Iron Gym is deleted, its six payments are open again and Iron Gym Membership is offered.
    func deletingOffersItAgain() {
        var (d, gym, _) = household()
        expect(gymRows(d).count == 6 && gymRows(d).allSatisfy { $0.ruleID == gym && $0.fulfills != nil })
        expect(offered(d).map { $0.lowercased() } == ["cableco internet"], "before: \(offered(d))")

        d.deleteRules([gym])
        expect(d.rule(gym) == nil)
        expect(gymRows(d).count == 6 && gymRows(d).allSatisfy { $0.ruleID == nil && $0.fulfills == nil },
               "\(gymRows(d).map { "\($0.date) \($0.ruleID.map { "\($0)" } ?? "-")" })")
        let after = offered(d).map { $0.lowercased() }
        expect(after.count == 2 && after[0] == "cableco internet" && after[1].hasPrefix("iron gym"), "after: \(after)")
    }

    /// The payments themselves stay as they were: their dates, amounts and categories.
    func paymentsKeepTheirFigures() {
        var (d, gym, _) = household()
        let before = gymRows(d)
        expect(before.allSatisfy { $0.categoryID == d.categoryID(named: "Health & wellness") }, "matched rows take the item's category")
        d.deleteRules([gym])
        let after = gymRows(d)
        expect(after.map(\.id) == before.map(\.id) && after.map(\.date) == before.map(\.date)
               && after.map(\.amount) == before.map(\.amount) && after.map(\.categoryID) == before.map(\.categoryID))
        expect(d.transactions.count == 18)
    }

    /// Rent's matches are left alone, and so is Rent.
    func otherItemsKeepTheirMatches() {
        var (d, gym, rent) = household()
        let rentRows = d.transactions.filter { $0.ruleID == rent }
        expect(rentRows.count == 6)
        d.deleteRules([gym])
        expect(d.rule(rent) != nil && d.transactions.filter { $0.ruleID == rent } == rentRows)
        // Nothing to delete changes nothing.
        let same = d
        d.deleteRules([])
        d.deleteRules([UUID()])
        expect(d == same)
    }

    /// Pausing an item or giving it an end isn't deleting it: its payments stay linked, and aren't offered.
    func pausingOrEndingKeepsLinks() {
        for change in ["pause", "end"] {
            var (d, gym, _) = household()
            let i = d.rules.firstIndex { $0.id == gym }!
            if change == "pause" { d.rules[i].isActive = false } else { d.rules[i].schedule.end = .on(Day(2026, 11, 30)) }
            expect(gymRows(d).allSatisfy { $0.ruleID == gym && $0.fulfills != nil }, change)
            expect(offered(d).map { $0.lowercased() } == ["cableco internet"], "\(change): \(offered(d))")
        }
    }

    /// Undo puts the whole data back, links included.
    func undoBringsTheLinksBack() {
        var (d, gym, _) = household()
        let before = d
        d.deleteRules([gym])
        let undo = DataUndo(before: before, after: d)
        expect(undo.isSafe(on: d))
        d = undo.before
        expect(d.rule(gym) != nil && gymRows(d).allSatisfy { $0.ruleID == gym && $0.fulfills != nil })
        expect(offered(d).map { $0.lowercased() } == ["cableco internet"])
    }
}

extension DeleteItemChecks: CheckList {
    static var checks: [Check] {
        [
            ("deletingOffersItAgain", { DeleteItemChecks().deletingOffersItAgain() }),
            ("paymentsKeepTheirFigures", { DeleteItemChecks().paymentsKeepTheirFigures() }),
            ("otherItemsKeepTheirMatches", { DeleteItemChecks().otherItemsKeepTheirMatches() }),
            ("pausingOrEndingKeepsLinks", { DeleteItemChecks().pausingOrEndingKeepsLinks() }),
            ("undoBringsTheLinksBack", { DeleteItemChecks().undoBringsTheLinksBack() }),
        ]
    }
}
