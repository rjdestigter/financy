import Foundation
import FinanceCore

/// The Holdings note on too much in one place (`Concentration.swift`): each share just at its threshold (no line) and
/// a cent over (a line), funds left out, an all-cash household and one with no investments, the demo household, and
/// the wording. Every holding and amount is made up.
struct ConcentrationChecks {
    /// The whole Holdings total in every example: $10,000.00.
    let total: Cents = 1_000_000

    func stock(_ symbol: String, _ value: Cents, currency: String = "CAD") -> WSHolding {
        WSHolding(accountID: "a", securityID: "sec-" + symbol, symbol: symbol, name: "", securityType: "EQUITY", quantity: 1,
                  value: value, currency: currency)
    }
    func fund(_ symbol: String, _ value: Cents, currency: String = "CAD") -> WSHolding {
        WSHolding(accountID: "a", securityID: "sec-" + symbol, symbol: symbol, name: "", securityType: "EXCHANGE_TRADED_FUND",
                  quantity: 1, value: value, currency: currency)
    }
    func seen(_ lines: [ConcentrationLine]) -> String { "\(lines.map { ($0.kind, $0.name, $0.value) })" }

    /// One stock at exactly 25% of the total: no line. A cent more: one holding line.
    func oneHoldingAtAndOverItsShare() {
        let at = Concentration.lines(holdings: [stock("NWL", 250_000)], total: total)
        expect(at.isEmpty, seen(at))
        let over = Concentration.lines(holdings: [stock("NWL", 250_001)], total: total)
        expect(over.map(\.kind) == [.holding] && over.first?.name == "NWL" && over.first?.value == 250_001, seen(over))
    }

    /// Three stocks, none over 25%, adding up to exactly 50%: no line. A cent more: one type line for all three.
    func oneTypeAtAndOverItsShare() {
        let at = Concentration.lines(holdings: [stock("AAA", 200_000), stock("BBB", 150_000), stock("CCC", 150_000)], total: total)
        expect(at.isEmpty, seen(at))
        let over = Concentration.lines(holdings: [stock("AAA", 200_000), stock("BBB", 150_000), stock("CCC", 150_001)], total: total)
        expect(over.map(\.kind) == [.type] && over.first?.name == "Stocks" && over.first?.value == 500_001, seen(over))
    }

    /// US-dollar funds at exactly 50%: no line. A cent more: one currency line. Funds count towards a currency.
    func oneCurrencyAtAndOverItsShare() {
        let at = Concentration.lines(holdings: [fund("VTI", 300_000, currency: "USD"), fund("VOO", 200_000, currency: "USD")], total: total)
        expect(at.isEmpty, seen(at))
        let over = Concentration.lines(holdings: [fund("VTI", 300_000, currency: "USD"), fund("VOO", 200_001, currency: "USD")],
                                       total: total)
        expect(over.map(\.kind) == [.currency] && over.first?.name == "USD" && over.first?.value == 500_001, seen(over))
    }

    /// A fund at 90% and funds making up all of it are many things inside: no holding or type line. Nor are Canadian
    /// dollars a currency line, however much is in them.
    func fundsAndCanadianDollarsMakeNoLine() {
        let one = Concentration.lines(holdings: [fund("XEQT", 900_000)], total: total)
        expect(one.isEmpty, seen(one))
        let all = Concentration.lines(holdings: [fund("XEQT", 600_000), fund("ZAG", 400_000)], total: total)
        expect(all.isEmpty, seen(all))
    }

    /// One stock at 60% is one holding line; its type isn't repeated as a line of its own. Lines come largest first:
    /// $6,000.00 in one US stock is also 60% in US dollars, and a second stock at $3,000.00 (30%) makes
    /// stocks 90%.
    func linesLargestFirstWithoutRepeats() {
        let alone = Concentration.lines(holdings: [stock("NWL", 600_000)], total: total)
        expect(alone.map(\.kind) == [.holding], seen(alone))
        // A second stock worth nothing doesn't make it a type of two.
        let withEmpty = Concentration.lines(holdings: [stock("NWL", 600_000), stock("OLD", 0)], total: total)
        expect(withEmpty.map(\.kind) == [.holding], seen(withEmpty))
        let both = Concentration.lines(holdings: [stock("NWL", 600_000, currency: "USD"), stock("CTL", 300_000)], total: total)
        // Equal shares go by name: NWL before USD.
        expect(both.map(\.kind) == [.type, .holding, .currency, .holding] && both.map(\.value) == [900_000, 600_000, 600_000, 300_000],
               seen(both))
    }

