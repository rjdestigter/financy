import { quebecPlan } from "../application/province-words.ts"
import type { DateValue } from "@internationalized/date"
import { useState } from "react"
import { Button, Dialog, Heading, Menu, MenuItem, MenuTrigger, Modal, Popover } from "react-aria-components"
import { added, endedAt, forLife, incomeWithNoEnd, type NoEnd, onDay, openEndedJobs, spendingWithNoEnd, stopsWorkingOn, withTheHome } from "../application/retirement/trying.ts"
import { everydayName, gapsTitle, gapWords, noEndWords, noLastDayWords, whole } from "../application/retirement/words.ts"
import { accountsFor, draftedTransfer } from "../contexts/forecast/index.ts"
import { ageOn, everydayAccountOf } from "../contexts/retirement/index.ts"
import type { ScheduledItem } from "../contexts/scheduling/index.ts"
import { type Day, Days, Money, type ScheduledItemId } from "../shared-kernel/index.ts"
import { DayField, fromDateValue, toDateValue } from "./amount-and-day.tsx"
import { AmountInPlace } from "./in-place.tsx"
import { useOpenSettings } from "./open-settings.ts"
import { Notice, type OfPlan, type OfView, tryOut, tryPlan } from "./plan-parts.tsx"
import { useServices } from "./services.ts"
import { useSheet } from "./use-sheet.ts"

/* What to look at before the plan can be believed: things nobody gave an end, and stretches that nothing covers. */

type Kind = "income" | "expense"

/** A day to end on. It's only set by its button, since the day that's there first is as good an answer as another. */
const EndsOn = ({ item: { id, name, schedule }, onEnd, usual }: { readonly item: ScheduledItem; readonly usual: Day; readonly onEnd: (item: ScheduledItemId, day: Day) => void }) => {
  const [day, setDay] = useState<DateValue | null>(() => toDateValue(usual > schedule.start ? usual : Days.addMonths(schedule.start, 120))), [problem, setProblem] = useState<string>()
  const end = () => {
    const why = day === null ? "Fill in the whole date." : fromDateValue(day) < schedule.start ? "It can't end before it starts." : undefined
    setProblem(why)
    if (day !== null && why === undefined) onEnd(id, fromDateValue(day))
  }
  return (
    <span className="ends-on">
      <DayField label="or ends on" value={day} onChange={setDay} problem={problem} />
      <Button className="button small" aria-label={`${name}: end it on that day`} onPress={end}>End It Then</Button>
    </span>
  )
}

const NoEndRow = ({ household, kind, of: { item, monthly }, plan, session, today }: Omit<OfPlan, "onOpen"> & { readonly of: NoEnd; readonly kind: Kind }) => {
  const years = Math.max(0, plan.lifeExpectancy + 1 - ageOn(plan.birth, today)), lastDay = stopsWorkingOn(household, today), stops = lastDay !== undefined && lastDay >= today ? lastDay : undefined
  const endOn = (id: ScheduledItemId, day: Day) => tryOut(session, onDay(household, id, "end", day, today))
  return (
    <li>
      <div className="panel-title"><h3>{item.name}</h3><span className="mute">{whole(monthly)} a month · {Money.compactMoney(Money.cents(monthly * 12 * years))} to {plan.lifeExpectancy}</span></div>
      <div className="end-choices">
        <Button className="button small" aria-label={`${item.name}: for life`} onPress={() => tryOut(session, forLife(item, today))}>For Life</Button>
        {kind === "income" && stops !== undefined && <Button className="button small" aria-label={`${item.name}: until I stop working`} onPress={() => endOn(item.id, stops)}>Until I Stop Working</Button>}
        {kind === "expense" && plan.homeSale && <Button className="button small" aria-label={`${item.name}: until the home is sold`} onPress={() => tryOut(session, withTheHome(household, item, true))}>Until the Home Is Sold</Button>}
        <EndsOn item={item} usual={stops ?? Days.addMonths(today, 120)} onEnd={endOn} />
      </div>
    </li>
  )
}

