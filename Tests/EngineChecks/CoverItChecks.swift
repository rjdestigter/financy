import Foundation
import FinanceCore

/// The Budget's Cover it (`BudgetMonth.coverSources`, `BudgetEnvelope.takesCovering`): only plans covering can change
/// are covered or covered from. On 7 Dec 2026 the demo's Gifts & donations is over its plan.
struct CoverItChecks {
    let today = Day(2026, 12, 7)
    var dec: Day { Day(2026, 12, 1) }

    func budget(_ d: AppData) -> BudgetMonth {
        BudgetEngine.month(d, projection: ProjectionEngine.project(d, today: today, months: 2), month: dec)
    }
    func envelope(_ d: AppData, _ name: String) -> BudgetEnvelope? {
        budget(d).envelopes.first { $0.node.category.name == name }
    }
    /// The demo with Utilities shown under Day to day, its plan still its bills, and a $50 charge on top of them.
    func utilitiesDayToDay() -> AppData {
        var d = Demo.make(today: today)
        let utilities = d.categoryID(fromText: "Utilities")!
        d.categories[d.categories.firstIndex { $0.id == utilities }!].budgetKind = .dayToDay
        let chequing = d.accounts.first { $0.name == "Everyday Chequing" }!.id
        d.transactions.append(Transaction(accountID: chequing, date: Day(2026, 12, 4), payee: "Water heater rental", amount: -5_000,
                                          categoryID: utilities))
        return d
    }

    /// Utilities, planned by its bills and $50 over, isn't offered Cover it (covering wouldn't change its plan), nor as
    /// somewhere to cover Gifts from; Takeout is both.
    func billsPlanIsLeftOut() {
        let d = utilitiesDayToDay()
        let b = budget(d)
        guard let gifts = envelope(d, "Gifts & donations"), let utilities = envelope(d, "Utilities"),
              let takeout = envelope(d, "Takeout") else { return expect(false, "demo envelopes missing") }
        expect(gifts.left < 0, "Gifts is over: \(gifts.left)")
        expect(utilities.node.auto == .bills && utilities.left == -5_000, "Utilities is planned by its bills, $50 over: \(utilities.left)")
        expect(!utilities.takesCovering && takeout.takesCovering, "only Takeout takes covering")
        let sources = b.coverSources(for: gifts).map(\.node.category.name)
        expect(!sources.contains("Utilities") && sources.contains("Takeout"), "sources: \(sources)")
        expect(b.coverSources(for: utilities).allSatisfy(\.takesCovering), "sources take covering")
    }

    /// Review of #360: Utilities planned by its bills, with Telus's $243.50 paid at $200, has $43.50 left, and still
    /// isn't somewhere to cover Gifts from: its plan wouldn't give the money up.
    func billsPlanWithRoomIsNoSource() {
        var d = Demo.make(today: today)
        let utilities = d.categoryID(fromText: "Utilities")!
        d.categories[d.categories.firstIndex { $0.id == utilities }!].budgetKind = .dayToDay
        guard let telus = d.rules.first(where: { $0.name == "Telus" }) else { return expect(false, "no Telus in the demo") }
        d.transactions.append(Transaction(accountID: telus.accountID, date: Day(2026, 12, 6), payee: "Telus", amount: -20_000,
                                          categoryID: telus.categoryID, ruleID: telus.id, fulfills: Day(2026, 12, 8)))
        guard let gifts = envelope(d, "Gifts & donations"), let u = envelope(d, "Utilities") else { return expect(false, "no envelopes") }
        expect(u.node.auto == .bills && u.left == 4_350, "Utilities has room: \(u.left)")
        let sources = budget(d).coverSources(for: gifts).map(\.node.category.name)
        expect(!sources.contains("Utilities") && sources.contains("Takeout"), "sources: \(sources)")
    }

    /// Covering Gifts from each source offered moves the amount: Gifts' left rises by it, the source's falls by it,
    /// and what's left this month doesn't move.
    func everySourceMovesTheMoney() {
        let d = utilitiesDayToDay()
        let b = budget(d)
        guard let gifts = envelope(d, "Gifts & donations") else { return expect(false, "no Gifts") }
        let sources = b.coverSources(for: gifts)
        expect(!sources.isEmpty, "Gifts has somewhere to cover from")
        for s in sources {
            let amount = b.coverAmount(gifts, from: .category(s.id))
            var after = d
            after.cover(gifts.id, amount: amount, in: dec, from: .category(s.id))
            let name = s.node.category.name
            let g = envelope(after, "Gifts & donations")?.left, o = envelope(after, name)?.left
            expect(amount > 0 && g == gifts.left + amount && o == s.left - amount,
                   "\(name): \(amount) moved, Gifts \(g ?? 0), \(name) \(o ?? 0)")
            expect(budget(after).left == b.left, "\(name): the month's left moved")
        }
    }
}

extension CoverItChecks: CheckList {
    static var checks: [Check] {
        [
            ("billsPlanIsLeftOut", { CoverItChecks().billsPlanIsLeftOut() }),
            ("everySourceMovesTheMoney", { CoverItChecks().everySourceMovesTheMoney() }),
            ("billsPlanWithRoomIsNoSource", { CoverItChecks().billsPlanWithRoomIsNoSource() }),
        ]
    }
}
