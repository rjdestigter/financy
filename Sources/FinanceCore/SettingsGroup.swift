import Foundation

/// The groups listed down the side of Settings, in order: what's used most is near the top.
public enum SettingsGroup: String, CaseIterable, Sendable {
    case accounts, alerts, categories, whereYouLive, assistants, data, look, about

    public var title: String {
        switch self {
        case .accounts: "Accounts"
        case .alerts: "Alerts and forecast"
        case .categories: "Categories"
        case .whereYouLive: "Where you live"
        case .assistants: "AI assistants"
        case .data: "Privacy and data"
        case .look: "Look and feel"
        case .about: "About Financy"
        }
    }

    /// Its sections, top to bottom.
    public var places: [SettingsPlace] { SettingsPlace.allCases.filter { $0.group == self } }

    /// The group to open on from the name saved on this Mac: the first one when there's none, or none by that name.
    public init(saved: String?) { self = saved.flatMap(Self.init(rawValue:)) ?? .accounts }
}

/// Every section of Settings, in the order its group shows them. The screen draws a group from this list, so a
/// section can't be left out of it.
public enum SettingsPlace: String, CaseIterable, Sendable {
    case accounts, wealthsimple
    case lowBalances, howFarAhead
    case categories
    case province, holidays
    case connectAssistant, assistantSwitches, assistantHistory
    case whoCanSee, dataFile, copies, startOver
    case appearance, menuBar, sidebar
    case about

    public var group: SettingsGroup {
        switch self {
        case .accounts, .wealthsimple: .accounts
        case .lowBalances, .howFarAhead: .alerts
        case .categories: .categories
        case .province, .holidays: .whereYouLive
        case .connectAssistant, .assistantSwitches, .assistantHistory: .assistants
        case .whoCanSee, .dataFile, .copies, .startOver: .data
        case .appearance, .menuBar, .sidebar: .look
        case .about: .about
        }
    }

    public var title: String {
        switch self {
        case .accounts: SettingsGroup.accounts.title
        case .wealthsimple: "Wealthsimple"
        case .lowBalances: "Low-balance alerts"
        case .howFarAhead: "How far ahead"
        case .categories: SettingsGroup.categories.title
        case .province: "Province"
        case .holidays: "Holidays"
        case .connectAssistant: "Connect an assistant"
        case .assistantSwitches: AssistantTools.allowHeading
        case .assistantHistory: "What assistants have done"
        case .whoCanSee: "Who can see your data"
        case .dataFile: "Where it's kept"
        case .copies: "Take a copy out"
        case .startOver: "Start over"
        case .appearance: "Appearance"
        case .menuBar: "Menu bar"
        case .sidebar: "Sidebar"
        case .about: SettingsGroup.about.title
        }
    }

    /// Named as its group is, so the group's own heading and line stand for it.
    public var sharesGroupHeading: Bool { title == group.title }

    /// How to say where it is: "Settings › Accounts › Wealthsimple".
    public var path: String { "Settings › " + group.title + (sharesGroupHeading ? "" : " › " + title) }
}

/// Everywhere in the app that opens Settings on something in particular, and the section it opens.
public enum LinkToSettings: String, CaseIterable, Sendable {
    /// Overview's and Cash flow's button when there's no account yet.
    case firstAccount
    /// An interest line in a forecast, which opens its account's rate.
    case accountRate
    /// "Change in Settings" beside the accounts in Plan.
    case planAccounts
    /// Investments, before Wealthsimple is connected.
    case connectWealthsimple
    /// "Edit categories" on Budget.
    case editCategories
    /// The notice on Pay and Plan that a province's own tax rules aren't built.
    case provinceRules
    /// Mortgage, before there's one: an assistant can set it up.
    case mortgageAssistant
    /// AI Assistants… in the app's menu.
    case assistantsMenu
    /// The way back from the Privacy page.
    case privacyBack

    public var place: SettingsPlace {
        switch self {
        case .firstAccount, .accountRate, .planAccounts: .accounts
        case .connectWealthsimple: .wealthsimple
        case .editCategories: .categories
        case .provinceRules: .province
        case .mortgageAssistant, .assistantsMenu: .connectAssistant
        case .privacyBack: .whoCanSee
        }
    }
}
