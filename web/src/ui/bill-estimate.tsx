import { useState } from "react"
import { Button, Switch } from "react-aria-components"
import { addLine, addMeter, editLine, editMeter, followBills, removeBreakdown, removeLine, removeMeter, setUse } from "../application/bills/changing.ts"
import { type BillerHere, type EstimateLine, estimateOf, sameAsItem } from "../application/bills/history.ts"
import { type BillTemplateLine, isMetered, type LineDetails, type Meter } from "../contexts/billing/index.ts"
import type { Household } from "../contexts/household/index.ts"
import { type CategoryId, type Day, Days, type PartId } from "../shared-kernel/index.ts"
import { dotColour } from "./category-colour.ts"
import { categoryOptions, nowhere } from "./category-options.ts"
import { dealNow, send } from "./dealing.tsx"
import { toTheScreen, whenFocusIsLost } from "./focus.ts"
import { Chevron } from "./icons.tsx"
import { AmountInPlace, DayInPlace, NumberInPlace, PercentInPlace, TextInPlace, Tick } from "./in-place.tsx"
import { MoneyText } from "./money.tsx"
import { Picker } from "./picker.tsx"
import { type Session, useServices } from "./services.ts"

/* How the next bills are estimated: what's used in each month, and what each line charges. */

/** What's deleted had the keyboard, which goes on with what's under the lines. */
const goOn = () => whenFocusIsLost(() => document.querySelector<HTMLElement>(".estimate-more button"))

interface Of { readonly household: Household; readonly of: BillerHere; readonly session: Session; readonly today: Day }

const bases: ReadonlyArray<{ readonly id: BillTemplateLine["basis"]; readonly name: string }> = [
  { id: "usage", name: "Per unit used" }, { id: "daily", name: "Per day" }, { id: "dailyAndUsage", name: "Per day and per unit" }, { id: "fixed", name: "Same each bill" }, { id: "tax", name: "Tax on the other lines" }
]
const counts = [{ id: "use", name: "What you use" }, { id: "fees", name: "Delivery & fees" }] as const

const LineEditor = ({ household, line, of, session, today }: Of & { readonly line: BillTemplateLine }) => {
  const { item, biller: { template: { lines, meters } } } = of, { basis, ends } = line, unit = meters.find((m) => m.id === line.meterID)?.unit ?? "unit"
  const edit = (details: LineDetails) => send(session, editLine(household, of, line, details)), now = (details: LineDetails) => dealNow(session, editLine(household, of, line, details)), isTax = basis === "tax"
  const perDay = <NumberInPlace label="¢ per day" value={line.perDay} decimals={4} onSave={(perDay) => edit({ perDay })} />, perUnit = <NumberInPlace label={`¢ per ${unit}`} value={line.perUnit} decimals={4} onSave={(perUnit) => edit({ perUnit })} />
  return (
    <div className="editor line-editor" id={`line-${line.id}`}>
      <div className="fields">
        <TextInPlace label="Name" value={line.name} onSave={(name) => edit({ name })} />
        <Picker label="Worked out" value={basis} options={bases} onPick={(to) => to !== basis && now({ basis: to })} />
        <Picker
          label={isMetered(line) ? "Meter" : isTax ? "On the lines for" : "Part of the bill for"} value={line.meterID ?? nowhere} options={[{ id: nowhere, name: isTax ? "The whole bill" : "No meter" }, ...meters.map((m) => ({ id: m.id as string, name: `${m.name} (${m.unit})` }))]}
          onPick={(to) => to !== (line.meterID ?? nowhere) && now({ meterID: to === nowhere ? undefined : to as PartId })}
        />
        {basis === "usage" ? perUnit : basis === "daily" ? perDay : basis === "dailyAndUsage" ? <>{perDay}{perUnit}</>
          : basis === "fixed" ? <AmountInPlace label="Each bill" canBeCredit value={line.fixed} hint="Negative for a credit, like a promotion." onSave={(fixed) => edit({ fixed })} />
          : <PercentInPlace label="Rate (%)" value={line.rate} onSave={(rate) => edit({ rate })} />}
        <Picker
          label="Category" searches value={line.categoryID ?? nowhere} options={categoryOptions(household, line.categoryID, sameAsItem(household, item))}
          onPick={(to) => to !== (line.categoryID ?? nowhere) && now({ categoryID: to === nowhere ? undefined : to as CategoryId })}
        />
        {!isTax && <Picker label="In the history, counts as" value={line.isUsage ? "use" : "fees"} options={counts} onPick={(to) => (to === "use") !== line.isUsage && now({ isUsage: to === "use" })} />}
      </div>
      <Tick label="Ends" isOn={ends !== undefined} onChange={(on) => now({ ends: on ? Days.addMonths(today, 1) : undefined })}>Left off bills paid after this, e.g. a promotion that runs out.</Tick>
      {ends !== undefined && <div className="fields"><DayInPlace label="Last day" value={ends} onSave={(ends) => edit({ ends })} /></div>}
      {!isTax && lines.some((l) => l.basis === "tax") && <Tick label="No tax on this line" isOn={line.untaxed === true} onChange={(on) => now({ untaxed: on ? true : undefined })}>For a charge that already includes its tax, like a phone payment.</Tick>}
      <Button className="link warn" onPress={() => {
        dealNow(session, removeLine(household, of, line))
        goOn()
      }}>Delete line</Button>
    </div>
  )
}

