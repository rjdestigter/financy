import Foundation
import FinanceCore

/// The Budget's until-payday line: what goes out before payday that's already counted, said with "goes" and "is"
/// when there's one thing and "go" and "are" when there are more, savings included.
struct UntilPaydayWordingChecks {
    func say(_ bills: [(name: String, amount: Cents)], savings: Cents = 0) -> String {
        UntilPayday.alreadyCounted(bills: bills, toSavings: savings)
    }
    /// Each shape of the list, from nothing to more bills than it names.
    func eachCase() {
        let rent = (name: "Rent", amount: Cents(180_000)), phone = (name: "Phone", amount: Cents(5_500))
        // The Mac's own way of writing $1,800 (a space in fr_CA), as the line uses.
        let r = Money.format(rent.amount, decimals: false)
        let cases: [(String, String)] = [
            (say([]), "Nothing fixed goes out before then."),
            (say([], savings: 0), "Nothing fixed goes out before then."),
            (say([phone]), "Phone ($55) goes out before then and is already counted."),
            (say([], savings: 80_000), "The $800 to savings goes out before then and is already counted."),
            (say([rent, phone]), "Rent (\(r)) and Phone ($55) go out before then and are already counted."),
            (say([phone], savings: 20_000), "Phone ($55) and the $200 to savings go out before then and are already counted."),
            (say([rent, phone], savings: 20_000),
             "Rent (\(r)), Phone ($55) and the $200 to savings go out before then and are already counted."),
            (say([rent, phone, (name: "Internet", amount: 9_000)]),
             "Rent (\(r)) and Phone ($55) go out before then and are already counted."),
        ]
        for (said, want) in cases { expect(said == want, said) }
    }
}

extension UntilPaydayWordingChecks: CheckList {
    static var checks: [Check] {
        [
            ("eachCase", { UntilPaydayWordingChecks().eachCase() }),
        ]
    }
}
