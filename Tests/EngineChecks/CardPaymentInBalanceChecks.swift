import Foundation
import FinanceCore

/// A card payment that the paying account's balance already counts (#416), on the made-up demo household written on
/// Mon Dec 7: the Visa's $1,798.83 statement is paid from Chequing on Fri Dec 11.
struct CardPaymentInBalanceChecks {
    let written = Day(2026, 12, 7)
    let paymentDay = Day(2026, 12, 11)
    let paid: Cents = -179_883

    func visaPayments(_ p: Projection, _ d: AppData) -> (items: [ProjectedItem], inBalance: [ProjectedItem]) {
        let visa = d.accounts.first { $0.name == "Rewards Visa" }!.id
        return (p.items.filter { $0.source == .cardPayment(visa) }, p.inBalance.filter { $0.source == .cardPayment(visa) })
    }

    /// Chequing's balance set to the forecast's own figure on the payment day, or the day after while the payment
    /// isn't recorded: the balance counts it, so the forecast doesn't take it out again.
    func balanceSetOnPaymentDay() {
        let d = Demo.make(today: written)
        let chequing = d.everydayAccount!.id
        for day in [paymentDay, paymentDay.adding(days: 1)] {
            let before = ProjectionEngine.project(d, today: day)
            let first = visaPayments(before, d).items.first
            expect(first?.date == day && first?.amount == paid, "\(day): before")
            let set = PaydayCheckInChecks.balanceSet(d, chequing, on: day)
            let after = ProjectionEngine.project(set, today: day)
            let v = visaPayments(after, set)
            expect(v.items.allSatisfy { $0.date > day } && v.inBalance.map(\.amount) == [paid] && v.inBalance[0].date == day,
                   "\(day): \(v.items.map { ($0.date, $0.amount) }) \(v.inBalance.map { ($0.date, $0.amount) })")
            expect(after.balance(chequing, on: day.adding(days: 1)) == before.balance(chequing, on: day.adding(days: 1)), "\(day)")
        }
    }

    /// With no balance set on the payment day, the forecast still pays the Visa on Dec 11: none at all, or one set the
    /// day before.
    func noBalanceOnPaymentDay() {
        let d = Demo.make(today: written)
        let dayBefore = PaydayCheckInChecks.balanceSet(d, d.everydayAccount!.id, on: paymentDay.adding(days: -1))
        for data in [d, dayBefore] {
            let v = visaPayments(ProjectionEngine.project(data, today: paymentDay), data)
            expect(v.items.first?.date == paymentDay && v.items.first?.amount == paid && v.inBalance.isEmpty,
                   "\(v.items.map { ($0.date, $0.amount) }) \(v.inBalance.map(\.id))")
        }
    }

    /// A statement paid late is judged by its due day: on Mon Dec 14 it's due Dec 11 and forecast for today. A balance
    /// as of Dec 11 counts it; one as of Dec 10 doesn't, nor one set later (Dec 13, today), with the card still owing it:
    /// it stays late (the owner, on #416). A balance set ahead of today takes a payment not due yet out.
    func lateAndAhead() {
        let d = Demo.make(today: written)
        let chequing = d.everydayAccount!.id
        let today = Day(2026, 12, 14)
        let late = visaPayments(ProjectionEngine.project(d, today: today), d).items.first
        expect(late?.date == today && late?.nominal == paymentDay && late?.isLate == true && late?.amount == paid,
               "\(String(describing: late))")
        for (asOf, counted) in [(paymentDay, true), (paymentDay.adding(days: -1), false), (paymentDay.adding(days: 2), false),
                                (today, false)] {
            var set = d
            let i = set.accounts.firstIndex { $0.id == chequing }!
            set.accounts[i].balanceDate = asOf
            let v = visaPayments(ProjectionEngine.project(set, today: today), set)
            let inBalance = v.inBalance.map { ($0.date, $0.amount, $0.isLate) }
            expect(counted ? v.items.allSatisfy { $0.date > today } && inBalance.count == 1 && inBalance[0] == (paymentDay, paid, false)
                           : v.items.first?.date == today && v.items.first?.isLate == true && inBalance.isEmpty,
                   "\(asOf): \(v.items.map(\.date)) \(inBalance)")
        }
        let ahead = PaydayCheckInChecks.balanceSet(d, chequing, on: paymentDay)
        let v = visaPayments(ProjectionEngine.project(ahead, today: paymentDay.adding(days: -1)), ahead)
        expect(v.items.allSatisfy { $0.date > paymentDay } && v.inBalance.isEmpty,
               "ahead: \(v.items.map(\.date)) \(v.inBalance.map(\.date))")
    }

