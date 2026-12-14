import Foundation
import FinanceCore

/// Typing in Settings › Categories' Monthly budget field (`PlanTyping`) is one run, with one Undo, while its banner is
/// up as it left it and nothing else changed the data (`RunMark`). Planned amounts are the demo's; every edit is made up.
struct TypingRunChecks {
    /// What `Store` does around the typing: counts the data's and the banner's changes in a `RunMark`, offers Undo until
    /// something else changes the data, and passes each keystroke to `PlanTyping.next`. The banner is only up or down
    /// here, with no words, since the run doesn't read them.
    struct StandInStore {
        var today: Day
        var now = RunMark()
        var typing: PlanTyping?
        var undo: DataUndo?
        var data: AppData {
            didSet {
                now.dataChanged()
                // Something else changed the data since the banner's change: the banner stays, without its Undo.
                if let u = undo, !u.isSafe(on: data) { let words = banner; banner = words }
            }
        }
        var banner = false {
            didSet { undo = nil; now.bannerSet(shown: banner, wasShown: oldValue) }
        }

        init(_ data: AppData, today: Day) { self.data = data; self.today = today }

        mutating func type(_ id: UUID, _ base: Cents) {
            guard var t = PlanTyping.next(after: typing, now: now, category: id, base: base, data: data, today: today,
                                          followsBudget: false) else { return }
            if t.after != data { data = t.after }
            if t.after == t.before {
                banner = false
            } else {
                banner = true
                undo = DataUndo(before: t.before, after: data)
            }
            t.mark = now
            typing = t
        }
        mutating func pressUndo() {
            guard let u = undo else { return }
            data = u.before
            banner = false
        }
        func plan(_ id: UUID) -> Cents? { data.category(id)?.monthlyBudget }
        /// What the banner's Undo would put the category's plan back to; nil when there's no Undo.
        func undoesTo(_ id: UUID) -> Cents? { undo?.before.category(id)?.monthlyBudget }
    }

    /// One run of made-up edits on December 7, 2026, from the demo's $70 Coffee and $300 Takeout: the same category
    /// again, a different one, Undo, a banner from something else, a dismissed banner, an edit from somewhere else, and
    /// the month turning.
    func sequenceOfEdits() {
        let today = Day(2026, 12, 7)
        var s = StandInStore(Demo.make(today: today), today: today)
        let coffee = s.data.categories.first { $0.name == "Coffee" }!.id
        let takeout = s.data.categories.first { $0.name == "Takeout" }!.id
        expect(s.plan(coffee) == 7_000 && s.plan(takeout) == 30_000, "the demo plans $70 and $300")

        // Typing $4, then $40: one run, whose Undo goes back to $70.
        s.type(coffee, 400); s.type(coffee, 4_000)
        expect(s.plan(coffee) == 4_000 && s.undoesTo(coffee) == 7_000, "typed $40: \(String(describing: s.undoesTo(coffee)))")
        // The same category again, $45: still the run.
        s.type(coffee, 4_500)
        expect(s.plan(coffee) == 4_500 && s.undoesTo(coffee) == 7_000, "typed $45: \(String(describing: s.undoesTo(coffee)))")
        // Submit passes the amount on as it is: nothing new.
        s.type(coffee, 4_500)
        expect(s.plan(coffee) == 4_500 && s.undoesTo(coffee) == 7_000, "submitted $45")

        // A different category starts its own run: its Undo keeps Coffee at $45.
        s.type(takeout, 25_000)
        expect(s.plan(takeout) == 25_000 && s.undoesTo(takeout) == 30_000 && s.undoesTo(coffee) == 4_500,
               "Takeout $250: \(String(describing: s.undoesTo(coffee)))")

        // Undo, then the field passes on the $250 it still holds: nothing comes back, and no banner.
        s.pressUndo()
        expect(s.plan(takeout) == 30_000 && s.plan(coffee) == 4_500 && !s.banner, "undone")
        s.type(takeout, 25_000)
        expect(s.plan(takeout) == 30_000 && !s.banner, "the field's $250 after Undo: \(String(describing: s.plan(takeout)))")

        // A banner from something else in between ends the run: Undo goes back only to $50.
        s.type(coffee, 5_000)
        expect(s.undoesTo(coffee) == 4_500, "typed $50: \(String(describing: s.undoesTo(coffee)))")
        s.banner = true
        s.type(coffee, 5_500)
        expect(s.plan(coffee) == 5_500 && s.undoesTo(coffee) == 5_000, "after another banner: \(String(describing: s.undoesTo(coffee)))")

        // Dismissing the banner ends it too.
        s.banner = false
        s.type(coffee, 6_000)
        expect(s.undoesTo(coffee) == 5_500, "after dismissing: \(String(describing: s.undoesTo(coffee)))")

        // So does an edit from somewhere else, with no banner of its own.
        s.data.categories[s.data.categories.firstIndex { $0.id == takeout }!].name = "Takeaway"
        expect(s.undo == nil && s.banner, "the banner stays, without Undo")
        s.type(coffee, 6_500)
        expect(s.undoesTo(coffee) == 6_000, "after another edit: \(String(describing: s.undoesTo(coffee)))")

        // Typing back to where the run started puts up no banner; taking down a banner that isn't there keeps the run.
        s.type(coffee, 6_000)
        expect(s.plan(coffee) == 6_000 && !s.banner && s.undo == nil, "back to $60")
        s.banner = false
        s.type(coffee, 7_000)
        expect(s.undoesTo(coffee) == 6_000, "still the run: \(String(describing: s.undoesTo(coffee)))")

        // The last day of the month and the first of the next are two runs: each plans its own month on.
        s.today = Day(2026, 12, 31)
        s.banner = false
        s.type(coffee, 7_500)
        s.today = Day(2027, 1, 1)
        s.type(coffee, 8_000)
        expect(s.plan(coffee) == 8_000 && s.undoesTo(coffee) == 7_500, "January 1: \(String(describing: s.undoesTo(coffee)))")
    }

    /// The mark counts changes, never words: a banner replaced by one just like it counts, clearing none doesn't, and a
    /// run's own change with no banner keeps the banner it left.
    func markCountsChanges() {
        let start = RunMark()
        var m = start
        m.bannerSet(shown: false, wasShown: false)
        expect(m == start, "clearing no banner")
        m.bannerSet(shown: true, wasShown: true)
        expect(m != start && m.edits == 0 && m.banners == 1, "a banner replaced")
        var later = m
        later.dataChanged()
        later.bannerSet(shown: true, wasShown: true)
        let kept = later.keepingBanner(of: m)
        expect(kept.edits == 1 && kept.banners == 1, "own change: \(kept.edits) \(kept.banners)")
    }
}

extension TypingRunChecks: CheckList {
    static var checks: [Check] {
        [
            ("sequenceOfEdits", { TypingRunChecks().sequenceOfEdits() }),
            ("markCountsChanges", { TypingRunChecks().markCountsChanges() }),
        ]
    }
}
