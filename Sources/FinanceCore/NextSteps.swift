import Foundation

/// What's left to do once the first-run setup is done, picked from what the household's statements show: a pay
/// statement when pay was found, a bill when a utility was, an older download for an account with too little
/// history. Overview lists it, the steps already done first, until it's done or hidden (`Settings.nextSteps`).
public struct NextSteps: Sendable, Equatable {
    public enum Kind: String, Sendable {
        case statements, regular, olderDownload, pay, bill, mortgage, budget, assistant
    }

    public struct Step: Identifiable, Sendable, Equatable {
        public var kind: Kind
        public var title: String
        public var detail: String
        public var done: Bool
        /// For an older download: the account it's for.
        public var account: UUID?
        public var id: String { kind.rawValue + (account.map { "-\($0.uuidString)" } ?? "") }
    }

    public var steps: [Step]
    public var done: Int { steps.filter(\.done).count }
    public var allDone: Bool { steps.allSatisfy(\.done) }
}

extension AppData {
    /// - Parameter assistantConnected: an AI assistant has been connected, which only the app can tell.
    public func nextSteps(assistantConnected: Bool) -> NextSteps {
        var steps: [NextSteps.Step] = []
        let imported = transactions.filter { $0.importHash != nil }
        let fromStatements = Set(imported.map(\.accountID))
        let inUse = accounts.filter { fromStatements.contains($0.id) }
        steps.append(.init(kind: .statements, title: inUse.isEmpty ? "Add your bank downloads" : "Statements added",
                           detail: inUse.isEmpty ? "Each one makes its account, with its balance" : plural(inUse.count, "account"),
                           done: !inUse.isEmpty))
        steps.append(.init(kind: .regular, title: rules.isEmpty ? "Schedule your pay and bills" : "Regular items scheduled",
                           detail: rules.isEmpty ? "So the forecast knows they're coming" : plural(rules.count, "item"),
                           done: !rules.isEmpty))

        // Under three months, a monthly bill hasn't been seen often enough to be found.
        let dates = Dictionary(grouping: imported, by: \.accountID).mapValues { $0.map(\.date) }
        for account in inUse {
            guard let first = dates[account.id]?.min(), let last = dates[account.id]?.max(), first.days(until: last) < 88 else { continue }
            steps.append(.init(kind: .olderDownload, title: "Add an older download of \(account.name)",
                               detail: "So its monthly bills can be found", done: false, account: account.id))
        }

        let names = rules.map { $0.name.lowercased() }
        if rules.contains(where: { $0.direction == .income }) {
            let slips = ([payroll].compactMap { $0 } + (otherJobs ?? [])).contains { !$0.statements.isEmpty }
            steps.append(.init(kind: .pay, title: "Add a pay statement", detail: "For exact take-home, tax, CPP and EI", done: slips))
        }
        let utility = ["hydro", "electric", "power", "energy", "natural gas", "utilit", "water"]
        if rules.contains(where: \.hasBill) || names.contains(where: { name in utility.contains { name.contains($0) } }) {
            steps.append(.init(kind: .bill, title: "Add a utility bill", detail: "To see its lines, and the next one estimated",
                               done: rules.contains(where: \.hasBill)))
        }
        if mortgage != nil || names.contains(where: { $0.contains("mortgage") }) {
            steps.append(.init(kind: .mortgage, title: "Set up your mortgage", detail: "Interest and principal, and your payoff date",
                               done: mortgage != nil))
        }
        steps.append(.init(kind: .budget, title: "Set a monthly budget", detail: "For the categories you care about",
                           done: categories.contains { $0.monthlyBudget > 0 }))
        steps.append(.init(kind: .assistant, title: "Connect an AI assistant", detail: "Optional. It reads PDFs: pay statements, bills, receipts",
                           done: assistantConnected))

        // What's done comes first: the list starts part-way through.
        return NextSteps(steps: steps.filter(\.done) + steps.filter { !$0.done })
    }
}

private func plural(_ n: Int, _ one: String) -> String { "\(n) \(one)\(n == 1 ? "" : "s")" }
