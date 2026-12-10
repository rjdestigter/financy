import Foundation

// add_account: an account with nothing in it yet, for one the person has no statement for to hand, such as a card
// seen only as its payments out of chequing. Later statements and downloads find it by its name or the last four
// digits of its number, the way they find one add_statement made. With no balance given it waits for one: its
// first statement or download gives it its balance, whatever day that's as of.

extension AssistantTools {
    nonisolated(unsafe) static let accountTool: [String: Any] = [
        "name": "add_account",
        "description": "Makes one empty account: a bank account, credit card, line of credit or loan the person has no statement for to hand, such as a card the app only knows from its payments out of chequing. No transactions are added. Give its balance when the person knows it; without one it shows zero until its first statement (add_statement) or a download dropped on the app gives it one, even one that ends before today. Later statements and downloads find it by its name or the last four digits of its number. When an account with that name, or of that kind ending in those digits, is already in the app, nothing changes and the answer names it. Undone from the app's banner. A mortgage is set up with set_up_mortgage instead.",
        "inputSchema": [
            "type": "object",
            "required": ["name", "kind"],
            "properties": [
                "name": ["type": "string", "description": "What to call it, e.g. “Visa ••4567” or “Line of credit”."],
                "kind": ["type": "string", "enum": ReadStatement.kinds.map(\.rawValue), "description": "loan: a line of credit or a loan."],
                "lastDigits": ["type": "string", "description": "The last four digits of the account or card number, when the person has them. Never the whole number: anything longer is refused."],
                "balance": ["type": "number", "description": "Dollars, when the person knows it. On a credit card or loan, the amount owed, positive. Leave it out when it isn't known."],
                "balanceDate": ["type": "string", "description": "yyyy-mm-dd, the day `balance` is as of. Today when left out."]
            ] as [String: Any]
        ] as [String: Any]
    ]
}

extension AppData {
    mutating func assistantAddAccount(_ args: [String: Any], today: Day) throws -> AssistantResult {
        guard let name = (args["name"] as? String)?.trimmingCharacters(in: .whitespaces), !name.isEmpty else {
            throw AssistantError("It needs the account's name, in `name`. Nothing was added.")
        }
        let raw = args["kind"] as? String
        if raw == AccountKind.mortgage.rawValue {
            throw AssistantError("A mortgage is set up from its statement with set_up_mortgage. Nothing was added.")
        }
        guard let kind = raw.flatMap(AccountKind.init(rawValue:)), ReadStatement.kinds.contains(kind) else {
            throw AssistantError("`kind` should be one of \(ReadStatement.kinds.map(\.rawValue).joined(separator: ", ")). Nothing was added.")
        }
        var digits: String?
        if let given = (args["lastDigits"] as? String) ?? (args["lastDigits"] as? NSNumber)?.stringValue {
            // Only the end of the number is ever kept. A longer one is refused rather than cut short, so it isn't
            // sent again, and isn't said back.
            let numbers = given.filter(\.isNumber)
            if numbers.count > 4 {
                throw AssistantError("`lastDigits` takes only the last four digits of the number, never the whole number. Nothing was added.")
            }
            if !numbers.isEmpty {
                guard numbers.count == 4 else { throw AssistantError("`lastDigits` should be the last four digits of the number. Nothing was added.") }
                digits = numbers
            }
        }
        let given: Cents?
        if let b = args["balance"], !(b is NSNull) {
            guard let c = AppData.cents(b) else { throw AssistantError("`balance` should be in dollars, e.g. 1250.00. Nothing was added.") }
            given = c
        } else {
            given = nil
        }
        let asOf = try AppData.assistantDay(args["balanceDate"], "balanceDate")
        if asOf != nil, given == nil { throw AssistantError("`balanceDate` goes with `balance`: give both, or leave both out. Nothing was added.") }
        if let asOf, asOf > today {
            throw AssistantError("\(asOf.medium) hasn't come yet (today is \(today.medium)). Check the year. Nothing was added.")
        }

        func called(_ a: Account) -> String { "\(a.name) (\(a.kind.label.lowercased()))" }
        if let there = try existingAccount(named: name, kind: kind, lastDigits: digits, nameField: "name", digitsField: "lastDigits") {
            let how = Catalog.key(there.name) == Catalog.key(name) ? "called \(there.name)" : "ending in \(digits ?? "")"
            return AssistantResult(text: "There's already a \(kind.label.lowercased()) account \(how) in the app: \(called(there)). Nothing was changed. Use that name with add_statement and the other tools\(given == nil ? "" : ", and set_balance to change its balance").")
        }

        let debt = kind.isDebt
        let date = asOf ?? today
        var account = Account(name: name, kind: kind, balance: given.map { debt ? -$0 : $0 } ?? 0, balanceDate: date, importKey: digits)
        if given != nil { account.balanceSetAt = Date() } else { account.waitingForBalance = true }
        let others = accounts.filter { $0.kind == kind }.map(\.name)
        accounts.append(account)

        var text: String
        if let given {
            text = "Made the account \(called(account)), \(Money.format(given))\(debt ? " owed" : "") as of \(date.medium)."
        } else {
            text = "Made the account \(called(account)), with no balance yet: it shows \(Money.format(0)) until its first statement or download gives it one, whatever day that's as of."
        }
        text += digits == nil ? " Later statements find it by its name." : " Later statements and downloads find it by its name or its last four digits."
        if !others.isEmpty {
            text += " If it's really one that was already there (\(others.joined(separator: ", "))), the person can undo this in the app."
        }
        return AssistantResult(text: text, banner: "made the account \(called(account)).")
    }
}
