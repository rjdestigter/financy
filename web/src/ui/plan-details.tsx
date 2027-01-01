import { Button, Checkbox } from "react-aria-components"
import { basisOf, countedTwice, estimates } from "../application/retirement/based-on.ts"
import { planAhead } from "../application/retirement/plan-ahead.ts"
import { clearPlan } from "../application/retirement/starting.ts"
import { dayAt, everydayName, whole } from "../application/retirement/words.ts"
import { editScheduled } from "../application/scheduled.ts"
import { findAccount, isDebt } from "../contexts/ledger/index.ts"
import {
  ageOn, birthday, builtIn, everydayAccountOf, extraAccountOf, type HomeSale, indexationOf, isPension, oldestAge, type Partner, partnersOwn, type PlanIncome, proceedsAccountOf,
  type RetirementPlan, rulesOf, withRules, saleDay, savedForRetirement
} from "../contexts/retirement/index.ts"
import { type AccountId, type Cents, type Day, Days, Money, type PartId } from "../shared-kernel/index.ts"
import { dealNow } from "./dealing.tsx"
import { AmountInPlace, AmountOrNone, DayInPlace, PercentInPlace, TextInPlace, Tick } from "./in-place.tsx"
import { useOpenScheduled } from "./open-scheduled.ts"
import { useOpenSettings } from "./open-settings.ts"
import { Picker } from "./picker.tsx"
import { Notice, type OfPlan, type OfView, tryPlan } from "./plan-parts.tsx"
import { useServices } from "./services.ts"
import { screenName } from "./sidebar.tsx"
import { Stepper } from "./stepper.tsx"

/* The answers a plan goes by, and what it rests on. */

const Figure = ({ name, note, value }: { readonly name: string; readonly value: string; readonly note: string }) => (
  <div><dt className="label">{name}</dt><dd className="figure">{value}</dd><dd className="label">{note}</dd></div>
)
/** Saves an amount or a date that's always taken. */
const saved = <T,>(save: (value: T) => void) => (value: T): undefined => { save(value) }
const without = <T extends object, K extends keyof T>(from: T, key: K): Omit<T, K> => { const { [key]: _, ...rest } = from; return rest }

// ── The home ────────────────────────────────────────────────────────────────────────────────────────────────────────

