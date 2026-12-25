import Foundation

// Asking the person in the app. When an assistant calls a tool that one of the two switches allows and that
// switch is off, the call is refused as before, showing and changing nothing, and the app asks the person, in its
// own window, whether to turn the switch on. The question and its answer are the app's: an assistant can't answer
// it, and what it turns on is the same switch Settings has. The refusal tells the assistant the person is being
// asked, so it can say so and try again once they've answered.

/// One of the two switches in Settings → AI assistants.
public enum AssistantSwitch: String, Sendable, CaseIterable {
    /// See balances, transactions and the budget (`AssistantTools.reading`, `Settings.claudeReads`).
    case reading
    /// Make the changes the person asks for (`AssistantTools.actions`, `Settings.claudeActs`).
    case acting

    /// The switch a tool needs, or nil when it needs neither.
    public init?(tool: String) {
        if AssistantTools.reading.contains(tool) { self = .reading }
        else if AssistantTools.actions.contains(tool) { self = .acting }
        else { return nil }
    }

    /// Its name, as Settings and the setup show it.
    public var name: String { self == .reading ? AssistantTools.readingSwitch : AssistantTools.actingSwitch }
}

extension Settings {
    public func allows(_ s: AssistantSwitch) -> Bool { (s == .reading ? claudeReads : claudeActs) == true }

    /// Turns a switch on or off. Off is stored as nil, as Settings' own toggles store it.
    public mutating func allow(_ s: AssistantSwitch, _ on: Bool) {
        switch s {
        case .reading: claudeReads = on ? true : nil
        case .acting: claudeActs = on ? true : nil
        }
    }
}

/// A refusal because a switch is off. Its text is the same as ever; the app also learns which switch it was.
public struct AssistantSwitchOff: LocalizedError, Sendable {
    public var which: AssistantSwitch
    public var message: String
    public var errorDescription: String? { message }
}

/// The app's question: an assistant asked for something a switch that's off would allow.
public struct AssistantAsk: Sendable, Equatable, Identifiable {
    public var which: AssistantSwitch
    /// The assistant's name as its app gave it (`AssistantClient.name`), nil when it gave none.
    public var who: String?
    /// The tool it called.
    public var tool: String
    /// When it asked.
    public var date: Date

    public init(which: AssistantSwitch, who: String?, tool: String, date: Date) {
        self.which = which; self.who = who; self.tool = tool; self.date = date
    }

    public var id: AssistantSwitch { which }

    /// What it asked to do, from the tool alone. Nothing the assistant sent with the call is shown, so it can't put
    /// words in the app's question.
    public var what: String {
        switch tool {
        case "get_balances": return "see your balances"
        case "get_calendar": return "see your calendar"
        case "get_budget": return "see your budget"
        case "get_retirement": return "see your retirement plan"
        case "get_investments": return "see your investments"
        case "get_mortgage": return "see your mortgage"
        case "get_pay": return "see your pay"
        case "get_spending": return "see where your money went"
        case "get_bills": return "see your bills"
        case "mark_paid": return "mark something as paid"
        case "skip_occurrence": return "skip something that's scheduled"
        case "categorize_transaction": return "file a transaction under a category"
        case "set_balance": return "set an account's balance"
        case "add_scheduled_item": return "add a scheduled payment"
        case "set_budget_plan": return "change a budget plan"
        case "cover_overspending": return "cover overspending on your budget"
        case "edit_scheduled_item": return "change something that's scheduled"
        case "record_raise": return "record a raise"
        case "record_transaction": return "record a transaction"
        case "close_budget_month": return "close a month on your budget"
        case "update_mortgage": return "change your mortgage"
        case "edit_transaction": return "change a transaction"
        case "add_payee_rule": return "add a rule that files transactions"
        case "manage_category": return "change your categories"
        case "get_transaction": return "see a transaction"
        case "update_transaction": return "change a transaction"
        case "delete_transaction": return "delete a transaction"
        case "rename_item", "merge_items", "delete_item", "add_written_as", "remove_written_as": return "change your item catalogue"
        default: return which == .reading ? "see your balances, transactions and budget" : "make a change"
        }
    }

    /// "Claude asked to see your balances."
    public var line: String { "\(AssistantClient.subject(who)) asked to \(what)." }

    /// What turning the switch on allows, for whom, and where to turn it off again. The name an assistant gives
    /// can't be checked, and the switch is for every assistant, so it says so.
    public func detail(_ settings: Settings) -> String {
        let allows = which == .reading
            ? "lets any assistant you connect see them. What it sees becomes part of your conversation with it, so it goes to its provider."
            : "lets any assistant you connect \(AssistantTools.sentence(.changes)) when you ask. Each change shows here with Undo, and nothing is paid or moved at your bank."
        let off = settings.setupPending == true
            ? "under “\(AssistantTools.allowHeading)” on the setup's assistant screen"
            : "in Settings → \(AssistantTools.settingsSection)"
        return "Turning on “\(which.name)” \(allows) You can turn it off again \(off)."
    }
}

/// The app's questions about the switches: one for each switch at most, until it's answered or lapses, and none
/// about a switch the person said Not now to lately.
public struct AssistantAsking: Sendable, Equatable {
    /// An unanswered question goes after this long: the conversation it came from has moved on.
    public static let lapse: TimeInterval = 15 * 60
    /// After Not now, that switch isn't asked about again for this long.
    public static let quiet: TimeInterval = 60 * 60

    private var asks: [AssistantAsk] = []
    private var declined: [AssistantSwitch: Date] = [:]

    public init() {}

    /// What the app did about a refusal, for the assistant.
    public enum Outcome: Sendable, Equatable {
        /// The person is being asked now.
        case asking
        /// They said Not now a little while ago, so they aren't asked again yet.
        case declinedLately

        /// Said after the refusal.
        public var note: String {
            switch self {
            case .asking:
                return "Financy is asking them now, in its own window, whether to turn it on: tell them, and try again once they say they have."
            case .declinedLately:
                return "Financy asked them a little while ago and they chose Not now, so it isn't asking again yet."
            }
        }
    }

    /// An assistant's call was refused because `which` is off: ask, unless the person said Not now to it lately.
    /// A newer call for the same switch takes the place of the one being asked about, where it is, so the other
    /// question doesn't move.
    public mutating func refused(_ tool: String, needing which: AssistantSwitch, by who: String?, at now: Date) -> Outcome {
        if let no = declined[which], now.timeIntervalSince(no) < Self.quiet { return .declinedLately }
        let ask = AssistantAsk(which: which, who: who, tool: tool, date: now)
        if let i = asks.firstIndex(where: { $0.which == which }) { asks[i] = ask } else { asks.append(ask) }
        return .asking
    }

    /// The questions to show now, in the order first asked: not lapsed, and about a switch that's still off.
    public func pending(at now: Date, _ settings: Settings) -> [AssistantAsk] {
        asks.filter { now.timeIntervalSince($0.date) < Self.lapse && !settings.allows($0.which) }
    }

    /// The person answered: Turn On (`allow`) or Not now.
    public mutating func answer(_ which: AssistantSwitch, allow: Bool, at now: Date) {
        asks.removeAll { $0.which == which }
        declined[which] = allow ? nil : now
    }

    /// Without the questions about a switch that's been turned on some other way (Settings, the setup), so one
    /// doesn't come back if it's turned off again; nil when there are none, so nothing is changed for nothing.
    public func settled(_ settings: Settings) -> AssistantAsking? {
        guard asks.contains(where: { settings.allows($0.which) }) else { return nil }
        var s = self
        s.asks.removeAll { settings.allows($0.which) }
        return s
    }
}
