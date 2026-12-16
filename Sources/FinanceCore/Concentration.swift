import Foundation

/// One thing that holds a large share of the Holdings total: a holding, a type of holding, or a currency other than
/// the Canadian dollar. A plain fact about the mix, never advice.
public struct ConcentrationLine: Hashable, Sendable {
    public enum Kind: Hashable, Sendable { case holding, type, currency }
    public var kind: Kind
    /// The holding's symbol, the type's name as the mix shows it, or the currency's code.
    public var name: String
    public var value: Cents
    /// Its share of the whole Holdings total, unrounded.
    public var share: Double

    public init(kind: Kind, name: String, value: Cents, share: Double) {
        self.kind = kind; self.name = name; self.value = value; self.share = share
    }

    /// The sentence the Holdings note shows for it.
    public var text: String {
        // One decimal, as the Share column beside it shows.
        let pct = String(format: "%.1f%%", share * 100)
        switch kind {
        case .holding: return "\(pct) of the total here is in one holding: \(name)."
        case .type: return "\(pct) of the total here is in \(name == "Other" ? "holdings of other kinds" : name.lowercased())."
        case .currency: return "\(pct) of the total here is priced in \(Concentration.currencyName(name))."
        }
    }
}

/// When too much rests on one thing in Holdings. Funds and managed portfolios hold many things the sync doesn't list,
/// so they never count as one thing; cash isn't a market bet, so it only counts towards the total.
public enum Concentration {
    /// One holding over this share of the total gets a line.
    public static let holdingShare = 0.25
    /// One type of holding over this share of the total gets a line.
    public static let typeShare = 0.50
    /// One currency other than the home one over this share of the total gets a line.
    public static let currencyShare = 0.50
    /// Cash, managed portfolios and holdings in this currency never make a currency line.
    public static let homeCurrency = "CAD"

    public static let title = "A lot in one place"
    public static let meaning = "When a lot rests on one thing, a drop in that one thing moves your whole total more."
    public static let limits = "Financy can't see inside funds or managed portfolios, so this doesn't count what they hold."

    /// The lines for holdings (combined across accounts) out of `total`, the largest share first; none when nothing
    /// is over its share. A type held as a single holding gets only the holding's line.
    public static func lines(holdings: [WSHolding], total: Cents) -> [ConcentrationLine] {
        guard total > 0 else { return [] }
        func share(_ c: Cents) -> Double { Double(c) / Double(total) }
        // A holding worth nothing isn't a second one of its type.
        let counted = holdings.filter { !$0.isFund && $0.value > 0 }
        var out = counted.filter { share($0.value) > holdingShare }
            .map { ConcentrationLine(kind: .holding, name: $0.symbol, value: $0.value, share: share($0.value)) }
        for (kind, held) in Dictionary(grouping: counted, by: \.kind) where held.count > 1 {
            let value = held.reduce(0) { $0 + $1.value }
            if share(value) > typeShare { out.append(ConcentrationLine(kind: .type, name: kind, value: value, share: share(value))) }
        }
        for (code, held) in Dictionary(grouping: holdings.filter { $0.currency != homeCurrency }, by: \.currency) {
            let value = held.reduce(0) { $0 + $1.value }
            if share(value) > currencyShare { out.append(ConcentrationLine(kind: .currency, name: code, value: value, share: share(value))) }
        }
        return out.sorted { $0.share != $1.share ? $0.share > $1.share : $0.name < $1.name }
    }

    /// A currency's name in a sentence: "US dollars" for USD, the code for others.
    public static func currencyName(_ code: String) -> String { code == "USD" ? "US dollars" : code }
}

extension WSHolding {
    /// A fund (an ETF or mutual fund): a basket of other holdings the sync doesn't list.
    public var isFund: Bool {
        let t = securityType.uppercased()
        return t.contains("FUND") || t.contains("ETF")
    }
}

extension AppData {
    /// Everything Holdings adds up: holdings across accounts, managed portfolios, and cash not in a holding.
    public func holdingsTotal(today: Day) -> Cents {
        combinedHoldings().reduce(0) { $0 + $1.holding.value }
            + managedPortfolios(today: today).reduce(0) { $0 + ($1.account.value ?? 0) } + uninvestedCash(today: today)
    }

    /// The Holdings note's lines for this household (`Concentration.lines`).
    public func concentration(today: Day) -> [ConcentrationLine] {
        Concentration.lines(holdings: combinedHoldings().map(\.holding), total: holdingsTotal(today: today))
    }
}
