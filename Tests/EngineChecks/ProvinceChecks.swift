import Foundation
import FinanceCore

struct ProvinceChecks {
    /// A file saved before provinces were a setting opens as Alberta, which is what the app assumed then; a
    /// province you picked is kept when the file is saved and opened again.
    func olderFilesAreAlberta() throws {
        var data = Sample.make()
        data.settings.home = .ontario
        let saved = try JSONEncoder().encode(data)
        expect(try JSONDecoder.dataFile().decode(AppData.self, from: saved).settings.home == .ontario, "the province is saved")

        var json = try JSONSerialization.jsonObject(with: saved) as! [String: Any]
        var settings = json["settings"] as! [String: Any]
        expect(settings["province"] as? String == "ON", "saved as the two-letter code")
        settings["province"] = nil
        json["settings"] = settings
        var old = try JSONDecoder.dataFile().decode(AppData.self, from: JSONSerialization.data(withJSONObject: json))
        expect(old.settings.province == nil && old.settings.home == .alberta, "reads as Alberta before migrating")
        old.migrate()
        expect(old.settings.province == .alberta, "migrating writes Alberta in")
    }

    /// Every province and territory is there once, with a name. Pay and tax are built for all but Quebec, and the
    /// retirement plan's tax for Alberta only.
    func thirteenWithNames() {
        expect(Province.allCases.count == 13)
        expect(Set(Province.allCases.map(\.rawValue)).count == 13 && Set(Province.allCases.map(\.name)).count == 13)
        expect(Province.allCases.filter(\.isTerritory).count == 3)
        expect(Province.allCases.filter { !$0.rulesBuilt } == [.quebec] && Province.allCases.filter { !$0.planRulesBuilt } == [.quebec])
        expect(Province.alberta.rulesNotice == nil && Province.alberta.planNotice == nil && Province.alberta.notices == nil)
        expect(Province.allCases.filter { $0 != .quebec }.allSatisfy { $0.rulesNotice == nil }, "pay and tax are their own")
        expect(Province.allCases.filter { $0 != .quebec }.allSatisfy { $0.planNotice == nil && $0.notices == nil }, "retirement is their own too")
        expect(Province.quebec.planNotice?.contains("retirement plan") == true && Province.quebec.notices?.contains("retirement plan") == true)
        expect(Province.quebec.rulesNotice?.contains("Alberta's rules") == true && Province.quebec.rulesNotice?.contains("Quebec's rates") == true,
               "Quebec's notice names what's missing and what isn't")
        expect(Settings().home == .alberta && Seed.blank(today: Day(2027, 1, 4)).settings.province == .alberta)
    }

    /// Alberta's days and their defaults for banks and payroll are the ones the app had when it knew only
    /// Alberta, so those files forecast the same.
    func albertaIsAsItWas() {
        let was: [(String, Bool, Bool)] = [
            ("new-year", true, true), ("family-day", true, true), ("good-friday", true, true), ("victoria-day", true, true),
            ("canada-day", true, true), ("heritage-day", true, false), ("labour-day", true, true),
            ("truth-reconciliation", false, true), ("thanksgiving", true, true), ("remembrance-day", true, true),
            ("christmas", true, true), ("boxing-day", true, true)
        ]
        let now = Holidays.holidays(2027, province: .alberta)
        expect(now.map(\.id) == was.map(\.0), "the same days in the same order")
        expect(now.map(\.bankClosed) == was.map(\.1) && now.map(\.noPayroll) == was.map(\.2), "the same defaults")
        expect(Holidays.holidays(2027) == now, "Alberta when no province is given")
    }

    /// The statutory days in each province and territory, as each one's employment standards list them.
    func statutoryDays2027() {
        let common = ["new-year", "good-friday", "canada-day", "labour-day", "christmas"]
        let more: [Province: [String]] = [
            .britishColumbia: ["family-day", "victoria-day", "civic-holiday", "truth-reconciliation", "thanksgiving", "remembrance-day"],
            .manitoba: ["family-day", "victoria-day", "truth-reconciliation", "thanksgiving"],
            .newBrunswick: ["family-day", "civic-holiday", "remembrance-day"],
            .newfoundlandAndLabrador: ["remembrance-day"],
            .northwestTerritories: ["victoria-day", "indigenous-peoples-day", "civic-holiday", "truth-reconciliation", "thanksgiving", "remembrance-day"],
            .novaScotia: ["family-day", "remembrance-day"],
            .nunavut: ["victoria-day", "nunavut-day", "civic-holiday", "truth-reconciliation", "thanksgiving", "remembrance-day"],
            .ontario: ["family-day", "victoria-day", "thanksgiving", "boxing-day"],
            .princeEdwardIsland: ["family-day", "truth-reconciliation", "remembrance-day"],
            .quebec: ["victoria-day", "fete-nationale", "thanksgiving"],
            .saskatchewan: ["family-day", "victoria-day", "civic-holiday", "thanksgiving", "remembrance-day"],
            .yukon: ["victoria-day", "indigenous-peoples-day", "discovery-day", "truth-reconciliation", "thanksgiving", "remembrance-day"]
        ]
        expect(more.count == 12, "every province but Alberta")
        for (p, ids) in more {
            let statutory = Set(Holidays.holidays(2027, province: p).filter(\.noPayroll).map(\.id))
            expect(statutory == Set(common + ids), "\(p.name): \(statutory.symmetricDifference(Set(common + ids)).sorted())")
        }
        let count = { (p: Province) in Holidays.holidays(2027, province: p).filter(\.noPayroll).count }
        expect(count(.britishColumbia) == 11 && count(.ontario) == 9 && count(.quebec) == 8 && count(.saskatchewan) == 10)
        expect(count(.newfoundlandAndLabrador) == 6 && count(.yukon) == 11 && count(.manitoba) == 9)
    }

