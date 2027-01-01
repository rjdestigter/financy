import { useId, useMemo, useState } from "react"
import { Button, Checkbox, Input, Label, TextField } from "react-aria-components"
import {
  avoidedNames, type Check, checkTrade, kindNames, limitsSay, limitsWords, type PaidFrom, setTradeLimits, type Stands, thingTyped, tradeChoices, type TradeCheck, type TradeChoices, type TradeIdea, tradeIsNot, tradeSays
} from "../application/investments/trade-check.ts"
import type { Household } from "../contexts/household/index.ts"
import { type Avoidable, avoidable, type ThingKind, thingKinds, type TradeLimits } from "../contexts/investments/index.ts"
import type { Day } from "../shared-kernel/index.ts"
import { AmountField, readAmount } from "./amount-and-day.tsx"
import { dealNow, send } from "./dealing.tsx"
import { Check as Fine, Info, Unmarked, Warning } from "./icons.tsx"
import { PercentOrNone } from "./in-place.tsx"
import { Section } from "./investment-parts.tsx"
import { useKept } from "./kept.ts"
import { useOpenSettings } from "./open-settings.ts"
import { Picker } from "./picker.tsx"
import { Segments } from "./plan-parts.tsx"
import { type Session, useServices } from "./services.ts"

/* Before you buy or sell: an idea for a trade, and what goes against it. Nothing is placed from here. */

interface Of { readonly household: Household; readonly session: Session; readonly today: Day }

const ways = [{ id: "buy", name: "Buy" }, { id: "sell", name: "Sell" }] as const
const currencies = [{ id: "CAD", name: "Canadian dollars" }, { id: "USD", name: "US dollars" }] as const
/** What isn't held yet. */
const another = "another"

interface Typed {
  readonly way: TradeIdea["way"]
  /** What's held, by Wealthsimple's id for it, or something else. */
  readonly what: string | undefined
  readonly symbol: string
  readonly kind: ThingKind
  readonly currency: (typeof currencies)[number]["id"]
  readonly amount: string
  readonly account: string | undefined
  readonly paidFrom: PaidFrom
}
const untyped: Typed = { way: "buy", what: undefined, symbol: "", kind: "company", currency: "CAD", amount: "", account: undefined, paidFrom: "inside" }

/** The idea once enough of it is there to check. What's gone since it was picked isn't. */
const ideaOf = (h: Household, { accounts, held, payers }: TradeChoices, t: Typed): TradeIdea | undefined => {
  const account = (accounts.find((a) => a.account.id === t.account) ?? accounts[0])?.account, read = readAmount(t.amount), picked = held.find((x) => x.id === t.what)
  const thing = picked ?? (t.what === another && t.way === "buy" && t.symbol.trim() !== "" ? thingTyped(h, t) : undefined)
  return account && thing && "amount" in read && read.amount > 0 ? { way: t.way, thing, amount: read.amount, account, paidFrom: payers.some((p) => p.id === t.paidFrom) ? t.paidFrom : "inside" } : undefined
}

const marks: Readonly<Record<Stands, { readonly Icon: typeof Info; readonly says: string }>> = {
  against: { Icon: Warning, says: "Against it" }, unknown: { Icon: Unmarked, says: "Not certain" }, fine: { Icon: Fine, says: "Fine" }, fact: { Icon: Info, says: "Worth knowing" }
}
const Line = ({ of: { says, stands, title } }: { readonly of: Check }) => {
  const { Icon, says: mark } = marks[stands]
  return <li className={stands}><Icon /><div><strong>{title}</strong><span className="unseen">, {mark}</span><p>{says}</p></div></li>
}

const Result = ({ of: { answer, checks, isAgainst, notes } }: { readonly of: TradeCheck }) => (
  <div className={isAgainst ? "trade-result warn" : "trade-result"}>
    <strong>{answer}</strong>
    <ul>{checks.map((c) => <Line key={c.id} of={c} />)}</ul>
    <p className="hint">{[...notes, tradeIsNot].join(" ")}</p>
  </div>
)