const NoEndSheet = ({ kind, onClose, ...of }: Omit<OfPlan, "onOpen"> & { readonly kind: Kind; readonly onClose: () => void }) => {
  const { household, plan, today } = of, items = kind === "income" ? incomeWithNoEnd(household, today) : spendingWithNoEnd(household, today), noun = kind === "income" ? "income item" : "expense"
  return (
    <Modal className="sheet no-end" isOpen isDismissable onOpenChange={(open) => !open && onClose()}>
      <Dialog>
        <Heading slot="title">{items.length === 0 ? `Every ${noun} has an answer` : `${items.length} ${noun}${items.length === 1 ? " has" : "s have"} no end date`}</Heading>
        <p className="subtitle">
          {kind === "income" ? `Only a job on the Pay screen stops by itself when you stop working, so each of these is paid until ${plan.lifeExpectancy} unless you say otherwise.`
            : `Nothing is replaced when your jobs end, so each of these runs until ${plan.lifeExpectancy} unless you say otherwise.`}
        </p>
        <ul className="no-ends">{items.map((i) => <NoEndRow key={i.item.id} {...of} of={i} kind={kind} />)}</ul>
        <div className="buttons">
          <span className="aside hint">Each choice is a change you're trying: keep it or put it back from the bar at the bottom of the screen.</span>
          <Button className="button prominent" onPress={onClose}>Done</Button>
        </div>
      </Dialog>
    </Modal>
  )
}

const Gaps = ({ household, plan, session, today, view }: OfView) => {
  const { fresh } = useServices(), { accounts } = household.ledger, { gaps } = view, everyday = everydayAccountOf(plan, accounts)?.id
  return (
    <Notice>
      {gaps.length > 0 && (
        <>
          <h3>{gapsTitle(gaps.length)}</h3>
          <ul className="gaps">
            {gaps.map((gap) => (
              <li key={`${gap.account.id}${gap.from}`}>
                <p>{gapWords(gap)}</p>
                <MenuTrigger>
                  <Button className="button" isDisabled={accountsFor(gap, plan, accounts).length === 0}>{gap.kind === "short" ? "Draft a Transfer From" : "Draft a Transfer To"}</Button>
                  <Popover className="popover" placement="bottom end">
                    <Menu>
                      {accountsFor(gap, plan, accounts).map((a) => (
                        <MenuItem key={a.id} id={a.id} onAction={() => { const item = draftedTransfer(gap, a, { everyday, id: fresh().id() as ScheduledItemId, today }); tryOut(session, added(item, `a transfer, ${item.name}`)) }}>{a.name}</MenuItem>
                      ))}
                    </Menu>
                  </Popover>
                </MenuTrigger>
              </li>
            ))}
          </ul>
          <p className="hint">These are accounts other than {everydayName(household, plan)}, usually emptied by a fixed transfer of your own. A drafted transfer covers those months; change it on Scheduled.</p>
        </>
      )}
      <div className="comfortable">
        <span>Keep about</span>
        <AmountInPlace
          label="Comfortable amount" hidesLabel value={plan.moves?.cushion ?? Money.zero}
          onSave={(cushion) => void tryPlan({ household, session }, "the comfortable amount", (p) => ({ ...p, moves: { day: 1, scheduled: true, ...p.moves, cushion } }))}
        />
        <span>in {everydayName(household, plan)}. Transfers top it up to this comfortable amount, and anything above it is extra.</span>
      </div>
    </Notice>
  )
}

export const PlanNotices = (of: OfView) => {
  const { household, plan, session, today } = of, [reviewing, setReviewing] = useSheet<Kind>(session), openSettings = useOpenSettings(), age = Math.max(65, ageOn(plan.birth, today) + 1)
  const jobs = openEndedJobs(household), noEnds = ([["income", incomeWithNoEnd(household, today)], ["expense", spendingWithNoEnd(household, today)]] as const).filter(([, items]) => items.length > 0)
  return (
    <div className="plan-notices">
      {household.daysOff.province === "QC" && <Notice><p>{quebecPlan} <Button className="link" onPress={() => openSettings("provinceRules")}>Change it in Settings</Button></p></Notice>}
      {jobs.length > 0 && (
        <Notice action={<Button className="button" onPress={() => tryOut(session, endedAt(household, jobs, age, today))}>{jobs.length === 1 ? `End It at ${age}` : `End Them at ${age}`}</Button>}>
          <p>{noLastDayWords(jobs.map((j) => j.name), age)}</p>
        </Notice>
      )}
      <Gaps {...of} />
      {noEnds.map(([kind, items]) => (
        <Notice key={kind} action={<Button className="button" aria-label={`Review ${kind === "income" ? "income" : "expenses"} with no end date`} onPress={() => setReviewing(kind)}>Review Them</Button>}><p>{noEndWords(kind, items, plan.lifeExpectancy)}</p></Notice>
      ))}
      {reviewing && <NoEndSheet {...of} kind={reviewing} onClose={() => setReviewing(undefined)} />}
    </div>
  )
}
