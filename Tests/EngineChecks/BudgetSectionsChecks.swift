import Foundation
import FinanceCore

/// The Budget as one list with sections (#384): Bills and fixed lists categories, each with what's paid and what's to
/// come, and Set aside lists every category in it, an empty one too. On the made-up demo household, with
/// Home › Insurance paid $230.00 on the 20th of each month to a made-up insurer (`BudgetPlacesChecks.household`).
struct BudgetSectionsChecks {
    let places = BudgetPlacesChecks()
    var today: Day { places.today }

    func project(_ d: AppData) -> Projection { ProjectionEngine.project(d, today: today, months: 3) }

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
            ("emptyPotGetsRow", { BudgetSectionsChecks().emptyPotGetsRow() }),
        ]
    }
}
