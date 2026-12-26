import { type Assistance, type Done, putBack, remember, type AssistantActivity } from "./activity.ts"
import type { Switch } from "./switches.ts"

export type AssistanceCommand =
  | { readonly kind: "allow"; readonly which: Switch; readonly isOn: boolean }
  /** What an assistant just did. */
  | ({ readonly kind: "remember" } & Done)
  | { readonly kind: "clearHistory" }
  | { readonly kind: "putHistoryBack"; readonly cleared: ReadonlyArray<AssistantActivity> }

const withHistory = ({ activity: _, ...rest }: Assistance, now: ReadonlyArray<AssistantActivity>): Assistance => ({ ...rest, ...(now.length === 0 ? {} : { activity: now }) })

/** Every one of these can always be done. */
export const handleAssistance = (a: Assistance, command: AssistanceCommand): Assistance => {
  const { activity = [], mayChange, mayRead } = a
  switch (command.kind) {
    case "allow": {
      const reads = command.which === "reading" ? command.isOn : mayRead === true, changes = command.which === "changing" ? command.isOn : mayChange === true
      return { ...(reads ? { mayRead: true } : {}), ...(changes ? { mayChange: true } : {}), ...(a.activity ? { activity } : {}) }
    }
    case "remember": return withHistory(a, remember(activity, command))
    case "clearHistory": return withHistory(a, [])
    case "putHistoryBack": return withHistory(a, putBack(command.cleared, activity))
  }
}