    /// A late payment you moved is judged by the day you moved it to. On Mon Dec 14 the Visa's, due Dec 11, is moved to
    /// Thu Dec 17: a balance as of Dec 11 doesn't count it, and it leaves on Dec 17. On Dec 17, a balance as of that day
    /// counts it, though the forecast puts a late payment on today anyway; one as of Dec 16 doesn't. On Fri Dec 18, the
    /// move gone by, a balance as of Dec 17 still counts it; one as of Dec 16 still doesn't, so it's late, paid today.
    func movedLatePayment() {
        var d = Demo.make(today: written)
        let chequing = d.everydayAccount!.id
        let visa = d.accounts.first { $0.name == "Rewards Visa" }!.id
        let moved = Day(2026, 12, 17)
        guard case .success = d.moveCardPayment(card: visa, key: .statement(closing: Day(2026, 11, 18)), to: moved,
                                                today: Day(2026, 12, 14)) else { return expect(false, "not moved") }
        func visaOn(_ today: Day, balanceAsOf: Day) -> (items: [ProjectedItem], inBalance: [ProjectedItem]) {
            var set = d
            let i = set.accounts.firstIndex { $0.id == chequing }!
            set.accounts[i].balanceDate = balanceAsOf
            return visaPayments(ProjectionEngine.project(set, today: today), set)
        }
        let early = visaOn(Day(2026, 12, 14), balanceAsOf: paymentDay)
        expect(early.items.first?.date == moved && early.items.first?.amount == paid && early.inBalance.isEmpty,
               "Dec 14: \(early.items.map(\.date)) \(early.inBalance.map(\.date))")
        let on = visaOn(moved, balanceAsOf: moved)
        expect(on.items.allSatisfy { $0.date > moved } && on.inBalance.map { ($0.date, $0.amount) }.elementsEqual([(moved, paid)], by: ==),
               "Dec 17: \(on.items.map(\.date)) \(on.inBalance.map(\.date))")
        let before = visaOn(moved, balanceAsOf: moved.adding(days: -1))
        expect(before.items.first?.date == moved && before.inBalance.isEmpty, "Dec 16: \(before.items.map(\.date))")
        let after = moved.adding(days: 1)
        let next = visaOn(after, balanceAsOf: moved)
        expect(next.items.allSatisfy { $0.date > after }
               && next.inBalance.map { ($0.date, $0.amount) }.elementsEqual([(moved, paid)], by: ==),
               "Dec 18: \(next.items.map(\.date)) \(next.inBalance.map(\.date))")
        let stillOwed = visaOn(after, balanceAsOf: moved.adding(days: -1)).items.first
        expect(stillOwed?.date == after && stillOwed?.isLate == true && stillOwed?.amount == paid,
               "Dec 18: \(String(describing: stillOwed))")
    }

    /// The card side agrees (#475): with Chequing's balance set on Fri Dec 11, or the day after, the Visa's forecast has the
    /// $1,798.83 statement paid, as with nothing set: it owes $2,728.20 on Dec 11 and $2,758.48 on Dec 12, not $1,798.83 more.
    func cardSideCountsIt() {
        let d = Demo.make(today: written)
        let chequing = d.everydayAccount!.id
        let visa = d.accounts.first { $0.name == "Rewards Visa" }!.id
        for (day, owes) in [(paymentDay, Cents(-272_820)), (paymentDay.adding(days: 1), Cents(-275_848))] {
            let plain = ProjectionEngine.project(d, today: day)
            let set = ProjectionEngine.project(PaydayCheckInChecks.balanceSet(d, chequing, on: day), today: day)
            expect(plain.balance(visa, on: day) == owes && set.balance(visa, on: day) == owes,
                   "\(day): \(String(describing: plain.balance(visa, on: day))) \(String(describing: set.balance(visa, on: day)))")
        }
    }

