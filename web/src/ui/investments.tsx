import { type ReactNode, useMemo, useState } from "react"
import { Button, Tooltip, TooltipTrigger } from "react-aria-components"
import { activitySince, contributionRoom, incomeYears, investmentIncome, investmentReport, type InvestmentReport, type PerformanceRow, type Room, setTfsaRoom } from "../application/investments/report.ts"
import { whichAccountFirst } from "../application/investments/which-account-first.ts"
import { aLot, byAccountSays, feesSay, gainSays, inOnePlaceSays, percent, returnSays, untaxedSays, untoldSays, wholeMoney, withoutHistorySays } from "../application/investments/words.ts"
import { setYearEnd } from "../application/pay/job-changes.ts"
import { howLongAgo } from "../application/relative-day.ts"
import type { Household } from "../contexts/household/index.ts"
import { cashKind, groupKind, managedKind, type Performance, type PeriodReturn, shareOf, weeksOf } from "../contexts/investments/index.ts"
import { type Cents, type Day, Days, Money } from "../shared-kernel/index.ts"
import { dealNow, send } from "./dealing.tsx"
import { Chevron, Info } from "./icons.tsx"
import { AmountInPlace, AmountOrNone } from "./in-place.tsx"
import { IncomeChart, ValueChart } from "./investment-charts.tsx"
import { MoneyText } from "./money.tsx"
import { useOpenSettings } from "./open-settings.ts"
import { Segments } from "./plan-parts.tsx"
import { type Session, useServices } from "./services.ts"

/* Investments: what they're worth, what was put in, what they earned and cost, and what room is left. It looks back, and never advises. */

interface Of { readonly household: Household; readonly session: Session; readonly today: Day }

const toneOf = (n: number): string => (n >= 0 ? "in" : "warn")
const Missing = () => <span className="faint" role="img" aria-label="Not known">—</span>
const Section = ({ children, controls, id, says, title }: { readonly id: string; readonly title: string; readonly says: string; readonly controls?: ReactNode; readonly children: ReactNode }) => (
  <section aria-labelledby={id}>
    <div className="section-title"><div><h2 id={id}>{title}</h2><p className="subtitle">{says}</p></div>{controls}</div>
    {children}
  </section>
)

// ── At the top ──────────────────────────────────────────────────────────────────────────────────────────────────────

const Figures = ({ household, today, whole: { growth, growthRate, netDeposits, thisYear, value } }: Pick<Of, "household" | "today"> & { readonly whole: Performance }) => {
  const { now } = useServices(), synced = household.investments.wealthsimple?.lastSync
  const figure = (label: string, amount: Cents | undefined, note: string | undefined, tone = "") => <div className={tone}><dt className="label">{label}</dt><dd className="figure">{amount === undefined ? <Missing /> : wholeMoney(amount)}</dd>{note !== undefined && <dd className="label">{note}</dd>}</div>
  return (
    <dl className="stats sum">
      {figure("Worth now", value, synced === undefined ? undefined : `Synced ${howLongAgo(synced, now())}`)}
      {figure("You've put in", netDeposits, "Deposits less withdrawals")}
      {figure("Growth", growth, growthRate === undefined ? undefined : `${percent(growthRate)} on what you put in`, growth === undefined ? "" : toneOf(growth))}
      {thisYear && figure(`${Days.civil(today).year} so far`, thisYear.gain, thisYear.rate === undefined ? undefined : `Your return ${percent(thisYear.rate)}`, toneOf(thisYear.gain))}
    </dl>
  )
}

const ranges = [{ id: "1", name: "1 year", years: 1 }, { id: "3", name: "3 years", years: 3 }, { id: "5", name: "5 years", years: 5 }, { id: "all", name: "All", years: undefined }] as const
const OverTime = ({ history, today, withoutHistory }: Pick<InvestmentReport, "history" | "withoutHistory"> & Pick<Of, "today">) => {
  const [range, setRange] = useState<(typeof ranges)[number]["id"]>("3"), points = weeksOf(history, ranges.find((r) => r.id === range)?.years, today)
  return (
    <Section id="over-time" title="Value and what you put in" says="Week by week, across your Wealthsimple accounts. The gap between the lines is growth." controls={<Segments label="Range" options={ranges} value={range} onPick={setRange} />}>
      {points.length < 2 ? <p className="none">The history comes in with the next sync.</p> : <ValueChart key={range} points={points} />}
      {withoutHistory.length > 0 && <p className="hint">{withoutHistorySays(withoutHistory)}</p>}
    </Section>
  )
}

// ── By account ──────────────────────────────────────────────────────────────────────────────────────────────────────

