import Foundation

// What the first-run setup lists when an assistant is doing the setup: each part of the household it can fill in,
// in words for the person, and whether it's there, waiting for them, or not there yet. It's made from the data as
// it stands, so it fills in as the assistant works. `SetupStatus` is the same ground in words for the assistant.

public struct SetupChecklist: Sendable, Equatable {
    public enum Mark: Sendable { case done, needsYou, notYet }

    /// The step of the setup where the person looks at a row that's waiting for them.
    public enum Review: Sendable { case province, regular }

    public struct Row: Identifiable, Sendable, Equatable {
        public var id: String
        public var title: String
        public var detail: String
        public var mark: Mark
        /// Set with `needsYou`: where they give their OK.
        public var review: Review?
    }

    public var rows: [Row]
    /// Nothing has been added yet: there's the province and nothing else.
    public var isWaiting: Bool
    /// There's an account, so there's a forecast to show.
    public var hasAccounts: Bool
    /// What repeats in the statements and isn't scheduled: the person ticks which to keep.
    public var regularWaiting: Bool
    /// The statements are still being looked through, so whether anything waits isn't known yet.
    public var regularLooking: Bool

    public func row(_ id: String) -> Row? { rows.first { $0.id == id } }
}

extension AppData {
    /// - Parameters:
    ///   - found: how many regular items the statements show that aren't scheduled; nil while that's being
    ///     worked out.
    ///   - provinceConfirmed: the person has been to the step that asks where they live.
    public func setupChecklist(today: Day, found: Int?, provinceConfirmed: Bool) -> SetupChecklist {
        func count(_ n: Int, _ one: String, _ many: String? = nil) -> String { "\(n) \(n == 1 ? one : many ?? one + "s")" }
        func list(_ names: [String]) -> String { names.joined(separator: ", ") }
        var rows: [SetupChecklist.Row] = []

        // Where they live: no tool sets it, so it's the app's guess until they've looked.
        let home = settings.home
        let guess = settings.setupPending == true && !provinceConfirmed
        rows.append(.init(id: "province", title: "Province",
                          detail: guess ? "\(home.name) is Financy's guess. It decides which days are holidays, so have a look."
                                        : "\(home.name)." + (home.rulesNotice.map { " " + $0 } ?? ""),
                          mark: guess ? .needsYou : .done, review: guess ? .province : nil))

        // Accounts, and the statements they were read from.
        let own = accountsInUse
        var accountsLine = "None yet. They're made from the statements you hand your assistant."
        if !own.isEmpty {
            accountsLine = "\(count(own.count, "account")): \(list(own.map(\.name)))."
            let imported = transactions.filter { $0.importHash != nil }
            if let oldest = imported.map(\.date).min(), let newest = imported.map(\.date).max() {
                accountsLine += " \(count(imported.count, "transaction")) from statements, \(oldest.medium) to \(newest.medium)."
            }
        }
        rows.append(.init(id: "accounts", title: "Accounts", detail: accountsLine, mark: own.isEmpty ? .notYet : .done))

        // What repeats: scheduled already, or found in the statements and waiting to be ticked.
        let regular = rulesStillRepeating(today: today)
        let scheduled = [count(regular.filter { $0.direction == .income }.count, "income"),
                         count(regular.filter { $0.direction == .expense }.count, "bill or payment", "bills and payments"),
                         count(regular.filter { $0.direction == .transfer }.count, "transfer")]
            .filter { !$0.hasPrefix("0 ") }.joined(separator: ", ")
        let waiting = (found ?? 0) > 0
        var repeats: String
        if waiting, let found {
            repeats = "\(found) found repeating in your statements" + (regular.isEmpty ? "." : ", besides \(scheduled) already scheduled.")
                + " Tick the ones to keep."
        } else if found == nil, !transactions.isEmpty {
            repeats = "Looking through your statements…" + (regular.isEmpty ? "" : " \(scheduled) scheduled so far.")
        } else if !regular.isEmpty {
            repeats = "\(scheduled) scheduled."
        } else {
            repeats = transactions.isEmpty ? "Nothing yet. Financy finds them in your statements."
                                           : "Nothing repeats in your statements yet. It takes a few months of them."
        }
        rows.append(.init(id: "regularItems", title: "Regular pay and bills", detail: repeats,
                          mark: waiting ? .needsYou : regular.isEmpty || (found == nil && !transactions.isEmpty) ? .notYet : .done,
                          review: waiting ? .regular : nil))

        // Pay.
        let jobs = [payroll].compactMap { $0 } + (otherJobs ?? [])
        let slips = jobs.reduce(0) { $0 + $1.statements.count }
        let pay = slips == 0 ? "No pay statement yet. One or two recent ones give exact take-home, tax, CPP and EI."
            : jobs.filter { !$0.statements.isEmpty }.map { job in
                "\(job.employer): \(count(job.statements.count, "pay statement"))" + (job.statements.map(\.payDate).max().map { ", the latest \($0.medium)" } ?? "")
            }.joined(separator: "; ") + "."
        rows.append(.init(id: "pay", title: "Your pay", detail: pay, mark: slips > 0 ? .done : .notYet))

        // Bills broken into their lines.
        let billers = rules.filter(\.hasBill)
        rows.append(.init(id: "bills", title: "Utility bills",
                          detail: billers.isEmpty ? "No bill yet. A recent one from each provider breaks it into its lines."
                                                  : "\(list(billers.map(\.name))): set up from \(billers.count == 1 ? "its bill" : "their bills").",
                          mark: billers.isEmpty ? .notYet : .done))

        // A mortgage, from its statement.
        rows.append(.init(id: "mortgage", title: "Mortgage",
                          detail: mortgage.map { m in
                              "Set up from its statement" + (account(m.payFromAccountID).map { ", paid from \($0.name)." } ?? ".")
                                  + " Its terms are on the Mortgage screen."
                          } ?? "None yet. Your mortgage statement gives what's owed, the rate and the payment. Skip it if you don't have one.",
                          mark: mortgage != nil ? .done : .notYet))

        return SetupChecklist(rows: rows,
                              isWaiting: own.isEmpty && rules.isEmpty && slips == 0 && mortgage == nil,
                              hasAccounts: !own.isEmpty, regularWaiting: waiting,
                              regularLooking: found == nil && !transactions.isEmpty)
    }
}