    /// The dates of the days that only some provinces have, and their own names for shared ones.
    func dates2027() {
        func day(_ p: Province, _ id: String) -> Holiday? { Holidays.holidays(2027, province: p).first { $0.id == id } }
        expect(day(.manitoba, "family-day")?.date == Day(2027, 2, 15) && day(.manitoba, "family-day")?.name == "Louis Riel Day")
        expect(day(.novaScotia, "family-day")?.name == "Heritage Day" && day(.princeEdwardIsland, "family-day")?.name == "Islander Day")
        expect(day(.quebec, "family-day") == nil && day(.yukon, "family-day") == nil && day(.newfoundlandAndLabrador, "family-day") == nil)
        expect(day(.quebec, "easter-monday")?.date == Day(2027, 3, 29) && day(.quebec, "easter-monday")?.noPayroll == false)
        expect(day(.ontario, "easter-monday") == nil)
        expect(day(.quebec, "victoria-day")?.date == Day(2027, 5, 24) && day(.quebec, "victoria-day")?.name == "National Patriots' Day")
        expect(day(.yukon, "indigenous-peoples-day")?.date == Day(2027, 6, 21) && day(.nunavut, "indigenous-peoples-day") == nil)
        expect(day(.quebec, "fete-nationale")?.date == Day(2027, 6, 24))
        expect(day(.nunavut, "nunavut-day")?.date == Day(2027, 7, 9))
        expect(day(.britishColumbia, "civic-holiday")?.date == Day(2027, 8, 2) && day(.britishColumbia, "civic-holiday")?.name == "British Columbia Day")
        expect(day(.ontario, "civic-holiday")?.noPayroll == false && day(.ontario, "civic-holiday")?.bankClosed == true)
        expect(day(.quebec, "civic-holiday") == nil && day(.yukon, "civic-holiday") == nil)
        expect(day(.yukon, "discovery-day")?.date == Day(2027, 8, 16))
        expect(day(.manitoba, "truth-reconciliation")?.name == "Orange Shirt Day")
        // Christmas 2027 is a Saturday: it's taken on Monday, and Boxing Day on Tuesday.
        expect(day(.ontario, "christmas")?.observed == Day(2027, 12, 27) && day(.ontario, "boxing-day")?.observed == Day(2027, 12, 28))
        // Fête nationale 2028 is a Saturday.
        expect(Holidays.holidays(2028, province: .quebec).first { $0.id == "fete-nationale" }?.observed == Day(2028, 6, 26))
    }

    /// Banks close on the federal days everywhere, statutory in the province or not, and each province's list
    /// is in calendar order with no day twice.
    func banksCloseOnFederalDays() {
        let federal = ["new-year", "good-friday", "victoria-day", "canada-day", "labour-day", "truth-reconciliation",
                       "thanksgiving", "remembrance-day", "christmas", "boxing-day"]
        for p in Province.allCases {
            let list = Holidays.holidays(2027, province: p)
            expect(list.map(\.date) == list.map(\.date).sorted(), "\(p.name) in order")
            expect(Set(list.map(\.id)).count == list.count, "\(p.name) has no day twice")
            for id in federal where !(p == .alberta && id == "truth-reconciliation") {
                expect(list.first { $0.id == id }?.bankClosed == true, "\(p.name) \(id)")
            }
            // A day that isn't statutory says so.
            expect(list.filter { !$0.noPayroll }.allSatisfy { !$0.note.isEmpty }, "\(p.name) notes")
        }
    }