    /// Setting Chequing's balance to the forecast's own figure on the payment day, or the day after, moves no account's
    /// forecast from that day on: the payment leaves Chequing once and reaches the Visa once.
    func countedOnceOnBothSides() {
        let d = Demo.make(today: written)
        let chequing = d.everydayAccount!.id
        for day in [paymentDay, paymentDay.adding(days: 1)] {
            let before = ProjectionEngine.project(d, today: day)
            let set = PaydayCheckInChecks.balanceSet(d, chequing, on: day)
            let after = ProjectionEngine.project(set, today: day)
            for a in d.accounts {
                let moved = (0...62).map { day.adding(days: $0) }.filter { after.balance(a.id, on: $0) != before.balance(a.id, on: $0) }
                expect(moved.isEmpty, "\(day) \(a.name): \(moved.prefix(3))")
            }
        }
    }

    /// A late payment stays late on the card too: on Mon Dec 14, with Chequing's balance as of Dec 13, the Visa still owes
    /// its statement today and is paid by the late payment, as with no balance set; its balance today doesn't move.
    func lateStaysOwedOnTheCard() {
        let d = Demo.make(today: written)
        let chequing = d.everydayAccount!.id
        let visa = d.accounts.first { $0.name == "Rewards Visa" }!.id
        let today = Day(2026, 12, 14)
        for asOf in [paymentDay.adding(days: 1), Day(2026, 12, 13)] {
            let set = PaydayCheckInChecks.balanceSet(d, chequing, on: asOf)
            let p = ProjectionEngine.project(set, today: today), plain = ProjectionEngine.project(d, today: today)
            let late = visaPayments(p, set).items.first
            expect(late?.isLate == true && late?.date == today && late?.amount == paid, "\(asOf): \(String(describing: late))")
            expect(p.balance(visa, on: today) == plain.balance(visa, on: today), "\(asOf): \(String(describing: p.balance(visa, on: today)))")
        }
    }

    /// A balance dated ahead of today counts payments still to come, which reach the card on their day, not today: the
    /// Visa's balance today on Mon Dec 7, with Chequing's as of Jan 20, is what it owes, however far the forecast goes.
    func aheadLeavesTheCardToday() {
        var d = Demo.make(today: written)
        let chequing = d.everydayAccount!.id
        let visa = d.accounts.first { $0.name == "Rewards Visa" }!
        let i = d.accounts.firstIndex { $0.id == chequing }!
        d.accounts[i].balanceDate = Day(2027, 1, 20)
        let owed = ProjectionEngine.currentBalance(visa, d.transactions, today: written)
        let today = [1, 2, 3].map { ProjectionEngine.project(d, today: written, months: $0).daily[visa.id]?.first?.balance }
        expect(today.allSatisfy { $0 == owed }, "\(today) owed \(owed)")
    }
}

extension CardPaymentInBalanceChecks: CheckList {
    static var checks: [Check] {
        [
            ("balanceSetOnPaymentDay", { CardPaymentInBalanceChecks().balanceSetOnPaymentDay() }),
            ("noBalanceOnPaymentDay", { CardPaymentInBalanceChecks().noBalanceOnPaymentDay() }),
            ("lateAndAhead", { CardPaymentInBalanceChecks().lateAndAhead() }),
            ("movedLatePayment", { CardPaymentInBalanceChecks().movedLatePayment() }),
            ("cardSideCountsIt", { CardPaymentInBalanceChecks().cardSideCountsIt() }),
            ("countedOnceOnBothSides", { CardPaymentInBalanceChecks().countedOnceOnBothSides() }),
            ("lateStaysOwedOnTheCard", { CardPaymentInBalanceChecks().lateStaysOwedOnTheCard() }),
            ("aheadLeavesTheCardToday", { CardPaymentInBalanceChecks().aheadLeavesTheCardToday() }),
        ]
    }
}
