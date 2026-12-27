import { useState } from "react"
import { Checkbox, ToggleButton, ToggleButtonGroup } from "react-aria-components"
import { holidayRows, liveIn, takeHoliday, yearsOfHolidays } from "../application/days-off.ts"
import { notBuiltFor } from "../application/province-words.ts"
import { type CalendarKind, type Province, provinceNames } from "../contexts/calendar/index.ts"
import { Days } from "../shared-kernel/index.ts"
import { dealNow } from "./dealing.tsx"
import { Picker } from "./picker.tsx"
import type { OfSettings } from "./settings.tsx"

export const LivesIn = ({ household, session, today }: OfSettings) => {
  const { province } = household.daysOff, notBuilt = notBuiltFor(province)
  return (
    <>
      <div className="fields one province">
        <Picker
          label="Province or territory" value={province} options={(Object.keys(provinceNames) as ReadonlyArray<Province>).map((id) => ({ id, name: provinceNames[id] }))}
          onPick={(to) => to !== province && dealNow(session, liveIn(household, to, today))}
        />
      </div>
      {notBuilt !== undefined && <p className="warn">{notBuilt}</p>}
    </>
  )
}

const whose = [{ id: "bank", head: "Banks closed", says: "Banks closed on" }, { id: "payroll", head: "No payroll", says: "No payroll on" }] as const satisfies ReadonlyArray<{ readonly id: CalendarKind; readonly head: string; readonly says: string }>

export const Holidays = ({ household, session, today }: OfSettings) => {
  const [year, setYear] = useState(() => Days.civil(today).year), rows = holidayRows(household, year)
  return (
    <>
      <ToggleButtonGroup className="segments" aria-label="Year" selectionMode="single" disallowEmptySelection selectedKeys={[String(year)]} onSelectionChange={(keys) => setYear(Number([...keys][0] ?? year))}>
        {yearsOfHolidays(today).map((y) => <ToggleButton key={y} id={String(y)}>{y}</ToggleButton>)}
      </ToggleButtonGroup>
      <div className="wide-table" tabIndex={0} role="region" aria-label={`Holidays in ${year}`}>
        <table className="holidays">
          <thead><tr><th scope="col">Holiday</th><th scope="col">Date</th>{whose.map((w) => <th key={w.id} scope="col">{w.head}</th>)}</tr></thead>
          <tbody>
            {rows.map((h) => (
              <tr key={h.id}>
                <th scope="row">{h.name}{h.note !== "" && <span className="hint">{h.note}</span>}</th>
                <td>{Days.shortDate(h.date)}{h.instead !== undefined && <span className="hint">{h.instead}</span>}</td>
                {whose.map((w) => (
                  <td key={w.id}>
                    <Checkbox className="checkbox" aria-label={`${w.says} ${h.name}`} isSelected={h[w.id]} onChange={(isOff) => dealNow(session, takeHoliday(household, h, w.id, isOff, today))}><span className="box" aria-hidden="true" /></Checkbox>
                  </td>
                ))}
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </>
  )
}
