import Foundation

/// One registered account in the "Which account first?" explainer: its short name, its full name, and what it's for.
public struct RegisteredAccountNote: Hashable, Sendable {
    public var name: String
    public var fullName: String
    public var purpose: String
}

/// The Room section's general explainer on what each registered account is for and how people often choose between them.
/// It takes no household figures and reads the same for everyone: advice fitted to one person needs a registered adviser.
public enum WhichAccountFirst {
    public static let title = "Which account first?"
    public static let summary = "What each account is for, and how people often choose between them."

    public static let accounts: [RegisteredAccountNote] = [
        RegisteredAccountNote(
            name: "FHSA", fullName: "First Home Savings Account",
            purpose: "For buying your first home. What you put in lowers your income tax. What you take out to buy that "
                + "home isn't taxed if you meet the account's conditions; other withdrawals are. Room only starts building "
                + "once the account is open."),
        RegisteredAccountNote(
            name: "RRSP", fullName: "Registered Retirement Savings Plan",
            purpose: "For retirement. What you put in lowers your income tax now. What you take out is taxed as income, "
                + "usually in retirement, when many people earn less."),
        RegisteredAccountNote(
            name: "TFSA", fullName: "Tax-Free Savings Account",
            purpose: "For any goal. What you put in doesn't lower your tax, but what it earns and what you take out "
                + "isn't taxed. What you take out is added back to your room the next January."),
    ]

    public static let rulesTitle = "How people often choose"
    public static let rulesLead = "It mostly comes down to how much you earn and what the money is for."
    /// General rules that depend on a person's situation, never on this household's figures.
    public static let rules: [String] = [
        "If buying a first home is a goal, many people start with an FHSA, since it lowers tax going in and, used for "
            + "that home, isn't taxed coming out.",
        "On a lower income, many people start with a TFSA, since an RRSP saves less tax then.",
        "On a higher income, many people start with an RRSP, since it saves more tax now.",
        "Money you may need soon often goes in a TFSA, since taking it out costs no tax and the room comes back.",
    ]

    public static let notAdvice = "This is general information, not advice. It's the same for everyone and doesn't look at "
        + "your figures. For advice on your own situation, talk to a registered adviser."

    /// Every line the explainer shows, in order.
    public static var allText: [String] {
        [title, summary] + accounts.flatMap { [$0.name, $0.fullName, $0.purpose] } + [rulesTitle, rulesLead] + rules + [notAdvice]
    }
}
