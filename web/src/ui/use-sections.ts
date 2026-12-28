import { useState } from "react"
import { readSections, type Sections, writeSections } from "../application/sections.ts"
import { useServices } from "./services.ts"

/** The sidebar's sections someone made, kept on this computer. */
export const useSections = () => {
  const { preferences } = useServices()
  const [now, setNow] = useState(() => readSections(preferences.read("sections")))
  const keep = (next: Sections) => {
    preferences.write("sections", writeSections(next))
    setNow(next)
  }
  return [now, keep] as const
}
