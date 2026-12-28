import { type ReactNode, useMemo, useRef, useState } from "react"
import { Button, Tooltip, TooltipTrigger } from "react-aria-components"
import { type Carried, carriedOver, contributionRoom, type Room, type RrspCarried, setTfsaRoom, type Told } from "../application/investments/room.ts"
import { whichAccountFirst } from "../application/investments/which-account-first.ts"
import { wholeMoney } from "../application/investments/words.ts"
import { setYearEnd } from "../application/pay/job-changes.ts"
import type { Household } from "../contexts/household/index.ts"
import { type Cents, type Day, Days, Money } from "../shared-kernel/index.ts"
import { dealNow, send } from "./dealing.tsx"
import { whenFocusIsLost } from "./focus.ts"
import { Chevron } from "./icons.tsx"
import { AmountInPlace, AmountOrNone } from "./in-place.tsx"
import { Section } from "./investments-section.tsx"
import { type Session, useServices } from "./services.ts"

/* What can still go into an RRSP and a TFSA this year. Until somebody says this year's limits, it goes by what the year before left. */

/** CRA hears what went into TFSAs once a year, and has it in its own records by the end of this month. */
const craKnowsBy = 4
const Left = ({ left, says }: { readonly left: Cents; readonly says: string }) => <p className={left < 0 ? "left warn" : "left"}><strong>{wholeMoney(Money.cents(Math.abs(left)))}</strong> {left < 0 ? "over" : says}</p>

const RoomCard = ({ children, missing, name, of: { left, room, used }, usedSays }: { readonly name: string; readonly of: Room; readonly usedSays: string; readonly missing: string; readonly children: ReactNode }) => (
  <div className="room">
    <h3>{name}</h3>
    {room !== undefined && left !== undefined ? (
      <>
        <Left left={left} says="left" />
        <div className="limit-bar" aria-hidden="true"><span className={left < 0 ? "over" : ""} style={{ width: `${room > 0 ? Math.min(1, Math.max(0, used / room)) * 100 : used > 0 ? 100 : 0}%` }} /></div>
        <p className="detail">{wholeMoney(used)} of {wholeMoney(room)} used · {usedSays}</p>
      </>
    ) : <><p>{wholeMoney(used)} · {usedSays}</p><p className="hint">{missing}</p></>}
    {children}
  </div>
)

const Sum = ({ rows, total }: { readonly rows: ReadonlyArray<readonly [name: string, says: string]>; readonly total?: readonly [name: string, says: string] }) => (
  <dl className="room-sum">
    {rows.map(([name, says]) => <div key={name}><dt>{name}</dt><dd>{says}</dd></div>)}
    {total && <div className="total"><dt>{total[0]}</dt><dd>{total[1]}</dd></div>}
  </dl>
)
/** Leaves a zero without a sign. */
const lessMoney = (c: Cents): string => wholeMoney(c === 0 ? c : Money.negate(c))

/** Why a figure from the year before may be off. */
const MayBeOff = ({ readOn, told, year }: { readonly readOn: Day | undefined; readonly told: Told; readonly year: number }) => told === "all" ? null : (
  <p className="late">
    {readOn !== undefined && `Wealthsimple was last read on ${Days.mediumDate(readOn)}. `}
    {told === "syncFirst" ? `Sync ${readOn === undefined ? "Wealthsimple" : "it"} first: more can have gone in or out by the end of ${year - 1}.` : `Financy may have missed what went in or out before ${year}, so check this with CRA My Account.`}
  </p>
)

const RrspFromBefore = ({ carried: { deadline, left, leftOver, since, told }, readOn, year }: { readonly carried: RrspCarried; readonly readOn: Day | undefined; readonly year: number }) => (
  <>
    <Left left={left} says={`left from ${year - 1}`} />
    {deadline !== undefined && left > 0 && <p>Put in by <strong>{Days.mediumDate(deadline)}</strong>, it can still come off your {year - 1} taxes.</p>}
    <Sum rows={[[`Left over from ${year - 1}`, wholeMoney(leftOver)], [`Put in so far in ${year}`, lessMoney(since)], [`New for ${year}`, "On your notice of assessment"]]} />
    <MayBeOff told={told} readOn={readOn} year={year} />
  </>
)

