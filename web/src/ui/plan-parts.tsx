import type { ReactNode } from "react"
import { ToggleButton, ToggleButtonGroup } from "react-aria-components"
import type { Screen } from "../application/arrangement.ts"
import type { PlanView } from "../application/retirement/plan-view.ts"
import { changedPlan, type Tried } from "../application/retirement/trying.ts"
import type { Household } from "../contexts/household/index.ts"
import type { RetirementPlan } from "../contexts/retirement/index.ts"
import type { Day } from "../shared-kernel/index.ts"
import { Info } from "./icons.tsx"
import type { Session } from "./services.ts"

/* What the parts of the Plan screen share. */

export interface OfPlan {
  readonly household: Household
  readonly session: Session
  readonly today: Day
  /** The plan as everything goes by it. */
  readonly plan: RetirementPlan
  readonly onOpen: (screen: Screen) => void
}
/** With what's worked out of it. It can be of a moment ago while a change is being worked out. */
export interface OfView extends OfPlan { readonly view: PlanView }

/** Makes a change to see what it does. It's kept or put back from the bar at the bottom. */
export const tryOut = (session: Session, tried: Tried | undefined): void => {
  if (tried) session.send({ type: "try", ...tried })
}
/** The same, for a change to the plan's own answers. */
export const tryPlan = ({ household, session }: Pick<OfPlan, "household" | "session">, what: string, change: (plan: RetirementPlan) => RetirementPlan): void =>
  tryOut(session, changedPlan(household, what, change))

export const Notice = ({ action, children }: { readonly children: ReactNode; readonly action?: ReactNode }) => (
  <div className="plan-notice"><Info /><div className="words">{children}</div>{action}</div>
)

/** One of a few, all in view. */
export const Segments = <T extends string>({ label, onPick, options, value }: {
  readonly label: string; readonly options: ReadonlyArray<{ readonly id: T; readonly name: string }>; readonly value: T; readonly onPick: (id: T) => void
}) => (
  <ToggleButtonGroup
    className="segments" aria-label={label} selectionMode="single" disallowEmptySelection selectedKeys={[value]}
    onSelectionChange={(keys) => { const picked = options.find((o) => keys.has(o.id)); if (picked) onPick(picked.id) }}
  >
    {options.map((o) => <ToggleButton key={o.id} id={o.id}>{o.name}</ToggleButton>)}
  </ToggleButtonGroup>
)

/** A band's colour, by the account's place among those played with: the everyday one's first. Past the last one they share it, and go by their names. */
export const bandColour = (at: number): string => `var(--play-${Math.min(Math.max(at, 0), 7)})`
export const Swatch = ({ at }: { readonly at: number }) => <span className="swatch" style={{ background: bandColour(at) }} aria-hidden="true" />

/** The ages that are written under a chart: every fifth, with room for each beside "now". */
export const agesUnder = (from: number, to: number, x: (age: number) => number): ReadonlyArray<number> =>
  Array.from({ length: Math.floor(to / 5) - Math.ceil(from / 5) + 1 }, (_, i) => (Math.ceil(from / 5) + i) * 5).filter((age) => x(age) > 34)
