import { Button, ToggleButton, ToggleButtonGroup } from "react-aria-components"
import { percent, riseWords } from "../application/scheduled.ts"
import { inflationOf } from "../application/looking-ahead.ts"
import type { Household } from "../contexts/household/index.ts"
import { type Amount, covers, type Edit, inTwoSeasons, isOneTime, type ScheduledItem, typicalAmount, withSeasonAdded } from "../contexts/scheduling/index.ts"
import { type Cents, type Day, Days, Money } from "../shared-kernel/index.ts"
import { Close } from "./icons.tsx"
import { AmountInPlace, DayInPlace, PercentInPlace } from "./in-place.tsx"
import { Picker } from "./picker.tsx"
import { monthOptions } from "./schedule-editor.tsx"

/* How much each payment is: the same, by the season, or another amount from a date on. */

const ways = [{ id: "fixed", name: "Same each time" }, { id: "seasonal", name: "Changes by season" }, { id: "steps", name: "Changes on a date" }] as const

const as = (kind: Amount["kind"], each: Cents, today: Day): Amount =>
  kind === "fixed" ? { kind, amount: each }
    : kind === "seasonal" ? { kind, seasons: [{ fromMonth: 1, toMonth: 6, amount: each }, { fromMonth: 7, toMonth: 12, amount: each }] }
    : { kind, steps: [{ from: today, amount: each }] }

const Remove = ({ isDisabled, label, onPress }: { readonly label: string; readonly isDisabled: boolean; readonly onPress: () => void }) => (
  <Button className="button icon plain" aria-label={label} isDisabled={isDisabled} onPress={onPress}><Close /></Button>
)

type Seasons = Extract<Amount, { kind: "seasonal" }>["seasons"]

/** The months no season has, which use the first one's amount. */
const uncoveredWords = (seasons: Seasons): string | undefined => {
  const left = Days.monthNames.filter((_, i) => !seasons.some((s) => covers(s, i + 1)))
  const isOne = left.length === 1
  return left.length === 0 ? undefined : `${left.join(", ")} ${isOne ? "isn't" : "aren't"} covered, so ${isOne ? "it uses" : "they use"} the first amount.`
}

const doubledWords = (seasons: Seasons): string | undefined => {
  const twice = inTwoSeasons(seasons).map((m) => Days.monthNames[m - 1]), isOne = twice.length === 1
  return twice.length === 0 ? undefined : `${twice.join(", ")} ${isOne ? "is" : "are"} in more than one season, so ${isOne ? "it uses" : "they use"} the first one's amount.`
}

