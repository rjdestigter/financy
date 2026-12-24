import Foundation
import FinanceCore

/// Every `Demo.make` in the checks: the demo household for a day, made once in each copy of this program and handed
/// out again after that. Making it plans the household's transfers, a retirement-long forecast at a time, and most
/// checks start from it. `AppData` is a value, so a check that changes its demo changes only its own.
///
/// Two demos for the same day have the same ids here. A check about how the demo itself is made, or one that needs two
/// households with ids of their own, calls `FinanceCore.Demo.make`.
enum Demo {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var made: [Day: AppData] = [:]

    static func make(today: Day) -> AppData {
        lock.withLock {
            if let demo = made[today] { return demo }
            let demo = FinanceCore.Demo.make(today: today)
            made[today] = demo
            return demo
        }
    }
}
