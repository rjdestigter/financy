import Foundation
import FinanceCore

/// A stats strip keeps every label and figure whole by putting fewer stats on a row (issue #403).
struct StatColumnsChecks {
    /// The gap a hairline and its padding take between two columns, as the app's strip uses.
    let gap = 41.0

    /// Four stats in the Budget's 760 pt stay on one row; four in Mortgage's 250 pt column go two and two, then one.
    func fewerPerRowWhenFiguresWouldBeCut() {
        expect(StatColumns.perRow(count: 4, natural: 120, width: 760, gap: gap) == 4, "Budget: one row of four")
        expect(StatColumns.perRow(count: 4, natural: 100, width: 250, gap: gap) == 2, "Mortgage: two per row")
        expect(StatColumns.perRow(count: 4, natural: 120, width: 200, gap: gap) == 1, "too narrow for two: one per row")
        expect(StatColumns.perRow(count: 5, natural: 140, width: 760, gap: gap) == 3, "five that don't fit go three and two")
        expect(StatColumns.perRow(count: 3, natural: 120, width: 300, gap: gap) == 2, "three go two and one")
    }

    /// Every row has room for its figures, or there's one stat per row; never more per row than there are stats.
    func eachColumnHasRoomOrOnePerRow() {
        for count in 0...6 {
            for width in stride(from: 0.0, through: 1_200, by: 25) {
                for natural in stride(from: 40.0, through: 300, by: 20) {
                    let c = StatColumns.perRow(count: count, natural: natural, width: width, gap: gap)
                    let column = (width - gap * Double(c - 1)) / Double(c)
                    expect(c >= 1 && c <= max(count, 1), "\(c) per row for \(count) stats")
                    expect(c == 1 || column >= natural, "\(count) stats, \(natural) pt each, in \(width) pt: \(c) per row")
                }
            }
        }
    }
}

extension StatColumnsChecks: CheckList {
    static var checks: [Check] {
        [
            ("fewerPerRowWhenFiguresWouldBeCut", { StatColumnsChecks().fewerPerRowWhenFiguresWouldBeCut() }),
            ("eachColumnHasRoomOrOnePerRow", { StatColumnsChecks().eachColumnHasRoomOrOnePerRow() }),
        ]
    }
}
