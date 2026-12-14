import Foundation
import FinanceCore

/// The Budget as one list with sections (#384): Bills and fixed lists categories, each with what's paid and what's to
/// come, and Set aside lists every category in it, an empty one too. On the made-up demo household, with
/// Home › Insurance paid $230.00 on the 20th of each month to a made-up insurer (`BudgetPlacesChecks.household`).
struct BudgetSectionsChecks {
    let places = BudgetPlacesChecks()
    var today: Day { places.today }

    func project(_ d: AppData) -> Projection { ProjectionEngine.project(d, today: today, months: 3) }
    func rows(_ d: AppData, _ m: Day? = nil) -> (budget: BudgetMonth, rows: [BudgetFixedRow]) {
        let p = project(d)
        let b = BudgetEngine.month(d, projection: p, month: m ?? today.firstOfMonth)
        return (b, BudgetEngine.fixedRows(d, projection: p, in: b))
    }

    /// Insurance has a row of its own, named with Home: nothing paid yet, $230.00 to come on Dec 20, set by its one
    /// payment. Moved to Bills and fixed by hand, it says so instead.
    func fixedRowExample() {
        var (d, _, insurance) = places.household()
        let row = rows(d).rows.first { $0.id == insurance }
        expect(row?.path == "Home › Insurance" && row?.paid == 0 && row?.toCome == 23_000 && row?.next == Day(2026, 12, 20)
               && row?.setBy == .payments(1), "\(String(describing: row))")
        d.setBudgetKind(insurance, .fixed)
        expect(rows(d).rows.first { $0.id == insurance }?.setBy == .movedByYou)
        // A heading you move, with nothing of its own, keeps a row, so it can be moved back.
        let pets = d.addCategory(name: "Pets", under: nil)!
        _ = d.addCategory(name: "Vet", under: pets)
        d.setBudgetKind(pets, .fixed)
        let heading = rows(d).rows.first { $0.id == pets }
        expect(heading?.setBy == .movedByYou && heading?.paid == 0 && heading?.toCome == 0, "\(String(describing: heading))")
    }

    /// Invariant, this month and the five before: the rows' paid adds up to what the strip says is paid, paid and to
    /// come to its Bills and fixed figure, and every fixed category with money of its own has a row.
    func fixedRowsAddUp() {
        let (d, _, _) = places.household()
        for k in 0..<6 {
            let m = today.firstOfMonth.adding(months: -k)
            let (b, rows) = rows(d, m)
            let paid = rows.reduce(0) { $0 + $1.paid }, counted = rows.reduce(0) { $0 + $1.paid + $1.toCome }
            expect(paid == b.fixedPaid && counted == b.fixed, "\(m): \(paid) and \(counted), not \(b.fixedPaid) and \(b.fixed)")
            let missing = b.allNodes.filter { $0.kind == .fixed && $0.hasOwnActivity && !rows.map(\.id).contains($0.id) }
            expect(missing.isEmpty, "\(m): \(missing.map(\.category.name))")
        }
    }

    /// A set-aside category with no plan and nothing spent still has a pot, at $0, so it shows to be planned. A heading
    /// with nothing of its own doesn't: the categories inside it show for themselves.
    func emptyPotGetsRow() {
        var (d, _, _) = places.household()
        let gifts = d.addCategory(name: "Holiday gifts", under: nil)!
        d.setBudgetKind(gifts, .setAside)
        let trips = d.addCategory(name: "Trips", under: nil)!
        d.setBudgetKind(trips, .setAside)
        _ = d.addCategory(name: "Flights", under: trips)
        let pots = BudgetEngine.pots(d, projection: project(d), month: today.firstOfMonth)
        let pot = pots.first { $0.id == gifts }
        expect(pot?.balance == 0 && pot?.monthly == 0 && pot?.target == nil, "\(String(describing: pot))")
        expect(!pots.contains { $0.id == trips }, "a heading with nothing isn't a pot")
    }
}

extension BudgetSectionsChecks: CheckList {
    static var checks: [Check] {
        [
            ("fixedRowExample", { BudgetSectionsChecks().fixedRowExample() }),
            ("fixedRowsAddUp", { BudgetSectionsChecks().fixedRowsAddUp() }),
            ("emptyPotGetsRow", { BudgetSectionsChecks().emptyPotGetsRow() }),
        ]
    }
}