    /// The business calendar, which decides when pay and payments move, uses the province in Settings, and a
    /// holiday you've changed by hand stays changed.
    func calendarFollowsTheProvince() {
        func calendar(_ p: Province, _ overrides: [String: HolidayOverride] = [:]) -> BusinessCalendar {
            BusinessCalendar(years: 2027...2027, settings: Settings(holidayOverrides: overrides, province: p))
        }
        let familyDay = Day(2027, 2, 15), feteNationale = Day(2027, 6, 24), boxingObserved = Day(2027, 12, 28)
        expect(!calendar(.ontario).isBusinessDay(familyDay, .payroll) && !calendar(.ontario).isBusinessDay(familyDay, .bank))
        expect(calendar(.quebec).isBusinessDay(familyDay, .payroll) && calendar(.quebec).isBusinessDay(familyDay, .bank))
        expect(!calendar(.quebec).isBusinessDay(feteNationale, .payroll) && calendar(.ontario).isBusinessDay(feteNationale, .payroll))
        expect(!calendar(.ontario).isBusinessDay(boxingObserved, .payroll) && calendar(.britishColumbia).isBusinessDay(boxingObserved, .payroll))
        expect(!calendar(.britishColumbia).isBusinessDay(boxingObserved, .bank), "banks still close")
        // Pay due on Family Day moves to the Friday before in Ontario and stays put in Quebec.
        expect(calendar(.ontario).adjust(familyDay, .before, .payroll) == Day(2027, 2, 12))
        expect(calendar(.quebec).adjust(familyDay, .before, .payroll) == familyDay)
        expect(calendar(.ontario).reason(familyDay) == "Family Day" && calendar(.manitoba).reason(familyDay) == "Louis Riel Day")
        let gives = calendar(.britishColumbia, ["boxing-day": HolidayOverride(bank: nil, payroll: true)])
        expect(!gives.isBusinessDay(boxingObserved, .payroll), "your own change wins")
    }

    /// Nova Scotia's Remembrance Day is always November 11. In a year it falls on a weekend, banks may take the
    /// Monday, but payroll has no other day off for it, so pay dated that Monday stays put. Elsewhere the Monday
    /// is given instead.
    func novaScotiaRemembranceDayStaysOnItsDate() {
        func calendar(_ p: Province, _ year: Int) -> BusinessCalendar {
            BusinessCalendar(years: year...year, settings: Settings(province: p))
        }
        func day(_ p: Province, _ year: Int) -> Holiday? { Holidays.holidays(year, province: p).first { $0.id == "remembrance-day" } }
        // 2028: a Saturday. 2029: a Sunday.
        for (year, monday) in [(2028, Day(2028, 11, 13)), (2029, Day(2029, 11, 12))] {
            let ns = calendar(.novaScotia, year)
            expect(day(.novaScotia, year)?.observed == monday && day(.novaScotia, year)?.payrollDay == nil, "\(year): no payroll day")
            expect(ns.isBusinessDay(monday, .payroll), "\(year): payroll works the Monday")
            expect(!ns.isBusinessDay(monday, .bank), "\(year): banks take the Monday")
            expect(ns.adjust(monday, .before, .payroll) == monday, "\(year): pay dated the Monday stays")
            expect(ns.adjust(monday, .before, .bank) == monday.adding(days: -3), "\(year): a payment moves to the Friday")
            // British Columbia gives the Monday.
            expect(day(.britishColumbia, year)?.payrollDay == monday && !calendar(.britishColumbia, year).isBusinessDay(monday, .payroll))
        }
        // 2027: a Thursday, so it's the day off for both.
        let weekday = Day(2027, 11, 11)
        expect(day(.novaScotia, 2027)?.payrollDay == weekday)
        expect(!calendar(.novaScotia, 2027).isBusinessDay(weekday, .payroll) && !calendar(.novaScotia, 2027).isBusinessDay(weekday, .bank))
        // Every other day, in every province, is still taken on the day it's observed.
        for p in Province.allCases {
            for h in Holidays.holidays(2028, province: p) + Holidays.holidays(2029, province: p)
            where !(p == .novaScotia && h.id == "remembrance-day") {
                expect(h.payrollDay == h.observed, "\(p.name) \(h.id)")
            }
        }
    }
}

extension ProvinceChecks: CheckList {
    static var checks: [Check] {
        [
            ("olderFilesAreAlberta", { try ProvinceChecks().olderFilesAreAlberta() }),
            ("thirteenWithNames", { ProvinceChecks().thirteenWithNames() }),
            ("albertaIsAsItWas", { ProvinceChecks().albertaIsAsItWas() }),
            ("statutoryDays2027", { ProvinceChecks().statutoryDays2027() }),
            ("dates2027", { ProvinceChecks().dates2027() }),
            ("banksCloseOnFederalDays", { ProvinceChecks().banksCloseOnFederalDays() }),
            ("calendarFollowsTheProvince", { ProvinceChecks().calendarFollowsTheProvince() }),
            ("novaScotiaRemembranceDayStaysOnItsDate", { ProvinceChecks().novaScotiaRemembranceDayStaysOnItsDate() }),
        ]
    }
}
