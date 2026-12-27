import { Result } from "effect"
import { isDebt } from "../../../contexts/ledger/index.ts"
import { type Cents, type EntryId, Money } from "../../../shared-kernel/index.ts"
import { groupsToday } from "../../account-view.ts"
import { refuse } from "../../dealing.ts"
import { type Given, money, needed, text } from "../arguments.ts"
import { accountNamed } from "../finding.ts"
import { answers, type Asked, did, mayRead, tool } from "../tool.ts"
import { formatMoney, mediumDate } from "../words.ts"

/* What an account shows right now, as the person reads it out. */

const takes = {
  account: needed(text("The account's name, as get_finance_context lists it."), "It needs the `account`'s name."),
  balance: needed(money("Dollars. For a debt, what's owed (positive)."), "It needs the `balance`, in dollars.")
}

const set = ({ account: name, balance }: Given<typeof takes>, asked: Asked) => Result.gen(function*() {
  const { fresh, household: h, today } = asked, a = yield* accountNamed(h, name), owes = isDebt(a), amount = owes ? Money.negate(balance) : balance
  if (a.kind === "mortgage" && balance < 0) return yield* refuse("A mortgage's `balance` is what's still owed, so it can't be below zero.")
  const now = groupsToday(h, today).flatMap((g) => g.accounts).find((x) => x.account.id === a.id)?.balance
  const shown = (c: Cents): string => (owes ? `${formatMoney(Money.negate(c))} owed` : formatMoney(c))
  // One that nobody gave a balance yet shows zero without having it: zero, said, is a balance.
  // One that's known from before today is known for today now, so an older statement doesn't take its place.
  if (amount === now && !a.waitingForBalance && a.known.setAt !== undefined && a.known.day === today && a.known.amount === amount) return yield* answers(`${a.name} already shows ${shown(amount)}. Nothing changed.`)
  return yield* did(
    { domain: "ledger", command: { kind: "setKnownBalance", account: a.id, known: { amount, day: today, setAt: fresh.now }, adjustment: fresh.id() as EntryId, today } },
    [
      `${a.name} ${amount === now ? "still" : "now"} shows ${shown(amount)}, as of today (${mediumDate(today)}).`, ...(now !== undefined && amount !== now && mayRead(asked) ? [`It showed ${shown(now)}.`] : []),
      ...(h.investments.links.some((l) => l.account === a.id) ? ["It's linked to Wealthsimple, so the next sync will replace this."] : [])
    ].join(" "), `set ${a.name} to ${shown(amount)}.`)
})

export const settingABalance = {
  set_balance: tool("Sets what an account shows right now: an investment's or a home's value, or a bank or card balance the user reads out. Everything up to now is taken as included, like the app's \"Update balance\". `balance` is in dollars; for a credit card, loan or mortgage it's the amount owed, as a positive number.", takes, set)
}
