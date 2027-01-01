import { Result } from "effect"
import { heldNamed, isHeldRead, isSameName, type Thing, type ThingKind, thingKinds, thingOf } from "../../../contexts/investments/index.ts"
import { nameKey } from "../../../shared-kernel/index.ts"
import { type NotDealt, refuse } from "../../dealing.ts"
import { checkTrade, limitsSay, limitsWords, type TradeChoices, tradeChoices, tradeIsNot } from "../../investments/trade-check.ts"
import { either, type Given, money, needed, oneOf, text } from "../arguments.ts"
import { type Asked, dollars, shows, tool } from "../tool.ts"

/* The Investments screen's check of a trade someone has in mind. It places nothing, and what it says is the screen's. */

const takes = {
  action: needed(oneOf(["buy", "sell"])),
  symbol: needed(text("Its symbol, like VEQT")),
  name: text("The company's or fund's name. Only needed when a symbol can mean more than one"),
  kind: oneOf(thingKinds, "What it is: fund is an ETF, company one company's shares. Needed for something the person doesn't hold"),
  currency: oneOf(["CAD", "USD"], "What it trades in. Needed for something the person doesn't hold"),
  amount: needed(money("About how much, in Canadian dollars")),
  account: text("The name of the Wealthsimple account it would be in. Needed when they trade in more than one"),
  paid_from: text("To buy with money from another account, the name of that account in Financy. Left out, it's money that's in the Wealthsimple account already")
}
type Sent = Given<typeof takes>

const thingSent = ({ household: h }: Asked, { action, currency, kind, name, symbol }: Sent, into: TradeChoices["accounts"][number]): Result.Result<Thing, NotDealt> => {
  // What's sold is what's held in that account, in the currency it's held in there.
  const link = h.investments.wealthsimple, from = link && action === "sell" ? { ...link, holdings: (link.holdings ?? []).filter((x) => x.accountID === into.account.id) } : link
  const held = from ? heldNamed(from, symbol).map(thingOf) : [], all = name === undefined ? held : held.filter((t) => isSameName(name, t.name ?? "")), fit = all.length > 1 && currency !== undefined ? all.filter((t) => t.currency === currency) : all, [one] = fit
  if (all.length > 1 && fit.length !== 1) return refuse(`They hold more than one thing with the symbol ${symbol}: ${either(all.map((t) => `${t.name} (${t.currency})`))}. ${new Set(all.map((t) => t.currency)).size === all.length ? "Say which by its `currency`." : "Say which by its `name`."}`)
  // It can be bought on another exchange than it's held on, but there the symbol can be another company's.
  if (one && action === "buy" && currency !== undefined && currency !== one.currency && name === undefined) return refuse(`They hold ${one.name} as ${one.symbol}, in ${one.currency}. In ${currency} that symbol can be another company's: say which is meant by its \`name\`.`)
  if (one) return Result.succeed({ ...one, currency: action === "buy" ? currency ?? one.currency : one.currency })
  if (action === "sell") return refuse(link && isHeldRead(link) ? `They don't hold ${symbol.toUpperCase()} in ${into.name}.` : `What's held in ${into.name} didn't come in with the last sync, so Financy can't tell whether ${symbol.toUpperCase()} is in it. The person can sync Wealthsimple first.`)
  const isMissing = (what: string) => refuse(`${symbol.toUpperCase()} isn't among what Financy knows they hold, so it needs \`${what}\`.`)
  return kind === undefined ? isMissing("kind") : currency === undefined ? isMissing("currency") : Result.succeed({ symbol: symbol.toUpperCase(), kind: kind satisfies ThingKind, currency, ...(name === undefined ? {} : { name }) })
}

const named = <A extends { readonly name: string }>(all: ReadonlyArray<A>, name: string, none: string, which: string): Result.Result<A, NotDealt> => {
  const fit = all.filter((a) => nameKey(a.name) === nameKey(name))
  return fit[0] && fit.length === 1 ? Result.succeed(fit[0]) : refuse(fit.length > 1 ? `More than one account is called ${name}. The person can rename one.` : `${none} ${which} ${either(all.map((a) => a.name))}.`)
}

const notes = [
  "These are facts from the person's own figures, for them to decide by. Explain what goes against it first, then what isn't certain. Don't recommend the trade or an amount, don't say what the price will do, and never take \"nothing goes against this\" as a reason to do it. Not trading is a fine outcome.",
  "stands: against breaks a limit of theirs, or something would run short; unknown means Financy can't tell; fine and fact go neither way. Financy places no trades. The person does that at Wealthsimple.",
  tradeIsNot
]

const check = (sent: Sent, asked: Asked) => Result.gen(function*() {
  const { dayOf, household: h, today } = asked, choices = tradeChoices(h)
  if (!choices) return yield* refuse("There's no Wealthsimple account in Financy that the person trades in themselves. They connect Wealthsimple on the Investments screen.")
  if (sent.amount <= 0) return yield* refuse("`amount` should be more than zero.")
  const into = sent.account === undefined && choices.accounts.length === 1 ? choices.accounts[0]! : sent.account === undefined
    ? yield* refuse(`It needs \`account\`: ${either(choices.accounts.map((a) => a.name))}.`) : yield* named(choices.accounts, sent.account, `They don't trade in an account called ${sent.account} themselves.`, "It can be")
  const thing = yield* thingSent(asked, sent, into)
  const from = sent.paid_from === undefined || sent.action === "sell" ? undefined : yield* named(choices.payers, sent.paid_from, `There's no account called ${sent.paid_from} to pay from.`, "It can be")
  const told = checkTrade(h, { way: sent.action, thing, amount: sent.amount, account: into.account, paidFrom: from?.id ?? "inside" }, today, dayOf)!
  return yield* shows({
    idea: { action: sent.action, ...thing, amount: dollars(sent.amount), account: into.name, ...(sent.action === "buy" ? { paidFrom: from?.name ?? `what's in ${into.name} already` } : {}) },
    answer: told.answer, checks: told.checks.map(({ says, stands, title }) => ({ stands, about: title, says })),
    limits: limitsWords(h.investments.limits), aboutLimits: `${limitsSay} Only the person can change them, on the Investments screen.`, notes: [...told.notes, ...notes]
  })
})

export const checkingATrade = { check_trade: tool("Checks an idea for buying or selling a stock, fund or crypto at Wealthsimple against the person's own limits and money, before they place it themselves: \"can I put $2,000 in SHOP?\", \"what happens if I sell half my VFV?\". Says what goes against it (their limit for one company, what they said they won't buy, not enough money in the account, the paying account dropping under its alert after the bills ahead, RRSP or TFSA room), what isn't known, the cost of changing dollars, and about how much of a sale is taxed. Use it whenever a trade comes up, instead of working it out. It places no trade, has no prices, and gives no advice on what to buy.", takes, check) }
