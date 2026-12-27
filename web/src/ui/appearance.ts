import { useState } from "react"
import type { Services } from "./services.ts"
import { useServices } from "./services.ts"

/* Light, dark, or as the computer has it. Kept on this computer, not in the household. */

export const appearances = [{ id: "system", name: "Match system" }, { id: "light", name: "Light" }, { id: "dark", name: "Dark" }] as const
export type Appearance = (typeof appearances)[number]["id"]
const name = "appearance"

export const appearanceFrom = (kept: string | undefined): Appearance => appearances.find((a) => a.id === kept)?.id ?? "system"

/** Every colour of the page follows its scheme. The desktop app's title bar and menus follow what it's told. */
const show = (appearance: Appearance): void => {
  document.documentElement.dataset.appearance = appearance
  window.financyDesktop?.appearance.show(appearance)
}

/** Before the first paint, so a dark window doesn't flash light. */
export const showKeptAppearance = ({ read }: Services["preferences"]): void => show(appearanceFrom(read(name)))

export const useAppearance = (): readonly [Appearance, (to: Appearance) => void] => {
  const { preferences } = useServices(), [appearance, setAppearance] = useState(() => appearanceFrom(preferences.read(name)))
  return [appearance, (to) => {
    preferences.write(name, to)
    show(to)
    setAppearance(to)
  }]
}