export const AmountEditor = ({ item: { amount, schedule }, matched, onSave, today }: {
  readonly item: Pick<ScheduledItem, "amount" | "schedule">; readonly matched: ReadonlyArray<Cents>; readonly today: Day; readonly onSave: (a: Amount) => string | undefined
}) => {
  const uncovered = amount.kind === "seasonal" ? uncoveredWords(amount.seasons) : undefined
  const doubled = amount.kind === "seasonal" ? doubledWords(amount.seasons) : undefined
  return (
    <>
      {/* A one-time item has one amount, unless it came with more: then it can go back to one. */}
      {(!isOneTime(schedule) || amount.kind !== "fixed") && (
        <ToggleButtonGroup
          className="segments" aria-label="Amount" selectionMode="single" disallowEmptySelection selectedKeys={[amount.kind]}
          onSelectionChange={(keys) => {
            const way = ways.find((w) => keys.has(w.id))
            if (way && way.id !== amount.kind) onSave(as(way.id, typicalAmount(amount), today))
          }}
        >
          {ways.map((w) => <ToggleButton key={w.id} id={w.id}>{w.name}</ToggleButton>)}
        </ToggleButtonGroup>
      )}
      {amount.kind === "fixed" && <div className="fields"><AmountInPlace label="Amount" value={amount.amount} onSave={(to) => onSave({ kind: "fixed", amount: to })} /></div>}
      {amount.kind === "seasonal" && (
        <div className="lines">
          {amount.seasons.map((s, i) => {
            const set = (some: Partial<typeof s>) => onSave({ kind: "seasonal", seasons: amount.seasons.with(i, { ...s, ...some }) })
            return (
              <div key={i} className="line" role="group" aria-label={`Season ${i + 1}`}>
                <Picker label="From" options={monthOptions} value={String(s.fromMonth)} onPick={(m) => set({ fromMonth: Number(m) })} />
                <Picker label="To" options={monthOptions} value={String(s.toMonth)} onPick={(m) => set({ toMonth: Number(m) })} />
                <AmountInPlace label="Amount" value={s.amount} onSave={(to) => set({ amount: to })} />
                <Remove label={`Remove season ${i + 1}`} isDisabled={amount.seasons.length === 1} onPress={() => onSave({ kind: "seasonal", seasons: amount.seasons.toSpliced(i, 1) })} />
              </div>
            )
          })}
          <Button
            className="link" isDisabled={withSeasonAdded(amount.seasons) === undefined}
            onPress={() => {
              const seasons = withSeasonAdded(amount.seasons)
              if (seasons) onSave({ kind: "seasonal", seasons })
            }}
          >
            Add a season
          </Button>
          {uncovered && <p className="hint warn">{uncovered}</p>}
          {doubled && <p className="hint warn">{doubled}</p>}
        </div>
      )}
      {amount.kind === "steps" && (
        <div className="lines">
          {amount.steps.map((s, i) => {
            const set = (some: Partial<typeof s>) => onSave({ kind: "steps", steps: amount.steps.with(i, { ...s, ...some }) })
            return (
              <div key={i} className="line" role="group" aria-label={`Change ${i + 1}`}>
                <DayInPlace label="From" value={s.from} onSave={(from) => set({ from })} />
                <AmountInPlace label="Amount" value={s.amount} onSave={(to) => set({ amount: to })} />
                <Remove label={`Remove change ${i + 1}`} isDisabled={amount.steps.length === 1} onPress={() => onSave({ kind: "steps", steps: amount.steps.toSpliced(i, 1) })} />
              </div>
            )
          })}
          <Button
            className="link"
            onPress={() => {
              const last = amount.steps.at(-1) ?? { from: today, amount: Money.zero }
              onSave({ kind: "steps", steps: [...amount.steps, { from: Days.addMonths(last.from, 6), amount: last.amount }] })
            }}
          >
            Add a change
          </Button>
        </div>
      )}
      {matched.length > 0 && <p className="hint">Last matched: {matched.slice(0, 4).map((c) => Money.formatMoney(Money.cents(Math.abs(c)))).join(", ")}</p>}
    </>
  )
}

/** "Rises each year": with what everything costs, or by a rate of its own. */
export const RiseEditor = ({ household, item, onEdit, today }: {
  readonly household: Household; readonly item: ScheduledItem; readonly today: Day; readonly onEdit: (edit: Edit) => string | undefined
}) => {
  const { rises } = item, inflation = inflationOf(household), from = rises?.from ?? today
  if (isOneTime(item.schedule) && !rises) return null
  const way = !rises ? "same" : rises.rate === undefined ? "inflation" : "own"
  return (
    <>
      <div className="fields">
        <Picker
          label="Rises each year" value={way}
          options={[{ id: "same", name: "Stays the same" }, { id: "inflation", name: `With inflation (${percent(inflation)})` }, { id: "own", name: "By a rate I set" }]}
          onPick={(to) => to !== way && onEdit({ rises: to === "same" ? undefined : to === "inflation" ? { from } : { rate: inflation, from } })}
        />
        {rises?.rate !== undefined && <PercentInPlace label="Percent a year" value={rises.rate} onSave={(rate) => onEdit({ rises: { rate, from } })} />}
      </div>
      <p className="hint">{riseWords(household, item, today)}</p>
    </>
  )
}
