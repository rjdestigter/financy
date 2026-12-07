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
