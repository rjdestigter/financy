import Foundation

/// The sidebar's groups of accounts. An account's group follows its kind, so moving one never changes its group.
public enum AccountGroup: String, CaseIterable, Sendable {
    case cash, investments, assets, cards, loans

    public init(_ kind: AccountKind) {
        switch kind {
        case .chequing, .savings, .cash: self = .cash
        case .investment: self = .investments
        case .asset: self = .assets
        case .creditCard: self = .cards
        case .mortgage, .loan: self = .loans
        }
    }

    public var title: String {
        switch self {
        case .cash: "Cash"
        case .investments: "Investments"
        case .assets: "Home & assets"
        case .cards: "Credit cards"
        case .loans: "Loans"
        }
    }

    /// What's in it is owed, so its balances show as positive amounts owed.
    public var isOwed: Bool { self == .cards || self == .loans }
}

/// Which way Move up or Move down takes an account within its group.
public enum AccountMove: Sendable {
    case up, down
}

extension AppData {
    /// A group's accounts in your order: the order of the data file's account list, which needs no field of its own.
    public func accounts(in group: AccountGroup) -> [Account] {
        accounts.filter { AccountGroup($0.kind) == group }
    }

    /// Every account as the sidebar lists them: group by group, each in your order. For lists that show them all.
    public var accountsInGroupOrder: [Account] { accounts(inGroupOrder: AccountGroup.allCases) }

    /// The same, with the groups in the order given: the sidebar's, when the person has moved them.
    public func accounts(inGroupOrder order: [AccountGroup]) -> [Account] { order.flatMap { accounts(in: $0) } }

    /// Puts an account at `index` among its group's accounts. Only that group's places in the list are shuffled, so
    /// every other account keeps its place. False when the account is missing or already there.
    @discardableResult
    public mutating func moveAccount(_ id: UUID, toIndexInGroup index: Int) -> Bool {
        guard let account = accounts.first(where: { $0.id == id }) else { return false }
        let group = AccountGroup(account.kind)
        let places = accounts.indices.filter { AccountGroup(accounts[$0].kind) == group }
        var members = places.map { accounts[$0] }
        guard let from = members.firstIndex(where: { $0.id == id }) else { return false }
        let to = min(max(index, 0), members.count - 1)
        guard to != from else { return false }
        members.insert(members.remove(at: from), at: to)
        for (place, member) in zip(places, members) { accounts[place] = member }
        return true
    }

    /// Moves an account one place up or down within its group; false at the group's top or bottom.
    @discardableResult
    public mutating func moveAccount(_ id: UUID, _ move: AccountMove) -> Bool {
        guard let account = accounts.first(where: { $0.id == id }),
              let at = self.accounts(in: AccountGroup(account.kind)).firstIndex(where: { $0.id == id }) else { return false }
        return moveAccount(id, toIndexInGroup: move == .up ? at - 1 : at + 1)
    }

    /// Whether Move up or Move down has somewhere to take the account.
    public func canMoveAccount(_ id: UUID, _ move: AccountMove) -> Bool {
        guard let account = accounts.first(where: { $0.id == id }) else { return false }
        let members = accounts(in: AccountGroup(account.kind))
        guard let at = members.firstIndex(where: { $0.id == id }) else { return false }
        return move == .up ? at > 0 : at < members.count - 1
    }
}
