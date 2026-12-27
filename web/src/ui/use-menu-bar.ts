import { useEffect, useMemo, useState } from "react"
import { type SafeLine, safeToSpend } from "../application/budget/safe-to-spend.ts"
import type { AccountFreshness } from "../application/freshness.ts"
import type { Household } from "../contexts/household/index.ts"
import type { Day } from "../shared-kernel/index.ts"
import type { InMenuBar, MenuBarLine } from "../desktop.d.ts"
import type { Command } from "./use-commands.ts"
import { useServices } from "./services.ts"

const name = "menuBar"

export interface MenuBar {
  readonly isShown: boolean
  readonly onShow: (isShown: boolean) => void
}

const lineOf = ({ isWarning, opens, text }: SafeLine, command: Command = `open:${opens}`): MenuBarLine => ({ text, isWarning, command })

/** What's in the menu bar now: the desktop app shows it, and hears nothing of what's behind it. */
const inMenuBar = (household: Household, freshness: ReadonlyArray<AccountFreshness>, today: Day): InMenuBar => {
  const { heading, isOver, lowest, spending, statements, title, toReview } = safeToSpend(household, freshness, today)
  return {
    title, heading, isWarning: isOver,
    groups: [
      { lines: spending.map((l) => lineOf(l)) },
      ...(lowest ? [{ lines: [lineOf(lowest)] }] : []),
      ...(statements.length > 0 ? [{ name: "Statements", lines: statements.map((l) => lineOf(l)) }] : []),
      ...(toReview ? [{ lines: [lineOf(toReview, "review")] }] : [])
    ]
  }
}

/** Keeps the menu bar at what the budget says, on until it's turned off. Undefined in a browser. */
export const useMenuBar = (household: Household, freshness: ReadonlyArray<AccountFreshness>, today: Day): MenuBar | undefined => {
  const { preferences } = useServices(), desktop = window.financyDesktop
  const [isShown, setIsShown] = useState(() => preferences.read(name) !== "off")
  const now = useMemo(() => (desktop && isShown ? inMenuBar(household, freshness, today) : undefined), [desktop, isShown, household, freshness, today])
  useEffect(() => desktop?.menuBar.show(now), [desktop, now])
  // With no household open there's nothing to spend.
  useEffect(() => () => desktop?.menuBar.show(undefined), [desktop])
  return desktop && {
    isShown,
    onShow: (is) => {
      preferences.write(name, is ? "on" : "off")
      setIsShown(is)
    }
  }
}
