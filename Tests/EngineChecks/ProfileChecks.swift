import Foundation
import FinanceCore

struct ProfileTests {
    func root() -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("finances-profiles-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    /// Your own profile stays where the data always was; others get their own folders, ids and Keychain items.
    func listCreateSwitchRemove() {
        let store = ProfileStore(root: root())
        expect(store.current.isDefault && store.dataURL("default") == store.root.appendingPathComponent("finances.json"))
        let demo = try! store.create(name: "Demo", data: Demo.make(today: Day(2026, 12, 5)), isDemo: true)
        let other = try! store.create(name: "Demo", data: Seed.blank(today: Day(2026, 12, 5)))
        let odd = try! store.create(name: "  Mom & Dad's / Budget ", data: Seed.blank(today: Day(2026, 12, 5)))
        expect(demo.id == "demo" && other.id == "demo-2" && odd.id == "mom-dad-s-budget" && odd.name == "Mom & Dad's / Budget", "\(demo.id) \(other.id) \(odd.id)")
        expect(store.folder("demo").path.hasSuffix("Profiles/demo") && (try? DataFile(url: store.dataURL("demo")).load()) != nil)
        expect(store.load().profiles.map(\.id) == ["default", "demo", "demo-2", "mom-dad-s-budget"])
        try! store.setCurrent("demo")
        expect(store.current.id == "demo" && store.current.demo)
        expect(ProfileStore.keychainAccount("default") == "session" && ProfileStore.keychainAccount("demo") == "session-demo")
        try! store.remove("demo")
        expect(store.current.isDefault && !FileManager.default.fileExists(atPath: store.folder("demo").path))
        try! store.remove("default")
        expect(store.load().profiles.first?.isDefault == true)
        try? FileManager.default.removeItem(at: store.root)
    }

    /// The demo and a new profile hold nothing from your data.
    func nothingOfYours() {
        let enc = JSONEncoder()
        for data in [Demo.make(today: Day(2026, 12, 5)), Seed.blank(today: Day(2026, 12, 5))] {
            let text = String(decoding: try! enc.encode(data), as: UTF8.self).lowercased()
            for word in ["acme robotics", "prairie mutual", "lifeguard", "north gas", "cableco", "metro mobile", "iron gym"] {
                expect(!text.contains(word), "found \(word)")
            }
        }
    }

    /// The demo looks lived in: filed history, pay statements, a split mortgage, investments, and a forecast.
    func demoIsRealistic() {
        let today = Day(2026, 12, 5)
        // Made twice, not handed out twice.
        let d = FinanceCore.Demo.make(today: today)
        let again = FinanceCore.Demo.make(today: today)
        expect(d.transactions.count == again.transactions.count && d.transactions.map(\.amount) == again.transactions.map(\.amount), "repeatable")
        expect(d.transactions.count > 1_500, "\(d.transactions.count) transactions")
        expect(d.transactions.allSatisfy { $0.date < today && $0.isFiled }, "unfiled: \(d.transactions.filter { !$0.isFiled }.prefix(3).map(\.payee))")
        expect(!d.transactions.contains(where: \.needsReview))
        let pays = d.transactions.filter { $0.ruleID == d.payroll?.ruleID }
        expect(pays.count >= 45 && pays.allSatisfy { $0.isSplit }, "\(pays.count) pays")
        expect((d.payroll?.statements.count ?? 0) >= 45)
        let mortgage = d.transactions.filter { $0.ruleID == d.mortgage?.paymentRuleID }
        expect(mortgage.count == 24 && mortgage.allSatisfy { $0.isSplit }, "\(mortgage.count) mortgage payments")
        expect(d.investmentPerformance(today: today).count >= 4 && !d.combinedHoldings().isEmpty && !d.managedPortfolios(today: today).isEmpty)
        expect(d.investmentIncome(year: 2026).dividends.values.reduce(0, +) > 0)
        expect(d.contributionRoom(year: 2026).tfsaContributions == 550_000)
        // Receipts: most shops are itemized, linked to the catalogue, and add up.
        let shops = d.transactions.filter { d.category($0.categoryID)?.name == "Groceries" }
        let itemized = shops.filter(\.isSplit)
        expect(Double(itemized.count) / Double(shops.count) > 0.8 && d.catalog.count >= 40, "\(itemized.count)/\(shops.count), \(d.catalog.count) items")
        expect(itemized.allSatisfy { $0.unassigned == 0 && $0.lines!.contains { $0.itemID != nil } })
        let milk = d.catalog.first { $0.name == "Milk 2% 4L" }!
        let paid = d.purchases(of: milk.id)
        expect(paid.count > 100 && Set(paid.map(\.payee)).count >= 4, "\(paid.count) milk")
        // Bills: three utilities with their bills, each payment split into its bill's lines.
        let billed = d.rules.filter(\.hasBill)
        expect(Set(billed.map(\.name)) == ["Enmax", "City of Calgary", "Telus"], "\(billed.map(\.name))")
        for r in billed {
            let pays = d.transactions.filter { $0.ruleID == r.id }
            expect((r.bills ?? []).count == pays.count && pays.count >= 22, "\(r.name): \((r.bills ?? []).count) bills, \(pays.count) payments")
            expect(pays.allSatisfy { $0.isSplit && -$0.amount == ($0.lines ?? []).reduce(0) { $0 + $1.amount } })
        }
        // Payees read like a statement written for people, not in capitals.
        let shouting = d.transactions.map(\.payee).filter { p in p.count > 4 && p == p.uppercased() && !["IKEA", "RONA"].contains(p) }
        expect(shouting.isEmpty, "\(Set(shouting))")
        let p = ProjectionEngine.project(d, today: today)
        let chequing = d.accounts.first { $0.kind == .chequing }!.id
        let low = (p.daily[chequing] ?? []).map(\.balance).min() ?? 0
        expect(low > 0, "the forecast goes below zero: \(low)")
    }
}

/// `swift run EngineChecks demo`: what the demo profile holds.
func demoReport() {
    let d = Demo.make(today: Day(2026, 12, 5))
    print("perf", d.investmentPerformance(today: Day(2026, 12, 5)).map { "\($0.name) \($0.value)" })
    print("holdings", d.combinedHoldings().count, "managed", d.managedPortfolios(today: Day(2026, 12, 5)).count)
    print("div", d.investmentIncome(year: 2026).dividends, "room", d.contributionRoom(year: 2026))
    let y = d.transactions.filter { $0.date.year == 2026 }
    var by: [String: Cents] = [:]
    for t in y where !t.isTransfer { by[d.category(t.categoryID)?.name ?? "-", default: 0] += t.amount }
    for (k, v) in by.sorted(by: { $0.value < $1.value }) { print(k, v / 100) }
    print("pay net", d.payroll!.statements.suffix(2).map { $0.net })
}

/// `swift run EngineChecks demo-bills`: what the bill screens will say about the demo.
func demoBillReport() {
    let today = Day(2026, 12, 5)
    let d = Demo.make(today: today)
    print("unlinked", d.unlinkedLines().map { "\($0.name) \($0.count)" })
    for r in d.rules where r.hasBill { print(r.name, r.rateChanges().map { "\($0.line) \($0.date) \($0.from) → \($0.to) /\($0.per)" }) }
}

struct RateScenarioTests {
    /// Without your own figures, the careful and hopeful rates follow from the expected one by kind of account.
    func defaults() {
        var inv = Account(name: "TFSA", kind: .investment, balance: 0, balanceDate: Day(2026, 1, 1))
        expect(inv.rate(.conservative) == nil && inv.rate(.expected) == nil)
        inv.interestRate = 0.06
        expect(inv.rate(.conservative) == 0.03 && inv.rate(.expected) == 0.06 && inv.rate(.optimistic) == 0.08)
        inv.interestRateLow = 0.045
        expect(inv.rate(.conservative) == 0.045)
        var sav = Account(name: "Savings", kind: .savings, balance: 0, balanceDate: Day(2026, 1, 1))
        sav.interestRate = 0.0175
        // A savings account earns its own rate in every forecast, even with old scenario figures saved on it.
        sav.interestRateLow = 0.0075
        expect(sav.rate(.conservative) == 0.0175 && sav.rate(.expected) == 0.0175 && sav.rate(.optimistic) == 0.0175, "savings keep their rate")
        expect(Account.defaultRate(.conservative, expected: 0.0175, kind: .savings) == 0.0175, "no grey figure for savings")
        var home = Account(name: "Home", kind: .asset, balance: 0, balanceDate: Day(2026, 1, 1))
        home.interestRate = 0.01
        expect(home.rate(.conservative) == -0.01 && home.rate(.optimistic) == 0.02)
    }

