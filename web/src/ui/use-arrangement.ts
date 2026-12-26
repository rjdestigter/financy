import { useState } from "react"
import { type Arrangement, readArrangement, writeArrangement } from "../application/arrangement.ts"
import { useServices } from "./services.ts"

/** How the person arranged something, kept on this computer. */
export const useArrangement = <Id extends string>(name: string, usual: ReadonlyArray<Id>) => {
  const { preferences } = useServices()
  const [now, setNow] = useState(() => readArrangement(usual, preferences.read(name)))
  const arrange = (next: Arrangement<Id>) => {
    preferences.write(name, writeArrangement(next))
    setNow(next)
  }
  return [now, arrange] as const
}
