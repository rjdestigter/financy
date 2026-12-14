import Foundation
import FinanceCore

/// The forecast's steps called on their own, with figures worked out by hand. Made-up households only, in Alberta.
struct ForecastStepChecks {
    let cards = CardForecastChecks()

    /// What's still to come on a Visa: $300.00 bought on the 10th of each month and $50.00 cash back on the 12th, from
    /// Mon 3 May 2027 (`CardPayments.moves`, from a forecast where nothing pays the card).
    func visaMoves(_ today: Day, owed: Cents) -> (visa: Account, cheq: Account, moves: [ProjectedItem]) {
        let cheq = cards.chequing(today)
        let visa = cards.card("Visa", nil, owed: owed, asOf: today, from: cheq)
        let buys = cards.monthly("Groceries", 30_000, day: 10, from: today, on: visa)
        let back = cards.monthly("Cash back", 5_000, day: 12, from: today, on: visa, .income)
        let p = ProjectionEngine.project(cards.household([cheq, visa], rules: [buys, back]), today: today, months: 3)
        return (visa, cheq, CardPayments.moves(onto: visa.id, in: p.items))
    }

    /// Paid in full (statement day 20, due day 15), owing nothing on Mon 3 May 2027. The May 20 statement is
    /// $300.00 − $50.00 = $250.00, less the $50.00 back on Jun 12 before it's paid: $200.00 on Tue 15 Jun. The June 20
    /// one is $250.00 plus the $50.00 carried, less Jul 12's $50.00: $250.00 on Thu 15 Jul. July's is due Fri 13 Aug,
    /// after the end. Pay as you go (2 days), owing $45.00: $45.00 on Wed 5 May, $300.00 on Wed 12 May, then each
    /// $300.00 less the $50.00 back since: what's paid is what's owed and bought less what came back before the last buy.
    func cardPaymentsOnTheirOwn() {
        let today = Day(2027, 5, 3)
        let cal = BusinessCalendar(years: 2026...2028, settings: cards.household([]).settings)
        var (visa, cheq, moves) = visaMoves(today, owed: 0)
        expect(moves.count == 6 && moves.allSatisfy { $0.accountID == visa.id }, "\(moves.count) moves")
        visa.cardHabit = .statementInFull(statementDay: 20, dueDay: 15)
        visa.paidFrom = cheq.id
        let inFull = CardPayments.payments(card: visa, balance: 0, moves: moves, recorded: [], today: today, calendar: cal,
                                           through: Day(2027, 7, 31))
        expect(inFull.map(\.date) == [Day(2027, 6, 15), Day(2027, 7, 15)] && inFull.map(\.amount) == [-20_000, -25_000],
               "\(inFull.map { "\($0.date) \($0.amount)" })")
        expect(inFull.allSatisfy { $0.accountID == cheq.id && $0.toAccountID == visa.id && $0.source == .cardPayment(visa.id) })

        (visa, cheq, moves) = visaMoves(today, owed: 4_500)
        visa.cardHabit = .payAsYouGo(lagDays: 2)
        visa.paidFrom = cheq.id
        let asYouGo = CardPayments.payments(card: visa, balance: -4_500, moves: moves, recorded: [], today: today, calendar: cal,
                                            through: Day(2027, 8, 31))
        expect(asYouGo.map(\.date) == [Day(2027, 5, 5), Day(2027, 5, 12), Day(2027, 6, 14), Day(2027, 7, 12)]
               && asYouGo.map(\.amount) == [-4_500, -30_000, -25_000, -25_000], "\(asYouGo.map { "\($0.date) \($0.amount)" })")
        // Money in balances out: paid = owed + bought − cash back, but for the last $50.00, with nothing after it.
        let bought = moves.filter { $0.amount < 0 }.reduce(0) { $0 - $1.amount }
        let back = moves.filter { $0.amount > 0 }.reduce(0) { $0 + $1.amount }
        expect(-asYouGo.reduce(0) { $0 + $1.amount } == 4_500 + bought - (back - 5_000), "conserved")
    }

    /// PlanIncomeForecast on its own, for the couple with no inflation (`CoupleChecks`), from Mon 7 Dec 2026 through
    /// Mar 2027. Alex, 68, gets CPP from 65 at $15,000.00 a year, $1,250.00 on the 27th, and a $40,000.00 pension,
    /// $3,333.33 on the 25th. Sam waits for CPP until 70 and has no pension: only Sam's OAS. All into chequing.
    func planIncomesOnTheirOwn() {
        let c = CoupleChecks(), today = Day(2026, 12, 7)
        let d = c.household(c.alex, c.sam).data
        guard let plan = d.resolvedRetirement, let into = d.everydayAccount(plan) else { return expect(false, "a plan") }
        let items = PlanIncomeForecast.items(d, plan: plan, today: today, through: Day(2027, 3, 31))
        func paid(_ kind: ProjectedItem.RetirementKind) -> [String] {
            items.filter { $0.source == .retirement(kind) }.map { "\($0.date) \($0.amount)" }
        }
        expect(paid(.cpp(partner: false)) == ["2026-12-27 125000", "2027-01-27 125000", "2027-02-27 125000", "2027-03-27 125000"],
               "\(paid(.cpp(partner: false)))")
        let pension = ProjectedItem.RetirementKind.planIncome(partner: false, taxable: true, isPension: true)
        expect(paid(pension) == ["2026-12-25 333333", "2027-01-25 333333", "2027-02-25 333333", "2027-03-25 333333"], "\(paid(pension))")
        expect(paid(.cpp(partner: true)).isEmpty && paid(.oas(partner: true)).count == 4, "Sam: OAS only")
        expect(items.allSatisfy { $0.accountID == into.id && $0.amount > 0 && $0.date >= today && $0.date <= Day(2027, 3, 31) })
    }
}

extension ForecastStepChecks: CheckList {
    static var checks: [Check] {
        [
            ("cardPaymentsOnTheirOwn", { ForecastStepChecks().cardPaymentsOnTheirOwn() }),
            ("planIncomesOnTheirOwn", { ForecastStepChecks().planIncomesOnTheirOwn() }),
        ]
    }
}
