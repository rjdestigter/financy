import { Result } from "effect"
import { type Account, debtKinds, isDebt } from "../../../contexts/ledger/index.ts"
import { type AccountId, type EntryId, Money, nameKey } from "../../../shared-kernel/index.ts"
import type { HouseholdCommand } from "../../../contexts/household/index.ts"
import { refuse, together } from "../../dealing.ts"
import { isSpendingMoney } from "../../import-file.ts"
import { day, type Given, money, needed, oneOf, text } from "../arguments.ts"
import { answers, type Asked, did, tool } from "../tool.ts"
import { accountSent, accountWords, kindWords, statementKinds } from "../which-account.ts"
import { formatMoney, mediumDate } from "../words.ts"

/* An account with nothing in it yet, for one there's no statement of to hand. Its first statement or download gives it its balance, however old. */

const isMortgage = "A mortgage is set up from its statement with set_up_mortgage."
const kind = oneOf(statementKinds, "loan: a line of credit or a loan.")
const takes = {
  name: needed(text("What to call it, e.g. “Visa ••4567” or “Line of credit”."), "It needs the account's name, in `name`."),
  kind: needed({ ...kind, read: (sent, at) => (sent === "mortgage" ? Result.fail(isMortgage) : kind.read(sent, at)) }),
  lastDigits: text("The last four digits of the account or card number, when the person has them. Never the whole number: anything longer is refused."),
  balance: money("Dollars, when the person knows it. On a credit card or loan, the amount owed, positive. Leave it out when it isn't known."),
  balanceDate: day("yyyy-mm-dd, the day `balance` is as of. Today when left out.")
}

/** An account and what its files are known by. */
export const opening = (account: Account, digits: string | undefined, entry: EntryId): HouseholdCommand => together([
  { domain: "ledger", command: { kind: "openAccount", account, entry } },
  ...(digits === undefined ? [] : [{ domain: "importing", command: { kind: "link", link: { account: account.id, importKey: digits } } } as const])
])

const add = ({ balance, balanceDate, kind, lastDigits, name }: Given<typeof takes>, { fresh, household: h, today }: Asked) => Result.gen(function*() {
  // A longer one is refused rather than cut short, so that it isn't sent again. It isn't said back either.
  const digits = lastDigits?.replace(/\D/g, "") || undefined
  if (digits !== undefined && digits.length > 4) return yield* refuse("`lastDigits` takes only the last four digits of the number, never the whole number.")
  if (digits !== undefined && digits.length < 4) return yield* refuse("`lastDigits` should be the last four digits of the number.")
  if (balanceDate !== undefined && balance === undefined) return yield* refuse("`balanceDate` goes with `balance`: give both, or leave both out.")
  if (balanceDate !== undefined && balanceDate > today) return yield* refuse(`${mediumDate(balanceDate)} hasn't come yet (today is ${mediumDate(today)}). Check the year.`)
  const there = yield* accountSent(h, { name, kind, digits }, { name: "name", digits: "lastDigits" })
  if (there) {
    const how = nameKey(there.name) === nameKey(name) ? `called ${there.name}` : `ending in ${digits}`
    return yield* answers(`There's already a ${kindWords(kind)} account ${how} in the app: ${accountWords(there)}. Nothing was changed. Use that name with add_statement and the other tools${
      balance === undefined ? "" : ", and set_balance to change its balance"}.`)
  }
  const day = balanceDate ?? today, owes = debtKinds.has(kind)
  const account: Account = {
    id: fresh.id() as AccountId, name, kind, includeInCash: isSpendingMoney(kind),
    ...(balance === undefined ? { known: { amount: Money.zero, day }, waitingForBalance: true } : { known: { amount: owes ? Money.negate(balance) : balance, day, setAt: fresh.now } })
  }
  const others = h.ledger.accounts.filter((a) => a.kind === kind).map((a) => a.name), made = `Made the account ${accountWords(account)}`
  return yield* did(opening(account, digits, fresh.id() as EntryId), [
    balance === undefined ? `${made}, with no balance yet: it shows ${formatMoney(Money.zero)} until its first statement or download gives it one, whatever day that's as of.`
      : `${made}, ${formatMoney(balance)}${isDebt(account) ? " owed" : ""} as of ${mediumDate(day)}.`,
    digits === undefined ? "Later statements find it by its name." : "Later statements and downloads find it by its name or its last four digits.",
    ...(others.length === 0 ? [] : [`If it's really one that was already there (${others.join(", ")}), the person can undo this in the app.`])
  ].join(" "), `made the account ${accountWords(account)}.`)
})

export const addingAccounts = {
  add_account: tool("Makes one empty account: a bank account, credit card, line of credit or loan the person has no statement for to hand, such as a card the app only knows from its payments out of chequing. No transactions are added. Give its balance when the person knows it; without one it shows zero until its first statement (add_statement) or a download dropped on the app gives it one, even one that ends before today. Later statements and downloads find it by its name or the last four digits of its number. When an account with that name, or of that kind ending in those digits, is already in the app, nothing changes and the answer names it. Undone from the app's banner. A mortgage is set up with set_up_mortgage instead.", takes, add)
}
