import Foundation
import FinanceCore

/// Retirement items say what they are in `ProjectedItem.RetirementKind`, so nothing reads it from their ids.
struct RetirementKindChecks {
    let today = Day(2026, 12, 7)

    /// The demo's plan: tax held back points at the item it's held from, each plan income carries its pension's terms, and
    /// each year's tax at April 30 the year after. The couple's: the partner's CPP and OAS are marked theirs.
    func kindsNameWhatTheyAre() {
        let demo = Demo.make(today: today)
        guard let plan = demo.resolvedRetirement, let p = demo.playProjection(today: today) else { return expect(false, "a plan") }
        let byID = Dictionary(p.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var held = 0, incomes = 0, taxes = 0
        for it in p.items {
            switch it.source.retirement {
            case .held?:
                held += 1
                let source = it.heldFrom.flatMap { byID[$0] }
                expect(source?.date == it.date && source?.accountID == it.accountID, "\(it.id) from \(it.heldFrom ?? "-")")
            case .planIncome(let partner, let taxable, let isPension)?:
                incomes += 1
                let pension = plan.pensions.first { it.name == $0.name }
                expect(pension?.taxable == taxable && pension?.isPension == isPension && !partner && it.amount > 0, it.id)
            case .tax(let year)?:
                taxes += 1
                expect(it.date == Day(year + 1, 4, 30), it.id)
            default: break
            }
        }
        expect(held > 0 && incomes > 0 && taxes > 0, "held \(held), incomes \(incomes), taxes \(taxes)")

        let couple = CoupleChecks()
        let pair = couple.household(couple.alex, couple.sam).data
        guard let pairPlan = pair.resolvedRetirement, let q = pair.playProjection(today: today) else {
            return expect(false, "a couple's plan")
        }
        let theirs = q.items.filter { $0.source.retirement?.isPartner == true }
        expect(theirs.contains { $0.source == .retirement(.cpp(partner: true)) && $0.name == pairPlan.partnerItem("CPP") }, "their CPP")
        expect(theirs.contains { $0.source == .retirement(.oas(partner: true)) && $0.name == pairPlan.partnerItem("OAS") }, "their OAS")
        expect(q.items.contains { $0.source == .retirement(.cpp(partner: false)) && $0.name == "CPP" }, "and your own")
    }
}

extension RetirementKindChecks: CheckList {
    static var checks: [Check] {
        [
            ("kindsNameWhatTheyAre", { RetirementKindChecks().kindsNameWhatTheyAre() }),
        ]
    }
}
