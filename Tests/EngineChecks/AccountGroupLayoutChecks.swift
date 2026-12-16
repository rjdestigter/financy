import Foundation
import FinanceCore

/// The sidebar's account groups in the person's own order, folded or open, kept on this Mac (issue #488).
struct AccountGroupLayoutChecks {
    typealias G = AccountGroup
    let all = Set(G.allCases)

    /// Dropping a heading on another takes its place: after it moving down, before it moving up.
    func dropTakesTheTargetsPlace() {
        let down = AccountGroupLayout.usual.moving(.cash, to: .cards)
        expect(down.order == [.investments, .assets, .cards, .cash, .loans], "Cash dropped on Credit cards: \(down.order)")
        let up = AccountGroupLayout.usual.moving(.loans, to: .investments)
        expect(up.order == [.cash, .loans, .investments, .assets, .cards], "Loans dropped on Investments: \(up.order)")
        expect(AccountGroupLayout.usual.moving(.cash, to: .cash) == .usual, "dropped on itself: unchanged")
    }

    /// Move up and Move down step over the empty groups the sidebar hides, and do nothing at the ends.
    func moveUpAndDownStepOverHiddenGroups() {
        let shown: Set<G> = [.cash, .cards, .loans]
        let l = AccountGroupLayout.usual.moving(.cards, by: -1, shown: shown)
        expect(l.order == [.cards, .cash, .investments, .assets, .loans], "Credit cards up past hidden groups: \(l.order)")
        let d = AccountGroupLayout.usual.moving(.cash, by: 1, shown: shown)
        expect(d.order == [.investments, .assets, .cards, .cash, .loans], "Cash down past hidden groups: \(d.order)")
        expect(AccountGroupLayout.usual.neighbour(of: .cash, by: -1, shown: shown) == nil, "top: no Move up")
        expect(AccountGroupLayout.usual.neighbour(of: .loans, by: 1, shown: shown) == nil, "bottom: no Move down")
        expect(AccountGroupLayout.usual.moving(.loans, by: 1, shown: shown) == .usual, "Move down at the bottom: unchanged")
    }

    /// Folding hides only a group's rows; it's kept by name, survives a move, and unfolds again.
    func foldIsKeptThroughMoves() {
        let f = AccountGroupLayout.usual.togglingFold(.investments)
        expect(f.isFolded(.investments) && !f.isFolded(.cash), "Investments folded, Cash open")
        expect(f.moving(.investments, by: 1, shown: all).isFolded(.investments), "still folded after Move down")
        expect(f.togglingFold(.investments) == .usual, "folding twice is the usual layout")
        expect(!f.isUsual && AccountGroupLayout.usual.isUsual, "a fold isn't the usual layout; Reset brings it back")
    }

    /// What's saved reads back the same, so the order and folds stay after quitting.
    func savedReadsBackTheSame() {
        let l = AccountGroupLayout.usual.moving(.loans, to: .cash).togglingFold(.assets).togglingFold(.loans)
        let back = AccountGroupLayout(saved: l.savedOrder, folded: l.savedFolded)
        expect(back == l, "read back: \(back.order) \(back.savedFolded)")
        expect(l.savedFolded == ["loans", "assets"], "folded saved in order: \(l.savedFolded)")
    }

    /// Old or damaged saved strings still give every group exactly once; a missing one goes back near its usual place.
    func savedStringsAreForgiven() {
        let l = AccountGroupLayout(saved: ["loans", "nonsense", "cash", "loans"], folded: ["gone", "cash"])
        expect(l.order == [.loans, .cash, .investments, .assets, .cards], "repaired order: \(l.order)")
        expect(l.folded == [.cash], "unknown fold dropped: \(l.folded)")
        expect(AccountGroupLayout(saved: [], folded: []) == .usual, "nothing saved: the usual layout")
        var rng = SettlementChecks.SplitMix64(state: 488)
        for _ in 0..<200 {
            let names = (0..<Int.random(in: 0...8, using: &rng)).map { _ in
                (G.allCases.map(\.rawValue) + ["x"]).randomElement(using: &rng)!
            }
            let o = AccountGroupLayout(saved: names, folded: []).order
            expect(o.count == G.allCases.count && Set(o) == all, "every group once from \(names): \(o)")
        }
    }

    /// A dragged heading carries its own kind of name: a screen's name, even one a group shares, is no group.
    func dragIDIsNoScreenName() {
        for g in G.allCases { expect(G(dragID: g.dragID) == g, "\(g) reads back from its drag") }
        expect(G(dragID: "investments") == nil, "the Investments screen dropped on a heading isn't the group")
        expect(G(dragID: "accountGroup:nonsense") == nil, "an unknown group is refused")
    }

    /// Settings › Accounts lists the groups in the sidebar's order, each group's accounts in their own order.
    func accountListFollowsGroupOrder() {
        let data = Demo.make(today: Day(2026, 12, 7))
        let layout = AccountGroupLayout.usual.moving(.loans, to: .cash)
        let listed = data.accounts(inGroupOrder: layout.order)
        expect(listed.map(\.id) == layout.order.flatMap { data.accounts(in: $0) }.map(\.id), "group by group, in the sidebar's order")
        expect(listed.first.map { AccountGroup($0.kind) } == .loans, "loans first: \(listed.first?.name ?? "none")")
        expect(Set(listed.map(\.id)) == Set(data.accounts.map(\.id)) && listed.count == data.accounts.count, "every account once")
        expect(data.accounts(inGroupOrder: AccountGroup.allCases).map(\.id) == data.accountsInGroupOrder.map(\.id), "usual order unchanged")
    }

    /// Any run of moves keeps every group exactly once and leaves the folds alone.
    func movesKeepEveryGroupOnce() {
        var rng = SettlementChecks.SplitMix64(state: 488)
        var l = AccountGroupLayout.usual.togglingFold(.cards)
        for _ in 0..<500 {
            let g = G.allCases.randomElement(using: &rng)!
            let shown = Set(G.allCases.filter { _ in Bool.random(using: &rng) })
            l = Bool.random(using: &rng) ? l.moving(g, to: G.allCases.randomElement(using: &rng)!)
                : l.moving(g, by: Bool.random(using: &rng) ? 1 : -1, shown: shown)
            expect(l.order.count == G.allCases.count && Set(l.order) == all, "every group once: \(l.order)")
            expect(l.folded == [.cards], "folds unchanged by moves")
        }
    }
}

extension AccountGroupLayoutChecks: CheckList {
    static var checks: [Check] {
        [
            ("dropTakesTheTargetsPlace", { AccountGroupLayoutChecks().dropTakesTheTargetsPlace() }),
            ("moveUpAndDownStepOverHiddenGroups", { AccountGroupLayoutChecks().moveUpAndDownStepOverHiddenGroups() }),
            ("foldIsKeptThroughMoves", { AccountGroupLayoutChecks().foldIsKeptThroughMoves() }),
            ("savedReadsBackTheSame", { AccountGroupLayoutChecks().savedReadsBackTheSame() }),
            ("savedStringsAreForgiven", { AccountGroupLayoutChecks().savedStringsAreForgiven() }),
            ("dragIDIsNoScreenName", { AccountGroupLayoutChecks().dragIDIsNoScreenName() }),
            ("accountListFollowsGroupOrder", { AccountGroupLayoutChecks().accountListFollowsGroupOrder() }),
            ("movesKeepEveryGroupOnce", { AccountGroupLayoutChecks().movesKeepEveryGroupOnce() }),
        ]
    }
}
