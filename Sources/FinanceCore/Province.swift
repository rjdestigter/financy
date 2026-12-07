import Foundation

/// The province or territory a household lives in. It decides which days are holidays (`Holidays`); pay, tax and
/// the retirement plan still use Alberta's rules for everyone (`rulesBuilt`).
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

    /// Pay, income tax and tax in retirement are worked out with this province's own rules. Only Alberta's are
    /// built so far; the others get Alberta's figures and are told so (`rulesNotice`).
    public var rulesBuilt: Bool { self == .alberta }

    /// What the pay calculator can be held against on a pay statement from here. Income tax only where the
    /// province's own rules are built; CPP and EI everywhere but Quebec, which has QPP, QPIP and its own EI rate.
    public var payChecks: [PayItemKind] {
        if self == .quebec { return [] }
        return rulesBuilt ? [.incomeTax, .cpp, .cpp2, .ei] : [.cpp, .cpp2, .ei]
    }

    /// What to say beside pay, tax and the plan when the province's own rules aren't built. Nil for Alberta.
    public var rulesNotice: String? {
        switch self {
        case .alberta: nil
        case .quebec:
            "Pay and tax are worked out with Alberta's rules for now. Quebec's own tax return, QPP and QPIP aren't built yet, so your real figures will differ, and by more than in other provinces."
        default:
            "Pay and tax are worked out with Alberta's rules for now. \(name)'s own tax rates and credits aren't built yet, so your real figures will differ."
        }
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