const Sale = ({ sale, view, ...of }: OfView & { readonly sale: HomeSale }) => {
  const { household, plan, today } = of, { accounts } = household.ledger, homes = accounts.filter((a) => a.kind === "asset"), into = proceedsAccountOf(plan, accounts), outcome = view.sale
  const set = (change: Partial<HomeSale>) => tryPlan(of, "the sale of your home", (p) => ({ ...p, ...(p.homeSale ? { homeSale: { ...p.homeSale, ...change } } : {}) }))
  const expenses = household.scheduling.items.filter((i) => i.isActive && i.flow.kind === "expense").toSorted((a, b) => a.name.localeCompare(b.name, "en"))
  return (
    <>
      <div className="fields three">
        <Picker label="Home" options={homes.map(({ id, name }) => ({ id, name }))} value={sale.homeAccountID} onPick={(homeAccountID) => set({ homeAccountID })} />
        <div>
          <DayInPlace label="Sell on" value={saleDay(plan, sale)} onSave={(day) => (day <= today ? "Pick a day still to come." : void set({ date: day, age: ageOn(plan.birth, day) }))} />
          <span className="hint">You'll be {ageOn(plan.birth, saleDay(plan, sale))}</span>
        </div>
        <PercentInPlace label="Selling costs (%)" hint="Commission, legal fees and moving, of the price" value={sale.sellingCosts} onSave={saved((sellingCosts) => set({ sellingCosts }))} />
        <Picker label="Money goes into" options={accounts.filter((a) => a.kind !== "asset" && !isDebt(a)).map(({ id, name }) => ({ id, name }))} value={into?.id} onPick={(intoAccountID) => set({ intoAccountID })} />
        <AmountInPlace label="Rent a month" hint="In today's dollars, rising with inflation. Leave at 0 for none." value={sale.rentMonthly} onSave={saved((rentMonthly) => set({ rentMonthly }))} />
      </div>
      <h3 id="stops-with-home">Stops when it's sold</h3>
      <p className="hint">Costs of owning the home: property tax, utilities, home insurance. The mortgage stops on its own.</p>
      <div className="ticks" role="group" aria-labelledby="stops-with-home">
        {expenses.map((i) => (
          <Checkbox key={i.id} className="checkbox" isSelected={sale.stops.includes(i.id)} onChange={(is) => set({ stops: [...sale.stops.filter((s) => s !== i.id), ...(is ? [i.id] : [])] })}>
            <span className="box" aria-hidden="true" />{i.name}
          </Checkbox>
        ))}
      </div>
      {into && into.id === everydayAccountOf(plan, accounts)?.id && !extraAccountOf(plan, accounts) && (
        <p className="mute">The money would stay in {into.name} and wouldn't grow. Choose a savings or investment account for it here.</p>
      )}
      {outcome && (
        <p className="sold">
          Sold for about {whole(outcome.price)} in {Days.monthYear(outcome.day)}, less {whole(outcome.costs)} in costs{outcome.owed > 0 && ` and ${whole(outcome.owed)} left on the mortgage`}: {whole(outcome.proceeds)} into {(outcome.into && findAccount(household.ledger, outcome.into)?.name) ?? "savings"} ({whole(outcome.proceedsToday)} in today's dollars), with {view.scenario} growth.
          {sale.rentMonthly > 0 && ` Rent of ${whole(sale.rentMonthly)} a month in today's dollars starts then, as part of what you spend.`}
        </p>
      )}
    </>
  )
}

export const SellingYourHome = (of: OfView) => {
  const { household, plan } = of, home = household.ledger.accounts.find((a) => a.kind === "asset"), { homeSale } = plan
  return (
    <section aria-labelledby="selling-your-home">
      <h2 id="selling-your-home">Selling your home</h2>
      <p className="subtitle">Sell on a date and rent instead (a retirement home, say). It's on your timeline once it's set up.</p>
      {home || homeSale ? (
        <Tick
          label="Sell my home" isOn={homeSale !== undefined}
          onChange={(isOn) => tryPlan(of, "the sale of your home", (p) => {
            const age = Math.min(Math.max(plan.retireAge + 1, 80), plan.lifeExpectancy)
            return isOn && home ? { ...p, homeSale: { homeAccountID: home.id, age, date: birthday(p.birth, age), sellingCosts: 0.05, rentMonthly: Money.zero, stops: [] } } : without(p, "homeSale")
          })}
        >
          On that day its forecast value, less selling costs and anything left on the mortgage, goes into an account (tax-free, as your main home). The mortgage and the items you pick below stop, and rent starts.
        </Tick>
      ) : <p className="mute">Add your home as an asset account first: its value and growth rate are what it sells for.</p>}
      {homeSale && <Sale {...of} sale={homeSale} />}
    </section>
  )
}

// ── Pensions ────────────────────────────────────────────────────────────────────────────────────────────────────────

const aYear = (dollars: number): string => `${whole(Money.rounded(dollars * 100))} a year`
const timesTwelve = (monthly: Cents | undefined): Cents | undefined => (monthly === undefined || monthly < 0 ? undefined : Money.cents(monthly * 12))
const aMonth = (yearly: Cents | undefined): Cents | undefined => (yearly === undefined ? undefined : Money.rounded(yearly / 12))

export const GovernmentPensions = (of: OfPlan) => {
  const { household, plan, today } = of, benefits = planAhead(household, today)?.benefits[0], { cppAt65, cppMonthlyAt60, cppMonthlyAt70, cppStartAge, oasStartAge, yearsInCanada } = plan
  const set = <K extends keyof RetirementPlan>(what: string, key: K, value: RetirementPlan[K] | undefined) =>
    tryPlan(of, what, (p) => (value === undefined ? without(p, key) as RetirementPlan : { ...p, [key]: value })), monthly = (n: Cents | undefined) => (n !== undefined && n >= 0 ? n : undefined)
  const on = (age: number) => dayAt(plan, age, today)
  return (
    <section aria-labelledby="government-pensions">
      <h2 id="government-pensions">CPP, OAS and pensions</h2>
      {benefits && (
        <dl className="stats">
          <Figure name={`CPP from ${cppStartAge}`} value={aYear(benefits.cpp(on(cppStartAge)))} note={cppAt65 === undefined ? "Estimated from your pay" : `From your statement: ${whole(aMonth(cppAt65)!)} a month at 65`} />
          <Figure name={`OAS from ${oasStartAge}`} value={aYear(benefits.oas(on(oasStartAge)))} note="10% more from 75" />
        </dl>
      )}
      <div className="fields three">
        <AmountOrNone showsLabel label="CPP a month if started at 60" hint="From Estimated Monthly CPP Benefits, in My Service Canada Account" placeholder="Not known" value={cppMonthlyAt60} onSave={(n) => set("your CPP", "cppMonthlyAt60", monthly(n))} />
        <AmountOrNone showsLabel label="CPP a month if started at 65" hint="Leave all three empty to estimate it from your pay" placeholder="Estimated" value={aMonth(cppAt65)} onSave={(n) => set("your CPP", "cppAt65", timesTwelve(n))} />
        <AmountOrNone showsLabel label="CPP a month if started at 70" hint="With all three, other starting ages fall between them" placeholder="Not known" value={cppMonthlyAt70} onSave={(n) => set("your CPP", "cppMonthlyAt70", monthly(n))} />
        <Stepper label="Start CPP at" hint="60 to 70. Also the start of its bar on the timeline" value={cppStartAge} least={60} most={70} onChange={(age) => set("when CPP starts", "cppStartAge", age)} />
        <Stepper label="Start OAS at" hint="65 to 70" value={oasStartAge} least={65} most={70} onChange={(age) => set("when Old Age Security starts", "oasStartAge", age)} />
        <Stepper label="Years in Canada after 18, by 65" hint="Full OAS needs 40" value={yearsInCanada} least={10} most={47} onChange={(n) => set("your years in Canada", "yearsInCanada", n)} />
      </div>
    </section>
  )
}

const shares = [{ id: "1", name: "Fully indexed" }, { id: "0.6", name: "60% of inflation" }, { id: "0.5", name: "50% of inflation" }, { id: "0", name: "Not indexed" }]

/** Workplace pensions and other set income, yours or a partner's. */
const Pensions = ({ empty, onChange, pensions, startsAt, title }: {
  readonly title: string; readonly empty?: string; readonly pensions: ReadonlyArray<PlanIncome>; readonly startsAt: number
  readonly onChange: (what: string, change: (all: ReadonlyArray<PlanIncome>) => ReadonlyArray<PlanIncome>) => void
}) => {
  const { fresh } = useServices()
  const edit = (id: PartId, name: string, change: (p: PlanIncome) => PlanIncome) => onChange(name, (all) => all.map((p) => (p.id === id ? change(p) : p)))
  const add = () => onChange("your pensions", (all) => [...all, { id: fresh().id() as PartId, name: "Pension", annual: Money.zero, fromAge: startsAt, indexed: true, taxable: true }])
  return (
    <div className="pensions">
      <div className="panel-title"><h3>{title}</h3><Button className="link" onPress={add}>Add</Button></div>
      {pensions.length === 0 && empty !== undefined && <p className="hint">{empty}</p>}
      <ul>
        {pensions.map((p) => {
          const share = String(indexationOf(p))
          return (
            <li key={p.id}>
              <div className="fields four">
                <TextInPlace label="Name" value={p.name} onSave={(typed) => (typed.trim() === "" ? "Give the pension a name." : void edit(p.id, p.name, (x) => ({ ...x, name: typed.trim() })))} />
                <AmountInPlace label="A year" value={p.annual} onSave={saved((annual) => edit(p.id, `what ${p.name} pays`, (x) => ({ ...x, annual })))} />
                <Stepper label="From age" value={p.fromAge} least={Math.min(50, p.fromAge)} most={Math.max(Math.min(80, p.toAge ?? 80), p.fromAge)} onChange={(fromAge) => edit(p.id, `when ${p.name} starts`, (x) => ({ ...x, fromAge }))} />
                <Picker
                  label="Rises with inflation" value={share} options={shares.some((s) => s.id === share) ? shares : [...shares, { id: share, name: `${Math.round(Number(share) * 100)}% of inflation` }]}
                  onPick={(id) => edit(p.id, `how ${p.name} rises`, (x) => ({ ...x, indexShare: Number(id), indexed: Number(id) >= 1 }))}
                />
              </div>
              <div className="of-pension">
                <Checkbox className="checkbox" isSelected={p.taxable} onChange={(taxable) => edit(p.id, `how ${p.name} is taxed`, (x) => ({ ...x, taxable }))}><span className="box" aria-hidden="true" />Taxed</Checkbox>
                <Checkbox className="checkbox" isDisabled={!p.taxable} isSelected={isPension(p)} onChange={(pension) => edit(p.id, `how ${p.name} is taxed`, (x) => ({ ...x, pension }))}><span className="box" aria-hidden="true" />Pension</Checkbox>
                {p.source !== undefined && <span className="hint">{p.source}</span>}
                <Button className="link warn" aria-label={`Remove ${p.name}`} onPress={() => onChange("your pensions", (all) => all.filter((x) => x.id !== p.id))}>Remove</Button>
              </div>
            </li>
          )
        })}
      </ul>
      {pensions.length > 0 && <p className="hint">In today's dollars. Pension is for one from work, or an annuity: it gets the pension income amount, and from 65 up to half of it can go on a partner's return. Untick it for rent, a part-time job or other income.</p>}
    </div>
  )
}

// ── A partner ───────────────────────────────────────────────────────────────────────────────────────────────────────

const PartnersOwn = ({ partner, ...of }: OfPlan & { readonly partner: Partner }) => {
  const { household, plan, today } = of, its = (what: string) => partnersOwn(plan, what), name = partner.name.trim() || "your partner", benefits = planAhead(household, today)?.benefits.find((b) => b.who === "partner")
  const change = (what: string, to: (p: Partner) => Partner) => tryPlan(of, what, (p) => (p.partner ? { ...p, partner: to(p.partner) } : p))
  const on = (age: number) => Days.latest(birthday(partner.birth, age), today)
  return (
    <>
      {benefits && (
        <dl className="stats">
          <Figure name={its(`CPP from ${partner.cppStartAge}`)} value={aYear(benefits.cpp(on(partner.cppStartAge)))} note={partner.cppAt65 === undefined ? "None typed in" : "In today's dollars"} />
          <Figure name={its(`OAS from ${partner.oasStartAge}`)} value={aYear(benefits.oas(on(partner.oasStartAge)))} note="10% more from 75" />
        </dl>
      )}
      <div className="fields three">
        <TextInPlace label="Name" value={partner.name} onSave={saved((typed) => change("your partner's name", (p) => ({ ...p, name: typed.trim() })))} />
        <DayInPlace label="Date of birth" value={partner.birth} onSave={(birth) => (birth >= today ? "It has to be before today." : void change(its("date of birth"), (p) => ({ ...p, birth })))} />
        <AmountOrNone
          showsLabel label="CPP a month if started at 65" hint="From their My Service Canada Account. Empty: none" placeholder="None" value={aMonth(partner.cppAt65)}
          onSave={(n) => { const cppAt65 = timesTwelve(n); change(its("CPP"), (p) => (cppAt65 === undefined ? without(p, "cppAt65") : { ...p, cppAt65 })) }}
        />
        <Stepper label="Start CPP at" hint="60 to 70" value={partner.cppStartAge} least={60} most={70} onChange={(cppStartAge) => change(`when ${its("CPP")} starts`, (p) => ({ ...p, cppStartAge }))} />
        <Stepper label="Start OAS at" hint="65 to 70" value={partner.oasStartAge} least={65} most={70} onChange={(oasStartAge) => change(`when ${its("OAS")} starts`, (p) => ({ ...p, oasStartAge }))} />
        <Stepper label="Years in Canada after 18, by 65" hint="Full OAS needs 40" value={partner.yearsInCanada} least={10} most={47} onChange={(yearsInCanada) => change(its("years in Canada"), (p) => ({ ...p, yearsInCanada }))} />
      </div>
      <Tick label="Split pension income when it lowers your tax" isOn={plan.splitPension !== false} onChange={(isOn) => tryPlan(of, "how pension income is split", (p) => (isOn ? without(p, "splitPension") : { ...p, splitPension: false }))}>
        Up to half of either one's workplace pension, and from 65 their RRIF withdrawals, can go on the other's return. The forecast moves as much as lowers your tax together, each year.
      </Tick>
      <Pensions title={its("workplace pensions and other income")} pensions={partner.pensions} startsAt={65} onChange={(what, to) => change(what, (p) => ({ ...p, pensions: to(p.pensions) }))} />
      <p className="mute">Accounts and income marked as theirs go on their return: what comes out of those accounts, their pay and other income. The plan still runs to your age.</p>
      <p className="start-over">
        <Button className="link warn" onPress={() => tryPlan(of, "your partner", (p) => without(without(p, "partner"), "splitPension"))}>Remove {name}</Button>
        <span className="hint">Accounts and income marked theirs count as yours again.</span>
      </p>
    </>
  )
}

export const YourPartner = (of: OfPlan) => (
  <section aria-labelledby="your-partner">
    <h2 id="your-partner">Your partner</h2>
    {of.plan.partner ? <PartnersOwn {...of} partner={of.plan.partner} /> : (
      <>
        <p className="subtitle">A spouse or common-law partner: their CPP, OAS and pensions, and the accounts and income that are theirs, each taxed on their own return, with pension income split between you when it lowers your tax.</p>
        <Button className="link" onPress={() => tryPlan(of, "your partner", (p) => ({ ...p, partner: { name: "", birth: p.birth, cppStartAge: 65, oasStartAge: 65, yearsInCanada: 40, pensions: [] } }))}>Add a partner</Button>
      </>
    )}
  </section>
)

// ── What it rests on ────────────────────────────────────────────────────────────────────────────────────────────────

export const ToCheck = ({ household, session, today }: OfPlan) => {
  const twice = countedTwice(household), openScheduled = useOpenScheduled()
  return twice.length === 0 ? null : (
    <section aria-labelledby="to-check">
      <h2 id="to-check">To check in your data</h2>
      {twice.map(({ into, item, name }) => (
        <Notice key={item}>
          <p>Your pay puts its RRSP contributions into {into} each pay day, and “{name}” also puts money into {into} on a schedule, so the forecast may count them twice. If it's the same money, turn it off.</p>
          <div className="buttons-row start">
            <Button className="button" onPress={() => dealNow(session, editScheduled(household, item, { isActive: false }, today))}>Turn Off “{name}”</Button>
            <Button className="link" onPress={() => openScheduled(item)}>Open in Scheduled</Button>
          </div>
        </Notice>
      ))}
    </section>
  )
}

const Assumptions = (of: OfPlan) => {
  const { plan } = of, rules = rulesOf(plan), set = (change: Partial<typeof rules>) => tryPlan(of, "the figures it's based on", (p) => withRules(p, change))
  return (
    <>
      <div className="panel-title"><h3>Figures you can change</h3>{plan.assumptions && <Button className="link" onPress={() => tryPlan(of, "the figures it's based on", (p) => without(p, "assumptions"))}>Use the built-in figures</Button>}</div>
      <div className="fields three">
        <PercentInPlace label="Inflation (%)" hint="A year. The Bank of Canada aims for 2%." most={20} value={plan.inflation} onSave={(inflation) => (inflation < 0 ? "Inflation can't be less than 0%." : void tryPlan(of, "inflation", (p) => ({ ...p, inflation })))} />
        <AmountInPlace label="Most CPP at 65" hint={`A year (built in: ${whole(builtIn.cppMaxAt65)} for 2026)`} value={rules.cppMaxAt65} onSave={saved((cppMaxAt65) => set({ cppMaxAt65 }))} />
        <AmountInPlace label="Full OAS" hint={`A year from 65 (built in: ${whole(builtIn.oasFull)})`} value={rules.oasFull} onSave={saved((oasFull) => set({ oasFull }))} />
        <AmountInPlace label="OAS clawback from" hint={`Net income a year (built in: ${whole(builtIn.oasClawbackFrom)})`} value={rules.oasClawbackFrom} onSave={saved((oasClawbackFrom) => set({ oasClawbackFrom }))} />
        <Stepper label="CPP estimate: started working at" hint="Only used without a statement figure" value={rules.careerStartAge} least={16} most={35} onChange={(careerStartAge) => set({ careerStartAge })} />
        <PercentInPlace label="CPP estimate: career pay (%)" hint="Against today's, for lower pay early on" most={200} value={rules.careerPayShare} onSave={(careerPayShare) => (careerPayShare < 0 ? "It can't be less than 0%." : void set({ careerPayShare }))} />
      </div>
    </>
  )
}

/** It's true of every figure on the screen, so it's never folded away. */
export const Estimates = () => <p className="mute notice-of-estimates">{estimates}</p>

export const BasedOn = (of: OfView) => {
  const { household, onOpen, plan, today, view } = of, openScheduled = useOpenScheduled()
  return (
    <section aria-labelledby="based-on" className="based-on">
      <h2 id="based-on">What this is based on</h2>
      <p className="subtitle">Everything the forecast uses, where it comes from, and where to change it</p>
      {basisOf(household, plan, view, today).map(({ changedIn, lines, title }) => (
        <div key={title}>
          <div className="panel-title"><h3>{title}</h3>{changedIn && <Button className="link" onPress={() => onOpen(changedIn)}>Change in {screenName(changedIn)}</Button>}</div>
          <dl>
            {lines.map(({ item, name, text }, i) => (
              <div key={`${name}${i}`}><dt>{name}</dt><dd>{text}{item && <Button className="link" aria-label={`Open ${name}`} onPress={() => openScheduled(item)}>Open</Button>}</dd></div>
            ))}
          </dl>
        </div>
      ))}
      <Assumptions {...of} />
    </section>
  )
}

// ── The plan itself ─────────────────────────────────────────────────────────────────────────────────────────────────

export const YourPlan = (of: OfPlan) => {
  const { household, plan, session, today } = of, { accounts } = household.ledger, counted = new Set<AccountId>(savedForRetirement(plan, accounts).map((a) => a.id)), now = ageOn(plan.birth, today), openSettings = useOpenSettings()
  const born = (birth: Day) => (birth >= today ? "It has to be before today." : ageOn(birth, today) >= oldestAge ? `A plan can run to ${oldestAge} at most.` : void tryPlan(of, "your date of birth", (p) => ({ ...p, birth })))
  return (
    <section aria-labelledby="your-plan">
      <h2 id="your-plan">Your plan</h2>
      <div className="fields three">
        <DayInPlace label="Date of birth" value={plan.birth} onSave={born} />
        <Stepper label="Plan to" hint="Planning to a later age is more careful: the money has to last longer" value={plan.lifeExpectancy} least={Math.min(Math.max(now + 1, 70), plan.lifeExpectancy)} most={oldestAge} onChange={(lifeExpectancy) => tryPlan(of, "the age you plan to", (p) => ({ ...p, lifeExpectancy }))} />
      </div>
      <div className="panel-title"><h3 id="saved-accounts">Accounts saved for retirement</h3><Button className="link" onPress={() => openSettings("planAccounts")}>Change in Settings</Button></div>
      <p className="hint">The ones in the table of your savings until you stop working. Every account counts toward whether your money lasts, ticked or not. {everydayName(household, plan)} is your everyday account.</p>
      <div className="ticks" role="group" aria-labelledby="saved-accounts">
        {accounts.filter((a) => a.kind === "chequing" || a.kind === "savings" || a.kind === "investment").map((a) => (
          <Checkbox
            key={a.id} className="checkbox" isSelected={counted.has(a.id)}
            onChange={(is) => tryPlan(of, "the accounts saved for retirement", (p) => ({ ...p, accounts: accounts.map((x) => x.id).filter((id) => (id === a.id ? is : counted.has(id))) }))}
          >
            <span className="box" aria-hidden="true" />{a.name}{a.registration && <span className="chip">{a.registration.toUpperCase()}</span>}
          </Checkbox>
        ))}
      </div>
      <Pensions
        title="Workplace pensions and other income" pensions={plan.pensions} startsAt={plan.retireAge}
        empty="In today's dollars, as your pension statement gives it. A defined benefit pension from work, a rental, a part-time job: anything paid a set amount each year."
        onChange={(what, to) => tryPlan(of, what, (p) => ({ ...p, pensions: to(p.pensions) }))}
      />
      <p className="start-over">
        <Button className="link warn" onPress={() => dealNow(session, clearPlan(household))}>Start over</Button>
        <span className="hint">Clears this plan and the transfers the app made for it. Your accounts and the transfers you set up yourself stay.</span>
      </p>
    </section>
  )
}
