import FinanceCore
import Foundation

/// The month labels under the Bills charts (`BillAxis.swift`): the full "Nov ’26" when each bar has the room, then
/// "Nov", then "N", with the year on a second line under the first bar and wherever the year changes.
struct BillAxisChecks {
    /// A year of monthly bills, Dec 8, 2025 to Nov 8, 2026, as the demo's Enmax.
    let year = (0..<12).map { Day(2025, 12, 8).adding(months: $0) }

    /// Each width gives every bar its label, in the form that fits, including the boundaries themselves.
    func labelsFitTheSlot() {
        let full = BillAxis.labels(year, slotWidth: BillAxis.Slot.full)
        expect(full.first == BillAxisLabel(month: "Dec ’25"), "full first \(full.first as Any)")
        expect(full.last == BillAxisLabel(month: "Nov ’26"), "full last \(full.last as Any)")
        expect(full.allSatisfy { $0.year == nil }, "full form has no second line")

        let month = BillAxis.labels(year, slotWidth: BillAxis.Slot.full - 1)
        expect(month.map(\.month) == ["Dec", "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov"],
               "months \(month.map(\.month))")
        expect(month.map(\.year) == ["’25", "’26"] + Array(repeating: nil, count: 10), "years \(month.map(\.year))")
        expect(BillAxis.labels(year, slotWidth: BillAxis.Slot.month) == month, "the month boundary keeps the month")

        let initial = BillAxis.labels(year, slotWidth: BillAxis.Slot.month - 1)
        expect(initial.map(\.month).joined() == "DJFMAMJJASON", "initials \(initial.map(\.month))")
        expect(initial.map(\.year) == month.map(\.year), "initials keep the years")
        expect(BillAxis.labels(year, slotWidth: 0).count == year.count, "no room still labels every bar")
    }

    /// Every bar keeps one label whatever the width, and the year shows exactly where it changes: two bills in one
    /// month, a gap of more than a year, and no bills at all.
    func everyBarKeepsItsLabel() {
        let dates = [Day(2025, 11, 30), Day(2025, 11, 30), Day(2027, 1, 31), Day(2027, 2, 28)]
        for width in [0, 10, BillAxis.Slot.month, 30, BillAxis.Slot.full, 200] {
            let l = BillAxis.labels(dates, slotWidth: width)
            expect(l.count == dates.count, "\(width): \(l.count) labels")
            expect(l.allSatisfy { !$0.month.isEmpty }, "\(width): an empty label")
            if width < BillAxis.Slot.full {
                expect(l.map(\.year) == ["’25", nil, "’27", nil], "\(width): years \(l.map(\.year))")
            }
        }
        expect(BillAxis.labels([], slotWidth: 40).isEmpty, "no bills, no labels")
    }
}

extension BillAxisChecks: CheckList {
    static var checks: [Check] {
        [
            ("labelsFitTheSlot", { BillAxisChecks().labelsFitTheSlot() }),
            ("everyBarKeepsItsLabel", { BillAxisChecks().everyBarKeepsItsLabel() }),
        ]
    }
}