const Rate = ({ isInvestments = false, of }: { readonly of: PeriodReturn | undefined; readonly isInvestments?: boolean }) => {
  const rate = isInvestments ? of?.timeWeighted : of?.rate
  return <td>{of && rate !== undefined ? <span className={toneOf(rate)} title={returnSays(of, isInvestments)}>{percent(rate)}<span className="unseen">, {returnSays(of, isInvestments)}</span></span> : <Missing />}</td>
}
const ByAccount = ({ rows, today }: { readonly rows: ReadonlyArray<PerformanceRow>; readonly today: Day }) => (
  <Section id="by-account" title="By account" says={byAccountSays}>
    <div className="wide-table" tabIndex={0} role="region" aria-labelledby="by-account">
      <table className="invested">
        <thead>
          <tr>
            <th scope="col">Account</th><th scope="col">Worth</th><th scope="col">Put in</th><th scope="col">Growth</th><th scope="col">Your return<br />{Days.civil(today).year}</th><th scope="col">Your return<br />12 months</th>
            <th scope="col">Investments<br />12 months</th><th scope="col">Management<br />fees a year</th>
          </tr>
        </thead>
        <tbody>
          {rows.map(({ fees, id, name, note, performance: p }) => (
            <tr key={id} className={id === "all" ? "total" : ""}>
              <th scope="row">{name}{note !== undefined && <span className="hint">{note}</span>}</th>
              <td>{wholeMoney(p.value)}</td><td className="mute">{p.netDeposits === undefined ? <Missing /> : wholeMoney(p.netDeposits)}</td>
              {p.growth === undefined ? <td><Missing /></td> : <td className={toneOf(p.growth)}>{Money.formatMoney(p.growth, { sign: true, decimals: false })}{p.growthRate !== undefined && <span className="hint">{percent(p.growthRate)}</span>}</td>}
              <Rate of={p.thisYear} /><Rate of={p.lastYear} /><Rate of={p.lastYear} isInvestments />
              <td className="mute">{fees !== undefined ? percent(fees, 2) : id === "all" ? null : <span className="faint" role="img" aria-label="None seen">—</span>}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
    <p className="hint">{feesSay}</p>
  </Section>
)

// ── Paid and charged ────────────────────────────────────────────────────────────────────────────────────────────────

const PaidAndCharged = ({ household, today }: Pick<Of, "household" | "today">) => {
  const years = incomeYears(household, today), [picked, setPicked] = useState<number>(), year = picked !== undefined && years.includes(picked) ? picked : years.at(-1)!, since = activitySince(household, year)
  const income = useMemo(() => investmentIncome(household, year), [household, year])
  const line = (name: string, amount: Cents, isTotal = false) => <tr className={isTotal ? "total" : ""}><th scope="row">{name}</th><td><MoneyText cents={amount} /></td></tr>
  return (
    <Section
      id="paid" title="Paid to you and charged" says={`From your linked accounts' activity${since === undefined ? "" : ` since ${Days.mediumDate(since)}`}.`}
      controls={<Segments label="Year" options={years.map((y) => ({ id: String(y), name: String(y) }))} value={String(year)} onPick={(y) => setPicked(Number(y))} />}
    >
      <div className="paid-and-charged">
        <IncomeChart income={income} year={year} />
        <table className="charged">
          <tbody>
            {line("Dividends", income.allDividends)}{line("Interest", income.allInterest)}{line("Fees", income.fees)}{line("Fee rebates", income.rebates)}{line("Net fees", Money.negate(income.netFees), true)}
            {line("US tax withheld", income.foreignTax)}
          </tbody>
        </table>
      </div>
      <p className="hint">{untaxedSays}</p>
    </Section>
  )
}

// ── Contribution room ───────────────────────────────────────────────────────────────────────────────────────────────

const RoomCard = ({ children, missing, name, of: { left, room, used }, usedSays }: { readonly name: string; readonly of: Room; readonly usedSays: string; readonly missing: string; readonly children: ReactNode }) => (
  <div className="room">
    <h3>{name}</h3>
    {room !== undefined && left !== undefined ? (
      <>
        <p className={left < 0 ? "left warn" : "left"}><strong>{wholeMoney(Money.cents(Math.abs(left)))}</strong> {left < 0 ? "over" : "left"}</p>
        <div className="limit-bar" aria-hidden="true"><span className={left < 0 ? "over" : ""} style={{ width: `${room > 0 ? Math.min(1, Math.max(0, used / room)) * 100 : used > 0 ? 100 : 0}%` }} /></div>
        <p className="detail">{wholeMoney(used)} of {wholeMoney(room)} used · {usedSays}</p>
      </>
    ) : <><p>{wholeMoney(used)} · {usedSays}</p><p className="hint">{missing}</p></>}
    {children}
  </div>
)

const WhichFirst = () => {
  const [isOpen, setIsOpen] = useState(false), w = whichAccountFirst
  return (
    <div className="which-first">
      <TooltipTrigger delay={500}>
        <Button aria-expanded={isOpen} aria-controls="which-first" onPress={() => setIsOpen(!isOpen)}>
          <span className={isOpen ? "turned" : ""}><Chevron /></span><strong>{w.title}</strong><span className="detail">{w.summary}</span>
        </Button>
        <Tooltip className="tooltip" placement="top start">{isOpen ? w.folds : w.opens}</Tooltip>
      </TooltipTrigger>
      {isOpen && (
        <div id="which-first" className="which-says">
          {w.accounts.map((a) => <p key={a.name}><strong>{a.name}</strong> <span className="detail">{a.fullName}</span><br />{a.purpose}</p>)}
          <h4>{w.rulesTitle}</h4>
          <p>{w.rulesLead}</p>
          <ul>{w.rules.map((r) => <li key={r}>{r}</li>)}</ul>
          <p className="detail">{w.notAdvice}</p>
        </div>
      )}
    </div>
  )
}

const ContributionRoom = ({ household, session, today }: Of) => {
  const { year } = Days.civil(today), r = useMemo(() => contributionRoom(household, year), [household, year])
  return (
    <Section id="room" title={`Contribution room in ${year}`} says="The limits are the ones you enter from CRA; what's used comes from your pay statements and Wealthsimple activity.">
      <div className="rooms">
        <RoomCard name="RRSP" of={r.rrsp} usedSays="Through payroll and at Wealthsimple" missing={`Enter your RRSP deduction limit for ${year} below. It's on your notice of assessment, and in CRA My Account.`}>
          {r.hasPay ? (
            <AmountInPlace
              label={`RRSP deduction limit for ${year}`} hint="From your notice of assessment for last year" value={r.rrsp.room ?? Money.zero}
              onSave={(rrspRoom) => send(session, setYearEnd(household, rrspRoom > 0 ? { rrspRoom, rrspRoomYear: year } : { rrspRoom: undefined, rrspRoomYear: undefined }))}
            />
          ) : <p className="hint">Set up Pay to keep your RRSP limit; it's counted against your payroll contributions.</p>}
        </RoomCard>
        <RoomCard name="TFSA" of={r.tfsa} usedSays="Put into your TFSAs this year" missing={`Enter your TFSA room for ${year} from CRA My Account (it's on your TFSA room statement).`}>
          <AmountOrNone showsLabel label={`TFSA room on January 1, ${year}`} value={r.tfsa.room} placeholder="Not known" onSave={(room) => dealNow(session, setTfsaRoom(household, year, room))} />
          {r.takenOut > 0 && <p className="detail">{Money.formatMoney(r.takenOut)} taken out this year comes back as room on January 1.</p>}
        </RoomCard>
      </div>
      <WhichFirst />
    </Section>
  )
}

// ── Holdings ────────────────────────────────────────────────────────────────────────────────────────────────────────

/** Each kind keeps its colour, whatever else is held. */
const kindColours: Readonly<Record<string, string>> = { "Funds (ETFs)": "var(--play-1)", Stocks: "var(--play-2)", Bonds: "var(--play-3)", Crypto: "var(--play-4)", Options: "var(--play-5)", [managedKind]: "var(--play-7)", [groupKind]: "var(--play-6)", [cashKind]: "var(--play-0)" }
const colourOf = (kind: string): string => kindColours[kind] ?? "var(--play-0)"
const units = new Intl.NumberFormat("en-CA", { maximumFractionDigits: 4 })

const Gain = ({ of }: { readonly of: Cents | undefined }) => (of === undefined ? <Missing /> : <span className={toneOf(of)}>{Money.formatMoney(of, { sign: true, decimals: false })}</span>)

const HoldingsSection = ({ holdings: { cash, each, group, managed, mix, total }, household, inOnePlace }: Pick<InvestmentReport, "holdings" | "inOnePlace"> & Pick<Of, "household">) => {
  const { now } = useServices(), asOf = household.investments.wealthsimple?.holdingsAsOf, share = (value: Cents) => { const of = shareOf(value, { total }); return of === undefined ? "—" : percent(of) }
  return (
    <Section id="holdings" title="Holdings" says={asOf === undefined ? "These come in with the next sync." : `As of the sync ${howLongAgo(asOf, now())}, added up across accounts.`}>
      {total > 0 && (
        <>
          <div className="mix-bar" aria-hidden="true">{mix.map((m) => <span key={m.kind} style={{ flexGrow: Math.max(0, m.value), background: colourOf(m.kind) }} />)}</div>
          <ul className="legend">{mix.map((m) => <li key={m.kind}><i className="swatch" style={{ background: colourOf(m.kind) }} />{m.kind} {share(m.value)}</li>)}</ul>
        </>
      )}
      {inOnePlace.length > 0 && (
        <div className="plan-notice"><Info /><div className="words one-place"><strong>{aLot.title}</strong>{inOnePlace.map((l) => <p key={`${l.of} ${l.name}`}>{inOnePlaceSays(l)}</p>)}<p className="detail">{aLot.means}</p><p className="detail">{aLot.limits}</p></div></div>
      )}
      <div className="wide-table" tabIndex={0} role="region" aria-labelledby="holdings">
        <table className="invested held">
          <thead><tr><th scope="col">Holding</th><th scope="col">In</th><th scope="col">Units</th><th scope="col">Worth</th><th scope="col">Share</th><th scope="col">Gain</th></tr></thead>
          <tbody>
            {each.map((h) => (
              <tr key={h.securityID}>
                <th scope="row"><strong>{h.symbol}</strong>{h.currency !== "CAD" && <span className="currency">{h.currency}</span>}<span className="hint">{h.name === "" ? h.kind : h.name}</span></th>
                <td>{h.accounts.join(", ")}</td><td className="mute">{units.format(h.quantity)}</td><td>{wholeMoney(h.value)}</td><td className="mute">{share(h.value)}</td><td><Gain of={h.gain} /></td>
              </tr>
            ))}
            {managed.map(({ account, funds, growth, name }) => (
              <tr key={account.id}>
                <th scope="row"><strong>Managed portfolio</strong><span className="hint">{funds.length === 0 ? "Wealthsimple chooses the funds" : `Funds paying dividends: ${funds.join(", ")}`}</span></th>
                <td>{name}</td><td><Missing /></td><td>{wholeMoney(account.value ?? Money.zero)}</td><td className="mute">{share(account.value ?? Money.zero)}</td><td title="Growth: value less what's been put in"><Gain of={growth} />{growth !== undefined && <span className="unseen">, growth: value less what's been put in</span>}</td>
              </tr>
            ))}
            {group.map(({ account, growth, name }) => (
              <tr key={account.id}>
                <th scope="row"><strong>Group plan</strong><span className="hint">Wealthsimple doesn't list what's in it</span></th>
                <td>{name}</td><td><Missing /></td><td>{wholeMoney(account.value ?? Money.zero)}</td><td className="mute">{share(account.value ?? Money.zero)}</td><td title="Growth: value less what's been put in"><Gain of={growth} />{growth !== undefined && <span className="unseen">, growth: value less what's been put in</span>}</td>
              </tr>
            ))}
            {cash > 0 && <tr><th scope="row">{cashKind}</th><td colSpan={2}>Not in a holding: savings accounts and uninvested cash</td><td>{wholeMoney(cash)}</td><td className="mute">{share(cash)}</td><td /></tr>}
          </tbody>
        </table>
      </div>
      <p className="hint">{gainSays}</p>
    </Section>
  )
}

export const InvestmentsScreen = ({ household, session, today }: Of) => {
  const { dayOf } = useServices(), report = useMemo(() => investmentReport(household, today, dayOf), [household, today, dayOf]), openSettings = useOpenSettings()
  return (
    <div className="investments">
      <h1>Investments</h1>
      {!report ? (
        <div className="empty">
          <h2>Connect Wealthsimple first</h2>
          <p className="detail">Then this page shows how each account has done, what it paid you and cost you, your contribution room, and what you hold.</p>
          <div className="buttons-row start"><Button className="button" onPress={() => openSettings("connectWealthsimple")}>Open Settings</Button></div>
        </div>
      ) : (
        <>
          {report.whole && <Figures household={household} today={today} whole={report.whole} />}
          {report.untold.length > 0 && <p className="hint">{untoldSays(report.untold)}</p>}
          <OverTime history={report.history} withoutHistory={report.withoutHistory} today={today} />
          <ByAccount rows={report.rows} today={today} />
          <PaidAndCharged household={household} today={today} />
          <ContributionRoom household={household} session={session} today={today} />
          <HoldingsSection household={household} holdings={report.holdings} inOnePlace={report.inOnePlace} />
        </>
      )}
    </div>
  )
}