const Line = ({ isOpen, onOpen, said: { amount, colour, counts, ends, line, rate }, ...of }: Of & { readonly said: EstimateLine; readonly isOpen: boolean; readonly onOpen: () => void }) => (
  <li>
    <Button className="plain estimate-row" aria-expanded={isOpen} aria-controls={`line-${line.id}`} onPress={onOpen}>
      <span className="dot" style={{ background: dotColour(colour) }} />
      <span className="name">{line.name}</span>
      {ends && <span className={ends.isOver ? "chip" : "chip warn"}>{ends.says}</span>}
      <span className="rate">{rate}</span><span className="counts">{counts}</span><MoneyText cents={amount} quiet /><span className={isOpen ? "turned" : ""}><Chevron /></span>
    </Button>
    {isOpen && <LineEditor {...of} line={line} />}
  </li>
)

const MeterUse = ({ highlighted, household, meter, of, session }: Of & { readonly meter: Meter; readonly highlighted: number }) => (
  <div className="meter-use" role="group" aria-label={`Typical use, ${meter.name}`}>
    <div className="fields">
      <TextInPlace label="Meter" value={meter.name} onSave={(name) => send(session, editMeter(household, of, meter, { name }))} />
      <TextInPlace label="Unit" value={meter.unit} onSave={(unit) => send(session, editMeter(household, of, meter, { unit }))} />
      <Button className="link warn" aria-label={`Delete the ${meter.name} meter`} onPress={() => {
        dealNow(session, removeMeter(household, of, meter))
        goOn()
      }}>Delete meter</Button>
    </div>
    <div className="months">
      {Days.monthNames.map((name, i) => (
        <div key={name} className={i + 1 === highlighted ? "now" : ""}>
          <NumberInPlace label={name.slice(0, 3)} value={meter.usage[i] ?? 0} decimals={meter.unit.toLowerCase() === "kwh" ? 0 : 1} onSave={(used) => send(session, setUse(household, of, meter, i + 1, used))} />
        </div>
      ))}
    </div>
  </div>
)

export const EstimateSection = (props: Of) => {
  const { household, of, session, today } = props, { fresh } = useServices(), [open, setOpen] = useState<PartId>(), { about, day, lines, total } = estimateOf(household, of, today), { template } = of.biller
  return (
    <section aria-labelledby="estimate">
      <h2 id="estimate">How the estimate works</h2>
      <p className="subtitle">{about}</p>
      {template.meters.length > 0 && (
        <>
          <h3>Typical use on the bill paid each month</h3>
          {template.meters.map((m) => <MeterUse key={m.id} {...props} meter={m} highlighted={Days.civil(day).month} />)}
        </>
      )}
      <div className="lines-title"><h3>Lines · the next bill ({Days.mediumDate(day)})</h3><MoneyText cents={total} /></div>
      <ul className="estimate-lines">{lines.map((said) => <Line key={said.line.id} {...props} said={said} isOpen={open === said.line.id} onOpen={() => setOpen(open === said.line.id ? undefined : said.line.id)} />)}</ul>
      <div className="estimate-more">
        <Button
          className="link" onPress={() => {
            const { dealt, id } = addLine(household, of, fresh())
            dealNow(session, dealt)
            setOpen(id)
          }}
        >
          Add a line
        </Button>
        <Button className="link" onPress={() => dealNow(session, addMeter(household, of, fresh()).dealt)}>Add a meter</Button>
        <Button className="link warn" onPress={() => {
          dealNow(session, removeBreakdown(household, of))
          toTheScreen()
        }}>Remove breakdown</Button>
      </div>
      <Switch className="switch" isSelected={template.followsBills} onChange={(follows) => dealNow(session, followBills(household, of, follows))}>
        <span className="track" aria-hidden="true" />Work out rates and use from the bills
      </Switch>
      {!template.followsBills && <p className="hint">Off: the rates and use stay as you set them here.</p>}
    </section>
  )
}
