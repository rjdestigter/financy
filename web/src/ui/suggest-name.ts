import { createContext, useContext } from "react"
import type { SuggestedName } from "../contexts/importing/index.ts"

/** Hears of a name given to an imported payee, whichever screen the sheet was opened from. */
export const SuggestName = createContext<(s: SuggestedName) => void>(() => undefined)
export const useSuggestName = () => useContext(SuggestName)
