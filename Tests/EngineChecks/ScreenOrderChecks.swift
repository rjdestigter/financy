import FinanceCore
import Foundation

/// The sidebar's screens in an order of your own (`ScreenOrder.swift`): moving, hiding, ⌘ numbers and reset.
struct ScreenOrderChecks {
    /// Thirteen screens, as the Mac app lists them, Settings aside: more than the nine ⌘ numbers.
    let usual = ["overview", "cashFlow", "whereItWent", "day", "recurring", "budget", "bills", "pay", "investments",
                 "items", "mortgage", "retirement", "importRules"]

    /// Nothing saved is the usual order, the first nine numbered ⌘1 to ⌘9 and the rest none.
    func usualOrderNumbersTheFirstNine() {
        let o = ScreenOrder(usual: usual)
        expect(o.isUsual && o.shown == usual && o.menu == usual, "usual \(o.shown)")
        expect(usual.map(o.shortcut(for:)) == (1...9).map(Optional.some) + [nil, nil, nil, nil],
               "numbers \(usual.map(o.shortcut(for:)))")
        expect(o.shortcut(for: "settings") == nil, "a screen not in the list has no number")
    }

    /// Move up and Move down trade places with the next shown screen, skip a hidden one, and stop at either end.
    func moveUpAndDown() {
        var o = ScreenOrder(usual: usual)
        expect(!o.canMove("overview", by: -1) && !o.canMove("importRules", by: 1), "ends don't move past the edge")
        o.move("overview", by: -1)
        expect(o.isUsual, "a move past the top changes nothing")
        o.move("budget", by: -1)
        expect(Array(o.shown.prefix(6)) == ["overview", "cashFlow", "whereItWent", "day", "budget", "recurring"],
               "budget up \(o.shown)")
        expect(o.shortcut(for: "budget") == 5 && o.shortcut(for: "recurring") == 6, "numbers follow the order")

        o.hide("bills")
        o.move("pay", by: -1)
        expect(o.shown[5...6] == ["pay", "recurring"], "pay skips hidden bills \(o.shown)")
        expect(o.order[5...7] == ["pay", "bills", "recurring"], "hidden bills stays put \(o.order)")
        o.move("pay", by: 1)
        expect(o.order[5...7] == ["recurring", "bills", "pay"], "and back down past it \(o.order)")
    }

    /// A screen dropped on another takes its place, from above or below; dropping on itself or an unknown id does nothing.
    func dropTakesThePlace() {
        var o = ScreenOrder(usual: ["a", "b", "c", "d"])
        o.move("a", onto: "c")
        expect(o.order == ["b", "c", "a", "d"], "down \(o.order)")
        o.move("d", onto: "b")
        expect(o.order == ["d", "b", "c", "a"], "up \(o.order)")
        o.move("c", onto: "c")
        o.move("c", onto: "an account's id")
        o.move("nowhere", onto: "c")
        expect(o.order == ["d", "b", "c", "a"], "no-ops \(o.order)")
    }

    /// A hidden screen leaves the sidebar and its ⌘ number, stays in the menu after the shown ones, and the last
    /// shown screen can't be hidden.
    func hideKeepsItInTheMenu() {
        var o = ScreenOrder(usual: usual)
        o.hide("cashFlow")
        expect(!o.shown.contains("cashFlow") && o.menu.last == "cashFlow", "menu \(o.menu)")
        expect(o.shortcut(for: "cashFlow") == nil && o.shortcut(for: "whereItWent") == 2, "numbers close the gap")
        expect(o.shortcut(for: "items") == 9, "the tenth screen moves up to ⌘9")
        expect(o.menu.count == usual.count, "nothing lost")
        o.show("cashFlow")
        expect(o.isUsual, "shown again in its place \(o.order)")

        var two = ScreenOrder(usual: ["a", "b"])
        two.hide("a")
        expect(!two.canHide("b"), "the last shown screen stays")
        two.hide("b")
        expect(two.shown == ["b"], "still one shown \(two.shown)")
        expect(ScreenOrder(usual: ["a", "b"], hidden: ["a", "b"]).hidden.isEmpty, "a saved all-hidden shows them all")
    }

    /// Reset brings back the usual order and every hidden screen.
    func resetBringsEverythingBack() {
        var o = ScreenOrder(usual: usual, saved: usual.reversed(), hidden: ["items", "mortgage"])
        expect(!o.isUsual && o.shown.first == "importRules", "saved order \(o.shown)")
        o.reset()
        expect(o.isUsual && o.shown == usual, "reset \(o.shown)")
    }

    /// What was saved survives a quit: the same lists give the same order. Unknown and repeated ids are dropped, and
    /// a screen added since takes its usual place after the one it follows.
    func savedOrderIsFittedToTheApp() {
        var o = ScreenOrder(usual: usual)
        o.move("retirement", onto: "overview")
        o.hide("items")
        let again = ScreenOrder(usual: usual, saved: o.order, hidden: Array(o.hidden))
        expect(again == o, "reopened \(again.order)")

        let fitted = ScreenOrder(usual: ["a", "b", "c", "d"], saved: ["c", "gone", "a", "c"], hidden: ["gone", "d"])
        expect(fitted.order == ["c", "d", "a", "b"], "fitted \(fitted.order)")
        expect(fitted.hidden == ["d"], "hidden \(fitted.hidden)")
        expect(ScreenOrder(usual: ["a", "b"], saved: ["b"]).order == ["a", "b"], "a new first screen goes first")
        expect(ScreenOrder.ids(" budget, bills,,overview ") == ["budget", "bills", "overview"], "text list")
        let first = ScreenOrder(usual: usual, saved: ScreenOrder.leading(["budget", "bills", "overview"], usual: usual))
        expect(Array(first.order.prefix(5)) == ["budget", "bills", "overview", "cashFlow", "whereItWent"],
               "a test copy's list goes first, the rest after it \(first.order)")
    }
}

extension ScreenOrderChecks: CheckList {
    static var checks: [Check] {
        [
            ("usualOrderNumbersTheFirstNine", { ScreenOrderChecks().usualOrderNumbersTheFirstNine() }),
            ("moveUpAndDown", { ScreenOrderChecks().moveUpAndDown() }),
            ("dropTakesThePlace", { ScreenOrderChecks().dropTakesThePlace() }),
            ("hideKeepsItInTheMenu", { ScreenOrderChecks().hideKeepsItInTheMenu() }),
            ("resetBringsEverythingBack", { ScreenOrderChecks().resetBringsEverythingBack() }),
            ("savedOrderIsFittedToTheApp", { ScreenOrderChecks().savedOrderIsFittedToTheApp() }),
        ]
    }
}