const Limits = ({ household, session }: Pick<Of, "household" | "session">) => {
  const [isOpen, setIsOpen] = useState(false), openSettings = useOpenSettings(), id = useId(), { limits = {} } = household.investments, { mostInOne, wontBuy = [] } = limits
  const save = (now: TradeLimits) => setTradeLimits(household, { ...(now.mostInOne === undefined ? {} : { mostInOne: now.mostInOne }), ...(now.wontBuy ? { wontBuy: now.wontBuy } : {}) })
  const turn = (kind: Avoidable, isOn: boolean) => dealNow(session, save({ ...limits, wontBuy: avoidable.filter((k) => (k === kind ? isOn : wontBuy.includes(k))) }))
  return (
    <>
      <div className="trade-limits"><span><strong>Your limits:</strong> {limitsWords(limits)}</span><Button className="link" aria-expanded={isOpen} {...(isOpen ? { "aria-controls": id } : {})} onPress={() => setIsOpen(!isOpen)}>{isOpen ? "Done" : "Change your limits"}</Button></div>
      {isOpen && (
        <div id={id}>
          <div className="trade-form">
            <PercentOrNone
              label="Most in one company (%)" hint="Of everything you've invested. Crypto and options too." placeholder="No limit" most={100} value={mostInOne}
              onSave={(to) => { const { mostInOne: _, ...others } = limits; return send(session, save(to === undefined ? others : { ...others, mostInOne: to })) }}
            />
            <div className="trade-wont" role="group" aria-label="Won't buy">
              <span aria-hidden="true">Won't buy</span>
              {avoidable.map((k) => <Checkbox key={k} className="checkbox" isSelected={wontBuy.includes(k)} onChange={(isOn) => turn(k, isOn)}><span className="box" aria-hidden="true" />{avoidedNames[k]}</Checkbox>)}
            </div>
          </div>
          <p className="hint">{limitsSay} <Button className="link" onPress={() => openSettings("tradeAlerts")}>Open low-balance alerts</Button></p>
        </div>
      )}
    </>
  )
}

const Form = ({ choices: { accounts, held, payers }, onType, typed }: { readonly choices: TradeChoices; readonly typed: Typed; readonly onType: (some: Partial<Typed>) => void }) => {
  const { account, amount, currency, kind, paidFrom, symbol, way, what } = typed, isBuying = way === "buy", into = accounts.find((a) => a.account.id === account) ?? accounts[0]!, read = readAmount(amount)
  const things = [...held.map((x) => ({ id: x.id, name: x.name === "" ? x.symbol : `${x.symbol}: ${x.name}` })), ...(isBuying ? [{ id: another, name: "Something you don't hold yet" }] : [])]
  return (
    <div className="trade-form">
      <Picker label={isBuying ? "What you'd buy" : "What you'd sell"} options={things} value={things.find((t) => t.id === what)?.id} onPick={(to) => onType({ what: to })} />
      {isBuying && what === another && (
        <>
          <TextField value={symbol} onChange={(to) => onType({ symbol: to })}><Label>Symbol</Label><Input className="input" placeholder="SHOP" /></TextField>
          <Picker label="What it is" options={thingKinds.map((id) => ({ id, name: kindNames[id] }))} value={kind} onPick={(to) => onType({ kind: to })} />
          <Picker label="It trades in" options={currencies} value={currency} onPick={(to) => onType({ currency: to })} />
        </>
      )}
      <AmountField autoFocus={false} label="For about, in Canadian dollars" value={amount} onChange={(to) => onType({ amount: to })} problem={amount.trim() === "" ? undefined : "problem" in read ? read.problem : read.amount <= 0 ? "The amount should be more than zero." : undefined} />
      <Picker label="In" options={accounts.map((a) => ({ id: a.account.id, name: a.name }))} value={into.account.id} onPick={(to) => onType({ account: to })} />
      {isBuying && <Picker<PaidFrom> label="With money from" options={[{ id: "inside", name: `What's in ${into.name} already` }, ...payers.map((p) => ({ id: p.id, name: p.name }))]} value={payers.some((p) => p.id === paidFrom) ? paidFrom : "inside"} onPick={(to) => onType({ paidFrom: to })} />}
    </div>
  )
}

export const TradeCheckSection = ({ household, session, today }: Of) => {
  const choices = useMemo(() => tradeChoices(household), [household]), [typed, setTyped] = useKept<Typed>("investments.trade", untyped), onType = (some: Partial<Typed>) => setTyped((t) => ({ ...t, ...some }))
  const { dayOf } = useServices()
  if (!choices) return null
  const idea = ideaOf(household, choices, typed), result = idea && checkTrade(household, idea, today, dayOf)
  return (
    <Section id="trade-check" title="Before you buy or sell" says={tradeSays} controls={<Segments label="Buy or sell" options={ways} value={typed.way} onPick={(way) => onType({ way })} />}>
      <Form choices={choices} typed={typed} onType={onType} />
      <Limits household={household} session={session} />
      {/* Always there, so that the answer is read out as it comes and changes. */}
      <p className="unseen" role="status">{result?.answer}</p>
      {result && <Result of={result} />}
    </Section>
  )
}
