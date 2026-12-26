/*
 * What each registered account is for, and how people often choose. The same for everyone: it's given nothing about the
 * household, since advice that fits one person needs a registered adviser. It holds no figures.
 */

export const whichAccountFirst = {
  title: "Which account first?",
  summary: "What each account is for, and how people often choose between them.",
  opens: "Show what each account is for",
  folds: "Hide the explainer",
  accounts: [
    {
      name: "FHSA", fullName: "First Home Savings Account",
      purpose: "For buying your first home. What you put in lowers your income tax. What you take out to buy that home isn't taxed if you meet the account's conditions; other withdrawals are. Room only starts building once the account is open."
    },
    {
      name: "RRSP", fullName: "Registered Retirement Savings Plan",
      purpose: "For retirement. What you put in lowers your income tax now. What you take out is taxed as income, usually in retirement, when many people earn less."
    },
    {
      name: "TFSA", fullName: "Tax-Free Savings Account",
      purpose: "For any goal. What you put in doesn't lower your tax, but what it earns and what you take out isn't taxed. What you take out is added back to your room the next January."
    }
  ],
  rulesTitle: "How people often choose",
  rulesLead: "It mostly comes down to how much you earn and what the money is for.",
  rules: [
    "If buying a first home is a goal, many people start with an FHSA, since it lowers tax going in and, used for that home, isn't taxed coming out.",
    "On a lower income, many people start with a TFSA, since an RRSP saves less tax then.",
    "On a higher income, many people start with an RRSP, since it saves more tax now.",
    "Money you may need soon often goes in a TFSA, since taking it out costs no tax and the room comes back."
  ],
  notAdvice: "This is general information, not advice. It's the same for everyone and doesn't look at your figures. For advice on your own situation, talk to a registered adviser."
} as const
