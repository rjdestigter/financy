import Foundation
import FinanceCore

/// The Room section's "Which account first?" explainer (`WhichAccountFirst.swift`): general text only, the same for
/// everyone, covering the three accounts the issue names and nothing more.
struct WhichAccountFirstChecks {
    var text: [String] { WhichAccountFirst.allText }

    /// No amounts or figures at all: no digits, no dollar sign, no percent. It's built with no household data.
    func holdsNoFigures() {
        let figures = text.filter { $0.contains(where: { $0.isNumber || $0 == "$" || $0 == "%" }) }
        expect(figures.isEmpty, "\(figures)")
    }

    /// The FHSA, RRSP and TFSA each once, in that order, with what it's for; no RESP.
    func coversTheThreeAccounts() {
        expect(WhichAccountFirst.accounts.map(\.name) == ["FHSA", "RRSP", "TFSA"], "\(WhichAccountFirst.accounts.map(\.name))")
        expect(WhichAccountFirst.accounts.allSatisfy { $0.purpose.hasPrefix("For ") }, "\(WhichAccountFirst.accounts.map(\.purpose))")
        let resp = text.filter { $0.contains("RESP") || $0.localizedCaseInsensitiveContains("education savings") }
        expect(resp.isEmpty, "\(resp)")
    }

    /// The wording: general rules that turn on how much people earn, never an instruction, and the "not advice" line.
    func wording() {
        let directive = text.filter { line in
            ["you should", "you must", "we recommend", "best account", "your next"].contains { line.localizedCaseInsensitiveContains($0) }
        }
        expect(directive.isEmpty, "\(directive)")
        expect(WhichAccountFirst.title == "Which account first?", WhichAccountFirst.title)
        expect(WhichAccountFirst.notAdvice.hasPrefix("This is general information, not advice."), WhichAccountFirst.notAdvice)
        expect(WhichAccountFirst.rulesLead.contains("how much you earn"), WhichAccountFirst.rulesLead)
    }
}

extension WhichAccountFirstChecks: CheckList {
    static var checks: [Check] {
        [
            ("holdsNoFigures", { WhichAccountFirstChecks().holdsNoFigures() }),
            ("coversTheThreeAccounts", { WhichAccountFirstChecks().coversTheThreeAccounts() }),
            ("wording", { WhichAccountFirstChecks().wording() }),
        ]
    }
}
