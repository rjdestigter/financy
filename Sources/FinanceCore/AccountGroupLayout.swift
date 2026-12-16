import Foundation

extension AccountGroup {
    /// What a dragged heading carries. Prefixed, so a group never reads as a sidebar screen of the same name
    /// (Investments is both) and a screen dropped on a heading isn't taken for a group.
    public var dragID: String { Self.dragPrefix + rawValue }
    public init?(dragID: String) {
        guard dragID.hasPrefix(Self.dragPrefix) else { return nil }
        self.init(rawValue: String(dragID.dropFirst(Self.dragPrefix.count)))
    }
    static let dragPrefix = "accountGroup:"
}

/// How the person arranged the sidebar's account groups: their order, and which are folded to their heading.
/// Kept on this Mac as a preference, never in the data file, so it's read from plain strings and forgives old ones.
public struct AccountGroupLayout: Equatable, Sendable {
    /// Every group once, in the person's order.
    public private(set) var order: [AccountGroup]
    public private(set) var folded: Set<AccountGroup>

    public static let usual = AccountGroupLayout(order: AccountGroup.allCases, folded: [])

    public init(order: [AccountGroup], folded: Set<AccountGroup>) {
        self.order = Self.complete(order)
        self.folded = folded
    }

    /// From the saved strings: names it doesn't know are dropped, repeats kept once, and a missing group goes back
    /// in after the group it follows in the usual order.
    public init(saved order: [String], folded: [String]) {
        self.init(order: order.compactMap(AccountGroup.init(rawValue:)),
                  folded: Set(folded.compactMap(AccountGroup.init(rawValue:))))
    }

    /// What's saved: the order's names, and the folded groups' names in that order.
    public var savedOrder: [String] { order.map(\.rawValue) }
    public var savedFolded: [String] { order.filter(folded.contains).map(\.rawValue) }

    public var isUsual: Bool { self == .usual }

    public func isFolded(_ g: AccountGroup) -> Bool { folded.contains(g) }

    public func togglingFold(_ g: AccountGroup) -> AccountGroupLayout {
        var l = self
        if l.folded.contains(g) { l.folded.remove(g) } else { l.folded.insert(g) }
        return l
    }

    /// `g` takes `target`'s place, as dropping one heading on another does: moving down puts it after the target,
    /// moving up before it.
    public func moving(_ g: AccountGroup, to target: AccountGroup) -> AccountGroupLayout {
        guard g != target, let from = order.firstIndex(of: g), let to = order.firstIndex(of: target) else { return self }
        var o = order
        o.remove(at: from)
        o.insert(g, at: to)
        return AccountGroupLayout(order: o, folded: folded)
    }

    /// The group just above (`by: -1`) or below (`by: 1`) among the ones shown, which Move up or Move down swaps
    /// with; nil at the top or bottom. Hidden (empty) groups are stepped over, so the move is always seen.
    public func neighbour(of g: AccountGroup, by step: Int, shown: Set<AccountGroup>) -> AccountGroup? {
        let visible = order.filter { shown.contains($0) || $0 == g }
        guard let i = visible.firstIndex(of: g), visible.indices.contains(i + step) else { return nil }
        return visible[i + step]
    }

    /// Move up (`by: -1`) or Move down (`by: 1`) among the shown groups; unchanged at the top or bottom.
    public func moving(_ g: AccountGroup, by step: Int, shown: Set<AccountGroup>) -> AccountGroupLayout {
        guard let n = neighbour(of: g, by: step, shown: shown) else { return self }
        return moving(g, to: n)
    }

    private static func complete(_ order: [AccountGroup]) -> [AccountGroup] {
        var seen = Set<AccountGroup>()
        var o = order.filter { seen.insert($0).inserted }
        for (i, g) in AccountGroup.allCases.enumerated() where !seen.contains(g) {
            // After the nearest group that comes before it in the usual order, or first.
            let before = AccountGroup.allCases[..<i].reversed().first { o.contains($0) }
            o.insert(g, at: before.flatMap { o.firstIndex(of: $0) }.map { $0 + 1 } ?? 0)
        }
        return o
    }
}
