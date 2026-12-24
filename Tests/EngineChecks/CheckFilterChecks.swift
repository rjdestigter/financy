import Foundation

/// Which checks CHECKS picks out (#545): a text no check has in its name is found, so its run can't pass.
struct CheckFilterChecks {
    static let names = ["SetupChecks.first", "SetupChecks.second", "RaiseChecks.first", "PotChecks.empty"]

    private func included(_ value: String?) -> [String] { Self.names.filter(CheckFilter(value).includes) }
    private func unmatched(_ value: String?) -> [String] { CheckFilter(value).unmatched(in: Self.names) }

    func oneName() {
        expect(included("Setup") == ["SetupChecks.first", "SetupChecks.second"], "\(included("Setup"))")
        expect(included("PotChecks.empty") == ["PotChecks.empty"], "\(included("PotChecks.empty"))")
        expect(unmatched("Setup").isEmpty, "\(unmatched("Setup"))")
    }

    /// In the order of the checks, and once each, also when two texts pick out the same one.
    func severalNames() {
        for value in ["Raise,Setup", " Raise , Setup ", "Raise,,Setup,", "Setup,Raise,first"] {
            expect(included(value) == ["SetupChecks.first", "SetupChecks.second", "RaiseChecks.first"], "\(value): \(included(value))")
            expect(unmatched(value).isEmpty, "\(value): \(unmatched(value))")
        }
    }

    func noNameIsAllOfThem() {
        for value in [nil, "", " ", ",", " , "] {
            expect(included(value) == Self.names, "\(value ?? "not set"): \(included(value))")
            expect(unmatched(value).isEmpty, "\(value ?? "not set"): \(unmatched(value))")
        }
    }

    func namesThatMatchNothing() {
        expect(included("Setpu").isEmpty, "\(included("Setpu"))")
        expect(unmatched("Setpu") == ["Setpu"], "\(unmatched("Setpu"))")
        expect(unmatched("setup") == ["setup"], "capitals count: \(unmatched("setup"))")
        expect(unmatched("Setup, Setpu,Raise,Rasie") == ["Setpu", "Rasie"], "\(unmatched("Setup, Setpu,Raise,Rasie"))")
    }

    /// Wording other programs read: scripts/android-checks.sh takes a full run's last line whole.
    func lastLineSaysHowManyRan() {
        let all = CheckFilter(nil), some = CheckFilter("Raise, Setup")
        expect(all.lastLine(ran: 4, failures: 0) == "All checks passed (4 ran)", all.lastLine(ran: 4, failures: 0))
        expect(all.lastLine(ran: 4, failures: 2) == "2 failed (4 ran)", all.lastLine(ran: 4, failures: 2))
        expect(some.lastLine(ran: 3, failures: 0) == "Checks with “Raise” or “Setup” in their name passed (3 ran); the rest weren't run",
               some.lastLine(ran: 3, failures: 0))
        expect(some.lastLine(ran: 3, failures: 1) == "1 failed (3 ran)", some.lastLine(ran: 3, failures: 1))
    }
}

extension CheckFilterChecks: CheckList {
    static var checks: [Check] {
        [
            ("oneName", { CheckFilterChecks().oneName() }),
            ("severalNames", { CheckFilterChecks().severalNames() }),
            ("noNameIsAllOfThem", { CheckFilterChecks().noNameIsAllOfThem() }),
            ("namesThatMatchNothing", { CheckFilterChecks().namesThatMatchNothing() }),
            ("lastLineSaysHowManyRan", { CheckFilterChecks().lastLineSaysHowManyRan() }),
        ]
    }
}
