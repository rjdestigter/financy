import type { ReactNode } from "react"
import { Button } from "react-aria-components"
import type { Household } from "../contexts/household/index.ts"
import { AssistantSettings } from "./assistants.tsx"
import type { Session } from "./services.ts"

/* What Financy knows and how it looks, in groups: one is open, beside the list of them all. */

interface OfSettings { readonly household: Household; readonly session: Session }

const groups = [
  {
    id: "assistants", name: "AI assistants", Content: AssistantSettings,
    about: "An assistant like Claude can do chores in Financy for you, like adding the receipts, bills and statements you hand it. Seeing your money and making changes are off until you turn them on."
  }
] as const satisfies ReadonlyArray<{ readonly id: string; readonly name: string; readonly about: string; readonly Content: (of: OfSettings) => ReactNode }>
export type SettingsGroup = (typeof groups)[number]["id"]

export const SettingsScreen = ({ group, onGroup, ...of }: OfSettings & { readonly group: SettingsGroup; readonly onGroup: (group: SettingsGroup) => void }) => {
  const { Content, about, name } = groups.find((g) => g.id === group)!
  return (
    <div className="settings">
      <nav aria-label="Settings groups">
        <h1>Settings</h1>
        <ul>{groups.map((g) => <li key={g.id}><Button {...(g.id === group ? { "aria-current": "page" as const } : {})} onPress={() => onGroup(g.id)}>{g.name}</Button></li>)}</ul>
      </nav>
      <div className="settings-group">
        <h2 className="group-title">{name}</h2>
        <p className="subtitle">{about}</p>
        <Content {...of} />
      </div>
    </div>
  )
}