    /// Nothing to divide by: a zero total, no holdings, a household with no investments, and an all-cash one (a cash
    /// account and an emptied self-directed account, no holdings) show no note.
    func noNoteWithoutInvestments() {
        expect(Concentration.lines(holdings: [stock("NWL", 100)], total: 0).isEmpty)
        expect(Concentration.lines(holdings: [], total: total).isEmpty)
        let none = AppData()
        expect(none.holdingsTotal(today: Day(2026, 12, 5)) == 0 && none.concentration(today: Day(2026, 12, 5)).isEmpty)
        var cash = AppData()
        var link = WealthsimpleLink()
        link.accounts = [WSAccount(id: "cash", name: "Cash", type: "CASH", value: 510_000),
                         WSAccount(id: "tfsa", name: "TFSA", type: "SELF_DIRECTED_TFSA", value: 120_000)]
        link.holdings = []
        cash.wealthsimple = link
        expect(cash.holdingsTotal(today: Day(2026, 12, 5)) == 630_000, "\(cash.holdingsTotal(today: Day(2026, 12, 5)))")
        expect(cash.concentration(today: Day(2026, 12, 5)).isEmpty, seen(cash.concentration(today: Day(2026, 12, 5))))
    }

    /// The demo household holds four Canadian-dollar funds, a managed TFSA and cash: no note.
    func demoHouseholdShowsNoNote() {
        let today = Day(2026, 12, 7)
        let demo = Demo.make(today: today)
        expect(demo.holdingsTotal(today: today) > 0)
        expect(demo.concentration(today: today).isEmpty, seen(demo.concentration(today: today)))
    }

    /// The Holdings total is the holdings, managed portfolios and cash added up, as the Share column divides by.
    func totalIsHoldingsManagedAndCash() {
        let today = Day(2026, 12, 7)
        let d = Demo.make(today: today)
        let parts = d.combinedHoldings().reduce(0) { $0 + $1.holding.value } + d.uninvestedCash(today: today)
            + d.managedPortfolios(today: today).reduce(0) { $0 + ($1.account.value ?? 0) }
        expect(d.holdingsTotal(today: today) == parts, "\(d.holdingsTotal(today: today)) vs \(parts)")
    }

    /// The wording: a share to one decimal, as the Share column shows it, the holding's symbol, the type in lower case, the currency by name.
    func wording() {
        let lines = Concentration.lines(holdings: [stock("NWL", 620_000, currency: "USD"), stock("CTL", 100_000)], total: total)
        expect(lines.map(\.text) == ["72.0% of the total here is in stocks.", "62.0% of the total here is in one holding: NWL.",
                                     "62.0% of the total here is priced in US dollars."], "\(lines.map(\.text))")
        expect(ConcentrationLine(kind: .currency, name: "EUR", value: 1, share: 0.6).text == "60.0% of the total here is priced in EUR.")
        expect(ConcentrationLine(kind: .type, name: "Other", value: 1, share: 0.6).text == "60.0% of the total here is in holdings of other kinds.")
    }
}

extension ConcentrationChecks: CheckList {
    static var checks: [Check] {
        [
            ("oneHoldingAtAndOverItsShare", { ConcentrationChecks().oneHoldingAtAndOverItsShare() }),
            ("oneTypeAtAndOverItsShare", { ConcentrationChecks().oneTypeAtAndOverItsShare() }),
            ("oneCurrencyAtAndOverItsShare", { ConcentrationChecks().oneCurrencyAtAndOverItsShare() }),
            ("fundsAndCanadianDollarsMakeNoLine", { ConcentrationChecks().fundsAndCanadianDollarsMakeNoLine() }),
            ("linesLargestFirstWithoutRepeats", { ConcentrationChecks().linesLargestFirstWithoutRepeats() }),
            ("noNoteWithoutInvestments", { ConcentrationChecks().noNoteWithoutInvestments() }),
            ("demoHouseholdShowsNoNote", { ConcentrationChecks().demoHouseholdShowsNoNote() }),
            ("totalIsHoldingsManagedAndCash", { ConcentrationChecks().totalIsHoldingsManagedAndCash() }),
            ("wording", { ConcentrationChecks().wording() }),
        ]
    }
}
