import Foundation
import FinanceCore

struct ProvinceChecks {
    /// A file saved before provinces were a setting opens as Alberta, which is what the app assumed then; a
    /// province you picked is kept when the file is saved and opened again.
    func olderFilesAreAlberta() throws {
        var data = Sample.make()
        data.settings.home = .ontario
        let saved = try JSONEncoder().encode(data)
        expect(try JSONDecoder().decode(AppData.self, from: saved).settings.home == .ontario, "the province is saved")

        var json = try JSONSerialization.jsonObject(with: saved) as! [String: Any]
        var settings = json["settings"] as! [String: Any]
        expect(settings["province"] as? String == "ON", "saved as the two-letter code")
        settings["province"] = nil
        json["settings"] = settings
        var old = try JSONDecoder().decode(AppData.self, from: JSONSerialization.data(withJSONObject: json))
        expect(old.settings.province == nil && old.settings.home == .alberta, "reads as Alberta before migrating")
        old.migrate()
        expect(old.settings.province == .alberta, "migrating writes Alberta in")
    }

    /// Every province and territory is there once, with a name, and only Alberta's pay and tax rules are built.
    func thirteenWithNames() {
        expect(Province.allCases.count == 13)
        expect(Set(Province.allCases.map(\.rawValue)).count == 13 && Set(Province.allCases.map(\.name)).count == 13)
        expect(Province.allCases.filter(\.isTerritory).count == 3)
        expect(Province.allCases.filter(\.rulesBuilt) == [.alberta])
        expect(Province.alberta.rulesNotice == nil)
        expect(Province.allCases.filter { $0 != .alberta }.allSatisfy { $0.rulesNotice?.contains("Alberta's rules") == true })
        expect(Province.quebec.rulesNotice?.contains("QPP") == true, "Quebec's notice names what's missing")
        expect(Settings().home == .alberta && Seed.blank(today: Day(2027, 1, 4)).settings.province == .alberta)
    }
}
