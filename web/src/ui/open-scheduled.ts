import { createContext, useContext } from "react"
import type { ScheduledItemId } from "../shared-kernel/index.ts"

/** Opens an item in Scheduled, from any row that comes from it. */
export const OpenScheduled = createContext<(item: ScheduledItemId) => void>(() => undefined)
export const useOpenScheduled = () => useContext(OpenScheduled)
