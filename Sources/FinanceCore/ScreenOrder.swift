import Foundation

/// The Mac sidebar's screens in the order picked, and the ones hidden from it. A preference of this Mac, not part of
/// the data file. Works on the screens' ids, with the app's own list as `usual`, so the checks can reach it.
public struct ScreenOrder: Equatable, Sendable {
    /// The screens as the app lists them before anything is moved.
    public let usual: [String]
    /// Every screen, hidden ones included, in the order picked.
    public private(set) var order: [String]
    /// Screens left out of the sidebar. They stay in the View menu.
    public private(set) var hidden: Set<String>

    /// How many screens get a ⌘ number: ⌘1 to ⌘9.
    public static let numbered = 9

    /// What was saved, fitted to `usual`: ids the app no longer has are dropped, and a screen added since takes its
    /// usual place after the screen it follows. Never every screen hidden: then none is.
    public init(usual: [String], saved: [String] = [], hidden: [String] = []) {
        self.usual = usual
        var order: [String] = []
        for id in saved where usual.contains(id) && !order.contains(id) { order.append(id) }
        for (i, id) in usual.enumerated() where !order.contains(id) {
            let before = usual[..<i].last { order.contains($0) }
            order.insert(id, at: before.flatMap { order.firstIndex(of: $0) }.map { $0 + 1 } ?? 0)
        }
        self.order = order
        let hidden = Set(hidden).intersection(usual)
        self.hidden = hidden.count < usual.count ? hidden : []
    }

    /// The screens the sidebar shows, in order.
    public var shown: [String] { order.filter { !hidden.contains($0) } }
    /// The hidden screens, in order.
    public var hiddenInOrder: [String] { order.filter { hidden.contains($0) } }
    /// The View menu: the sidebar's screens, then the hidden ones.
    public var menu: [String] { shown + hiddenInOrder }
    /// Nothing moved or hidden.
    public var isUsual: Bool { order == usual && hidden.isEmpty }

    /// The ⌘ number of a screen the sidebar shows, 1 to 9 down the sidebar; nil past the ninth and for a hidden one.
    public func shortcut(for id: String) -> Int? {
        guard let i = shown.firstIndex(of: id), i < Self.numbered else { return nil }
        return i + 1
    }

    /// Whether `id` has a shown screen above (`step` -1) or below (+1) it to trade places with.
    public func canMove(_ id: String, by step: Int) -> Bool { neighbour(of: id, by: step) != nil }

    /// Trades places with the next shown screen above (`step` -1) or below (+1); hidden screens between stay put.
    public mutating func move(_ id: String, by step: Int) {
        guard let other = neighbour(of: id, by: step), let a = order.firstIndex(of: id), let b = order.firstIndex(of: other)
        else { return }
        order.swapAt(a, b)
    }

    /// A screen dropped on another takes its place; the one it was dropped on shifts toward where it came from.
    public mutating func move(_ id: String, onto target: String) {
        guard id != target, let from = order.firstIndex(of: id), let to = order.firstIndex(of: target) else { return }
        order.remove(at: from)
        order.insert(id, at: to)
    }

    /// A shown screen can be hidden unless it's the last one shown.
    public func canHide(_ id: String) -> Bool { order.contains(id) && !hidden.contains(id) && shown.count > 1 }

    public mutating func hide(_ id: String) { if canHide(id) { hidden.insert(id) } }

    public mutating func show(_ id: String) { hidden.remove(id) }

    /// The usual order, every screen shown.
    public mutating func reset() {
        order = usual
        hidden = []
    }

    /// "budget, bills,overview" as ids, for a saved list written as text.
    public static func ids(_ text: String) -> [String] {
        text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// `ids` first, then every other screen of `usual` in its usual order: a partial list, as a test copy is given.
    public static func leading(_ ids: [String], usual: [String]) -> [String] {
        ids + usual.filter { !ids.contains($0) }
    }

    private func neighbour(of id: String, by step: Int) -> String? {
        let list = shown
        guard step != 0, let i = list.firstIndex(of: id) else { return nil }
        let j = i + step.signum()
        return list.indices.contains(j) ? list[j] : nil
    }
}