    /// The forecast grows less with conservative rates and more with optimistic ones; the setting picks the default.
    func forecastFollowsTheScenario() {
        let today = Day(2026, 12, 5)
        var d = Demo.make(today: today)
        func worth(_ p: Projection) -> Cents {
            d.accounts.filter { $0.kind.isValuedByHand || $0.kind.earns }.reduce(0) { $0 + (p.balance($1.id, on: p.through) ?? 0) }
        }
        let low = ProjectionEngine.project(d, today: today, months: 120, scenario: .conservative)
        let mid = ProjectionEngine.project(d, today: today, months: 120)
        let high = ProjectionEngine.project(d, today: today, months: 120, scenario: .optimistic)
        expect(mid.scenario == .expected && worth(low) < worth(mid) && worth(mid) < worth(high),
               "\(worth(low)) \(worth(mid)) \(worth(high))")
        let rrsp = d.accounts.first { $0.name == "RRSP" }!.id
        let item = low.items.first { $0.accountID == rrsp && $0.name == "Expected growth" }
        expect(item?.detail == "Conservative estimate at 2.5% a year", item?.detail ?? "none")
        d.settings.rateScenario = .optimistic
        expect(worth(ProjectionEngine.project(d, today: today, months: 120)) == worth(high))
        // Older files have no scenario and read as expected.
        let old = try! JSONDecoder().decode(Settings.self, from: Data(#"{"holidayOverrides":{},"extraDaysOff":[],"lookAheadDays":45,"projectionMonths":12}"#.utf8))
        expect(old.rateScenario == nil)
    }
}

extension ProfileTests: CheckList {
    static var checks: [Check] {
        [
            ("listCreateSwitchRemove", { ProfileTests().listCreateSwitchRemove() }),
            ("nothingOfYours", { ProfileTests().nothingOfYours() }),
            ("demoIsRealistic", { ProfileTests().demoIsRealistic() }),
        ]
    }
}

extension RateScenarioTests: CheckList {
    static var checks: [Check] {
        [
            ("defaults", { RateScenarioTests().defaults() }),
            ("forecastFollowsTheScenario", { RateScenarioTests().forecastFollowsTheScenario() }),
        ]
    }
}
