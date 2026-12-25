import Foundation
import FinanceCore

/// What the privacy page and Settings say each assistant tool may do.
struct AssistantReachChecks {
    /// Every tool has its plain words once, under the switch it's refused without, so the page leaves none out.
    func everyToolIsDescribed() {
        let tools = AssistantTools.list.compactMap { $0["name"] as? String }
        let described = AssistantTools.plainWords.map(\.tool)
        let (missing, extra) = (Set(tools).subtracting(described).sorted(), Set(described).subtracting(tools).sorted())
        expect(missing.isEmpty && extra.isEmpty, "missing \(missing), extra \(extra)")
        expect(described.count == Set(described).count, "a tool is described twice")
        for tool in tools {
            let reach = AssistantTools.reach(of: tool)
            switch AssistantSwitch(tool: tool) {
            case .reading?: expect(reach == .sees, tool)
            case .acting?: expect(reach == .changes, tool)
            case nil: expect(reach == .looks || reach == .adds, tool)
            }
        }
        expect(AssistantTools.plainWords(.changes).count == AssistantTools.actions.count)
        let sees = "see your accounts' balances, see what happened or is expected on any day, week or month, see a month's budget, see one transaction in full, see your retirement plan and its forecast, see your investments and how they've done, see your mortgage and when it's paid off, see your pay, pay days and pay statements, see where your money went, by category, payee and item and see your bills line by line, with your use and its price"
        expect(AssistantTools.sentence(.sees) == sees, AssistantTools.sentence(.sees))
    }
}

extension AssistantReachChecks: CheckList {
    static var checks: [Check] {
        [("everyToolIsDescribed", { AssistantReachChecks().everyToolIsDescribed() })]
    }
}
