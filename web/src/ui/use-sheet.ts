import { useSelector } from "@xstate/react"
import { useState } from "react"
import type { Session } from "./services.ts"

/**
 * The sheet that's open over a screen, if any. What's half typed in it was for the household that was here, so it closes
 * when another one is on its way in.
 */
export const useSheet = <T>(session: Session) => {
  const [sheet, setSheet] = useState<T>()
  const isReady = useSelector(session, (s) => s.matches("ready"))
  if (sheet !== undefined && !isReady) setSheet(undefined)
  return [sheet, setSheet] as const
}
