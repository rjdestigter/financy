import Foundation

/// The way back from one change, for an Undo that puts all the data back as it was before it. That's only safe while
/// the data is still as the change left it: once anything else has changed, putting it back would lose that too.
public struct DataUndo: Sendable {
    /// The data as it was before the change.
    public let before: AppData
    private let after: AppData

    public init(before: AppData, after: AppData) {
        self.before = before
        self.after = after
    }

    /// Whether Undo would take back this change and nothing else.
    public func isSafe(on now: AppData) -> Bool { now == after }
}
