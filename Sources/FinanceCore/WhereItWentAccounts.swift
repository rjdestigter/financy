import Foundation

// Where it went for one account or card: the same count as for every account (`WhereItWent.counted`), kept to the
// transactions recorded in it. Each transaction is in one account, so the accounts' figures add up to the whole.

/// Whose transactions spending figures count: every account's, or only some.
public enum AccountFilter: Hashable, Sendable {
    case all
    case only(Set<UUID>)

    /// One account, or every account for nil.
    public init(_ accountID: UUID?) { self = accountID.map { .only([$0]) } ?? .all }

    public func includes(_ accountID: UUID) -> Bool {
        switch self {
        case .all: true
        case .only(let ids): ids.contains(accountID)
        }
    }

    /// Whether it's a single account, which has no transfers within it.
    var isOneAccount: Bool { if case .only(let ids) = self { ids.count <= 1 } else { false } }
}

extension WhereItWent {
    /// The accounts with anything counted in these periods, in the order given (the sidebar's): those an account
    /// filter can usefully offer. A mortgage, or an account that only moved money between your own, isn't one.
    public static func accounts(_ data: AppData, in periods: [SpendingPeriod], order: [AccountGroup]) -> [Account] {
        var ids: Set<UUID> = []
        for p in periods {
            for (t, parts) in counted(data, p) where !ids.contains(t.accountID) && parts.contains(where: { $0.amount != 0 }) {
                ids.insert(t.accountID)
            }
        }
        return data.accounts(inGroupOrder: order).filter { ids.contains($0.id) }
    }
}
