import Foundation
import FinanceCore

/// Settings' groups, which section is in which, and where each link into Settings lands (issue #516).
struct SettingsGroupChecks {
    typealias G = SettingsGroup
    typealias P = SettingsPlace

    /// Going down the groups shows every section once, so no setting is out of reach and no group is empty.
    func everySectionIsInOneGroup() {
        let shown = G.allCases.flatMap(\.places)
        expect(shown.count == P.allCases.count && Set(shown) == Set(P.allCases), "shown \(shown.map(\.rawValue))")
        for g in G.allCases { expect(!g.places.isEmpty, "\(g.title) has nothing in it") }
    }

    /// What the one long page had, by the group it's in now: the everyday ones first.
    func groupsHoldWhatThePageHad() {
        expect(G.allCases == [.accounts, .alerts, .categories, .whereYouLive, .assistants, .data, .look, .about], "order \(G.allCases)")
        expect(G.accounts.places == [.accounts, .wealthsimple], "accounts \(G.accounts.places)")
        expect(G.alerts.places == [.lowBalances, .howFarAhead], "alerts \(G.alerts.places)")
        expect(G.categories.places == [.categories], "categories \(G.categories.places)")
        expect(G.whereYouLive.places == [.province, .holidays], "where you live \(G.whereYouLive.places)")
        expect(G.assistants.places == [.connectAssistant, .assistantSwitches, .assistantHistory], "assistants \(G.assistants.places)")
        expect(G.data.places == [.whoCanSee, .dataFile, .copies, .startOver], "data \(G.data.places)")
        expect(G.look.places == [.appearance, .menuBar, .sidebar], "look \(G.look.places)")
        expect(G.about.places == [.about], "about \(G.about.places)")
    }

    /// Every link into Settings lands in the group that has what it's about.
    func everyLinkLandsInItsGroup() {
        let lands: [LinkToSettings: G] = [
            .firstAccount: .accounts, .accountRate: .accounts, .planAccounts: .accounts, .connectWealthsimple: .accounts,
            .editCategories: .categories, .provinceRules: .whereYouLive, .mortgageAssistant: .assistants,
            .assistantsMenu: .assistants, .privacyBack: .data,
        ]
        for link in LinkToSettings.allCases {
            expect(lands[link] == link.place.group, "\(link.rawValue) lands on \(link.place.path)")
        }
        expect(LinkToSettings.connectWealthsimple.place == .wealthsimple && LinkToSettings.provinceRules.place == .province,
               "on the section, not only its group")
    }

    /// The app's messages and the assistants' answers name places by these paths, so they must read this way.
    func pathsNameThePlace() {
        expect(P.accounts.path == "Settings › Accounts", P.accounts.path)
        expect(P.categories.path == "Settings › Categories", P.categories.path)
        expect(P.wealthsimple.path == "Settings › Accounts › Wealthsimple", P.wealthsimple.path)
        expect(AssistantTools.settingsSection == P.assistantSwitches.group.title, "the switches' group is the one the refusals name")
        expect(Set(G.allCases.map(\.title)).count == G.allCases.count, "two groups with one name")
        for g in G.allCases { expect(Set(g.places.map(\.title)).count == g.places.count, "two sections with one name in \(g.title)") }
    }

    /// Settings opens on the group last looked at; the first time, or with a name it doesn't know, on Accounts.
    func opensOnTheLastGroup() {
        for g in G.allCases { expect(G(saved: g.rawValue) == g, "\(g.rawValue) read back as \(G(saved: g.rawValue))") }
        expect(G(saved: nil) == .accounts && G(saved: "gone") == .accounts, "nothing saved, or a name from another version")
    }
}

extension SettingsGroupChecks: CheckList {
    static var checks: [Check] {
        [
            ("everySectionIsInOneGroup", { SettingsGroupChecks().everySectionIsInOneGroup() }),
            ("groupsHoldWhatThePageHad", { SettingsGroupChecks().groupsHoldWhatThePageHad() }),
            ("everyLinkLandsInItsGroup", { SettingsGroupChecks().everyLinkLandsInItsGroup() }),
            ("pathsNameThePlace", { SettingsGroupChecks().pathsNameThePlace() }),
            ("opensOnTheLastGroup", { SettingsGroupChecks().opensOnTheLastGroup() }),
        ]
    }
}