const TfsaFromBefore = ({ carried: { leftOver, limit, room, takenOut, told }, onEnter, onUse, readOn, used, year }: {
  readonly carried: NonNullable<Carried["tfsa"]>; readonly readOn: Day | undefined; readonly used: Cents; readonly year: number; readonly onUse: () => void; readonly onEnter: () => void
}) => (
  <>
    <Left left={Money.subtract(room, used)} says="left" />
    <p><span className="chip warn">Worked out, not confirmed</span></p>
    <Sum rows={[[`Left over from ${year - 1}`, wholeMoney(leftOver)], [`New for ${year}`, wholeMoney(limit)], [`Taken out in ${year - 1}, back as room`, wholeMoney(takenOut)]]} total={[`Room on January 1, ${year}`, wholeMoney(room)]} />
    {used > 0 && <p className="detail">{wholeMoney(used)} put in since then.</p>}
    <MayBeOff told={told} readOn={readOn} year={year} />
    <p className="hint">Did you use a TFSA somewhere other than Wealthsimple in {year - 1}? Take off what you put in there, and add what you took out.</p>
    <div className="buttons">
      {told === "all" && room >= 0 && <Button className="button" onPress={onUse}>Use {wholeMoney(room)}</Button>}
      <Button className="button" onPress={onEnter}>Enter another amount</Button>
    </div>
  </>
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

export const ContributionRoom = ({ household, session, today }: { readonly household: Household; readonly session: Session; readonly today: Day }) => {
  const { dayOf } = useServices(), { month, year } = Days.civil(today), [isEntering, setIsEntering] = useState(false), rooms = useRef<HTMLDivElement>(null)
  // The buttons go away with what they were about, and the amount takes their place.
  const toTheAmount = () => whenFocusIsLost(() => rooms.current?.querySelector<HTMLElement>(".room:last-child input"))
  const r = useMemo(() => contributionRoom(household, year), [household, year]), before = useMemo(() => carriedOver(household, today, dayOf), [dayOf, household, today])
  const rrspBefore = r.rrsp.room === undefined ? before.rrsp : undefined, tfsaBefore = r.tfsa.room === undefined ? before.tfsa : undefined
  const setTfsa = (room: Cents | undefined) => dealNow(session, setTfsaRoom(household, year, room)), craIsLate = month <= craKnowsBy ? ` Until about the end of April, it may not have all you did in ${year - 1}.` : ""
  const rrspLimit = r.hasPay ? (
    <AmountInPlace
      label={`RRSP deduction limit for ${year}`} hint={`Your notice of assessment for ${year - 1} has it, once your taxes are done.`} value={r.rrsp.room ?? Money.zero}
      onSave={(rrspRoom) => send(session, setYearEnd(household, rrspRoom > 0 ? { rrspRoom, rrspRoomYear: year } : { rrspRoom: undefined, rrspRoomYear: undefined }))}
    />
  ) : <p className="hint">Set up Pay to keep your RRSP limit; it's counted against your payroll contributions.</p>
  return (
    <Section id="room" title={`Contribution room in ${year}`} says={`${rrspBefore || tfsaBefore ? `Carried over from ${year - 1} until you enter this year's limits.` : "The limits are the ones you enter from CRA."} What's used comes from your pay statements and Wealthsimple activity.`}>
      <div className="rooms" ref={rooms}>
        {rrspBefore ? <div className="room"><h3>RRSP</h3><RrspFromBefore carried={rrspBefore} readOn={before.readOn} year={year} />{rrspLimit}</div> : (
          <RoomCard name="RRSP" of={r.rrsp} usedSays="Through payroll and at Wealthsimple" missing={`Enter your RRSP deduction limit for ${year} below. It's on your notice of assessment, and in CRA My Account.`}>{rrspLimit}</RoomCard>
        )}
        {tfsaBefore && !isEntering ? (
          <div className="room">
            <h3>TFSA</h3>
            <TfsaFromBefore carried={tfsaBefore} readOn={before.readOn} used={r.tfsa.used} year={year} onUse={() => { setTfsa(tfsaBefore.room); toTheAmount() }} onEnter={() => { setIsEntering(true); toTheAmount() }} />
          </div>
        ) : (
          <RoomCard name="TFSA" of={r.tfsa} usedSays="Put into your TFSAs this year" missing={`Enter your TFSA room as it was on January 1, ${year}. CRA My Account has it.${craIsLate}`}>
            <AmountOrNone showsLabel label={`TFSA room on January 1, ${year}`} value={r.tfsa.room} placeholder="Not known" onSave={setTfsa} />
            {tfsaBefore && <Button className="link" onPress={() => setIsEntering(false)}>Show what Financy worked out</Button>}
            {r.takenOut > 0 && <p className="detail">{Money.formatMoney(r.takenOut)} taken out this year comes back as room on January 1.</p>}
          </RoomCard>
        )}
      </div>
      <WhichFirst />
    </Section>
  )
}
