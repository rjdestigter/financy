import Foundation
import FinanceCore

/// Finding a category the Budget shows somewhere else (#388): "Add a category" offers the ones with no row of their
/// own and says where each is, and a day-to-day row names the categories inside it that show in another section.
/// On the made-up demo household, with Home › Insurance paid $230.00 a month to a made-up insurer.
struct BudgetPlacesChecks {
    let today = Day(2026, 12, 11)
    var month: Day { today.firstOfMonth }

    func budget(_ d: AppData, _ m: Day? = nil) -> BudgetMonth {
        BudgetEngine.month(d, projection: ProjectionEngine.project(d, today: today, months: 3), month: m ?? month)
    }
    func pots(_ d: AppData, _ m: Day? = nil) -> Set<UUID> {
        Set(BudgetEngine.pots(d, projection: ProjectionEngine.project(d, today: today, months: 3), month: m ?? month).map(\.id))
    }
    func id(_ d: AppData, _ name: String) -> UUID { d.categories.first { $0.name == name }!.id }

    /// The demo, with Insurance inside Home paid $230.00 on the 20th of each month from chequing.
    func household() -> (data: AppData, home: UUID, insurance: UUID) {
        var d = Demo.make(today: today)
        let home = id(d, "Home")
        let insurance = d.addCategory(name: "Insurance", under: home)!
        let chequing = d.accounts.first { $0.kind == .chequing }!.id
        d.rules.append(RecurringRule(name: "Prairie Mutual", direction: .expense, amount: .fixed(23_000),
                                     schedule: Schedule(.monthly(.day(20)), start: Day(2026, 1, 20)), accountID: chequing,
                                     categoryID: insurance))
        return (d, home, insurance)
    }

    /// Home is day to day with a plan; its Insurance is under Bills and fixed. Home's row names it there, and the add
    /// list offers it with that place, what sets its plan, and no plan field.
    func fixedChildIsNamed() {
        let (d, home, insurance) = household()
        let b = budget(d)
        guard let row = b.inBudget.first(where: { $0.id == home }) else { return expect(false, "Home has a row") }
        expect(b.allNodes.first { $0.id == insurance }?.kind == .fixed, "Insurance is fixed")
        expect(b.shownElsewhere(in: row).map(\.id) == [insurance], "\(b.shownElsewhere(in: row).map(\.category.name))")
        expect(b.elsewhereLine(for: row) == "Insurance is under Bills and fixed.", b.elsewhereLine(for: row) ?? "no line")
        let choice = b.addChoices(d, pots: pots(d)).first { $0.id == insurance }
        expect(choice?.place == .elsewhere(.fixed) && choice?.takesPlan == false && choice?.path == "Home › Insurance",
               "\(String(describing: choice))")
        expect(choice?.note == "Insurance is under Bills and fixed. Its monthly payment to Prairie Mutual sets its plan.",
               choice?.note ?? "not offered")
    }

    /// A day-to-day category sharing its parent's plan (Household supplies, taken out of the budget) is offered with a
    /// plan field, and isn't named by the row's line.
    func sharingOneTakesAPlan() {
        var (d, home, _) = household()
        let supplies = id(d, "Household supplies")
        d.removeFromBudget(supplies, from: month)
        let b = budget(d)
        expect(BudgetPlace.of(supplies, in: b) == .shares("Home"), "\(BudgetPlace.of(supplies, in: b))")
        let choice = b.addChoices(d, pots: pots(d)).first { $0.id == supplies }
        expect(choice?.takesPlan == true, "\(String(describing: choice))")
        let row = b.inBudget.first { $0.id == home }!
        expect(!b.shownElsewhere(in: row).contains { $0.id == supplies }, "it's on Home's row already")
    }

    /// What sets a fixed category's plan, by what the Budget plans it at: its own $280 plan when that's more than the
    /// $230 payment, and the plan when there's no payment to name.
    func fixedNoteSaysWhatSetsThePlan() {
        var (d, _, insurance) = household()
        let i = d.categories.firstIndex { $0.id == insurance }!
        d.categories[i].monthlyBudget = 28_000
        expect(note(d, insurance) == "Insurance is under Bills and fixed, planned at $280, its own plan, which covers its monthly payment to Prairie Mutual.",
               note(d, insurance) ?? "not offered")
        d.rules.removeAll { $0.categoryID == insurance }
        d.categories[i].budgetKind = .fixed
        expect(note(d, insurance) == "Insurance is under Bills and fixed, planned at $280.", note(d, insurance) ?? "not offered")
    }

    func note(_ d: AppData, _ c: UUID) -> String? { budget(d).addChoices(d, pots: pots(d)).first { $0.id == c }?.note }

    /// Invariant, this month and a past one: every category that holds money and has no row of its own on the Budget
    /// is named by a row's line or offered by the add list. A heading with nothing of its own is left out: the ones
    /// inside it are listed themselves.
    func noneDisappears() {
        let (d, _, _) = household()
        for m in [month, month.adding(months: -1)] {
            let b = budget(d, m), pots = pots(d, m)
            let rows = Set(b.inBudget.map(\.id)), out = Set(b.notInBudget.categories.map(\.id))
            let named = Set(b.inBudget.flatMap { b.shownElsewhere(in: $0).map(\.id) })
            let offered = Set(b.addChoices(d, pots: pots).map(\.id))
            let lost = b.allNodes.filter { n in
                !n.category.isArchived && (n.children.isEmpty || n.hasOwnActivity)
                    && !rows.contains(n.id) && !out.contains(n.id) && !pots.contains(n.id)
                    && !named.contains(n.id) && !offered.contains(n.id)
            }
            expect(lost.isEmpty, "\(m): \(lost.map(\.category.name))")
        }
    }
}

extension BudgetPlacesChecks: CheckList {
    static var checks: [Check] {
        [
            ("fixedChildIsNamed", { BudgetPlacesChecks().fixedChildIsNamed() }),
            ("sharingOneTakesAPlan", { BudgetPlacesChecks().sharingOneTakesAPlan() }),
            ("fixedNoteSaysWhatSetsThePlan", { BudgetPlacesChecks().fixedNoteSaysWhatSetsThePlan() }),
            ("noneDisappears", { BudgetPlacesChecks().noneDisappears() }),
        ]
    }
}
