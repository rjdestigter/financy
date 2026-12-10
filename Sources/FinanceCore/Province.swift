import Foundation

/// The province or territory a household lives in. It decides which days are holidays (`Holidays`) and whose
/// income tax comes off pay (`rulesBuilt`). The retirement plan still uses Alberta's rules for everyone
/// (`planRulesBuilt`).
public enum Province: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case alberta = "AB", britishColumbia = "BC", manitoba = "MB", newBrunswick = "NB"
    case newfoundlandAndLabrador = "NL", northwestTerritories = "NT", novaScotia = "NS", nunavut = "NU"
    case ontario = "ON", princeEdwardIsland = "PE", quebec = "QC", saskatchewan = "SK", yukon = "YT"

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .alberta: "Alberta"
        case .britishColumbia: "British Columbia"
        case .manitoba: "Manitoba"
        case .newBrunswick: "New Brunswick"
        case .newfoundlandAndLabrador: "Newfoundland and Labrador"
        case .northwestTerritories: "Northwest Territories"
        case .novaScotia: "Nova Scotia"
        case .nunavut: "Nunavut"
        case .ontario: "Ontario"
        case .princeEdwardIsland: "Prince Edward Island"
        case .quebec: "Quebec"
        case .saskatchewan: "Saskatchewan"
        case .yukon: "Yukon"
        }
    }

    /// The name as it reads after "in": "in the Northwest Territories", "in Ontario".
    public var nameInASentence: String {
        self == .northwestTerritories ? "the Northwest Territories" : name
    }

    public var isTerritory: Bool { self == .northwestTerritories || self == .nunavut || self == .yukon }

    /// Pay and income tax are worked out with this province's own rules (`ProvincialTables`). All are built but
    /// Quebec's, which gets Alberta's figures and is told so (`rulesNotice`).
    public var rulesBuilt: Bool { self != .quebec }

    /// Tax in retirement is worked out with this province's own rates and credits. Only Alberta's so far; the
    /// others are told so on the plan (`planNotice`).
    public var planRulesBuilt: Bool { self == .alberta }

    /// What the pay calculator can be held against on a pay statement from here. Income tax only where the
    /// province's own rules are built; CPP and EI everywhere but Quebec, which has QPP, QPIP and its own EI rate.
    public var payChecks: [PayItemKind] {
        if self == .quebec { return [] }
        return rulesBuilt ? [.incomeTax, .cpp, .cpp2, .ei] : [.cpp, .cpp2, .ei]
    }

    /// What to say beside pay and tax when the province's own rules aren't built. Nil everywhere but Quebec.
    public var rulesNotice: String? {
        rulesBuilt ? nil
            : "Pay and tax are worked out with Alberta's rules for now. Quebec's own tax return, QPP and QPIP aren't built yet, so your real figures will differ, and by more than in other provinces."
    }

    /// What to say on the retirement plan when its tax isn't worked out with the province's own rules.
    public var planNotice: String? {
        if planRulesBuilt { return nil }
        return self == .quebec
            ? "The retirement plan works out tax with Alberta's rules for now. Quebec's own tax return and QPP aren't built into it yet, so its tax figures will differ."
            : "The retirement plan works out tax with Alberta's rates and credits for now. \(name)'s own aren't built into it yet, so its tax figures will differ."
    }

    /// What the provincial tax counts beyond brackets and the basic, CPP and EI credits, as it follows "credits".
    public var taxExtras: String {
        switch self {
        case .alberta: ", and Alberta's supplemental credit"
        case .britishColumbia: ", and British Columbia's tax reduction for lower incomes"
        case .ontario: ", Ontario's surtax and health premium, and its tax reduction for lower incomes"
        case .manitoba: ", with Manitoba's basic amount phasing out from $200,000"
        default: ""
        }
    }

    /// Everything not yet built for this province, in a sentence or two; nil when everything is.
    public var notices: String? {
        let all = [rulesNotice, planNotice].compactMap { $0 }
        return all.isEmpty ? nil : all.joined(separator: " ")
    }
}

public extension Province {
    /// A guess at where someone lives from their Mac's time zone ("America/Edmonton"), to start the setup with.
    /// Nil when the zone isn't one of Canada's. A zone shared by two provinces goes to the one with more people:
    /// Toronto's covers most of Quebec too, Halifax's covers Prince Edward Island.
    static func guess(timeZone identifier: String) -> Province? {
        let zones: [String: Province] = [
            "America/St_Johns": .newfoundlandAndLabrador, "America/Goose_Bay": .newfoundlandAndLabrador,
            "America/Halifax": .novaScotia, "America/Glace_Bay": .novaScotia,
            "America/Moncton": .newBrunswick,
            "America/Blanc-Sablon": .quebec, "America/Montreal": .quebec,
            "America/Toronto": .ontario, "America/Nipigon": .ontario, "America/Thunder_Bay": .ontario,
            "America/Atikokan": .ontario, "America/Rainy_River": .ontario,
            "America/Winnipeg": .manitoba,
            "America/Regina": .saskatchewan, "America/Swift_Current": .saskatchewan,
            "America/Edmonton": .alberta,
            "America/Vancouver": .britishColumbia, "America/Dawson_Creek": .britishColumbia,
            "America/Fort_Nelson": .britishColumbia, "America/Creston": .britishColumbia,
            "America/Whitehorse": .yukon, "America/Dawson": .yukon,
            "America/Yellowknife": .northwestTerritories, "America/Inuvik": .northwestTerritories,
            "America/Iqaluit": .nunavut, "America/Pangnirtung": .nunavut, "America/Rankin_Inlet": .nunavut,
            "America/Resolute": .nunavut, "America/Cambridge_Bay": .nunavut,
        ]
        return zones[identifier]
    }
}
