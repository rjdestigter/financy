import Foundation
import Synchronization

/// What each closed month before today's passes on (`BudgetMonth.sinceClosing`), kept for the last few data values read,
/// so a month after many closed ones costs one budget pass. A past month's figures depend on the data alone, and an
/// entry is only used for data equal to what it was worked out from, so a change to the data can't leave it stale.
enum ClosedRunMemo {
    /// How many data values are kept: the store's, and the edited copies sheets weigh against it.
    static let kept = 4
    private static let entries = Mutex<[(data: AppData, passedOn: [Day: Cents])]>([])

    /// What the closed months in `run` (in a row, oldest first, all before today's month, the first with no closed
    /// month before it) pass on to the month after the last. `figure` works out one, given what came to it.
    static func passedOn(_ data: AppData, run: [Day], figure: (Day, Cents) -> Cents) -> Cents {
        guard let last = run.last else { return 0 }
        var known = entries.withLock { list in list.first { $0.data == data }?.passedOn } ?? [:]
        if let done = known[last] { return done }
        var incoming: Cents = 0
        for m in run {
            if let done = known[m] { incoming = done } else { incoming = figure(m, incoming); known[m] = incoming }
        }
        entries.withLock { list in
            let earlier = list.firstIndex { $0.data == data }.map { list.remove(at: $0).passedOn } ?? [:]
            list.insert((data, known.merging(earlier) { mine, _ in mine }), at: 0)
            if list.count > kept { list.removeLast(list.count - kept) }
        }
        return incoming
    }
}
