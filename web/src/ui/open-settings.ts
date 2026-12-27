import { createContext, useContext } from "react"
import type { LinkToSettings } from "../application/settings-groups.ts"
import type { AccountId } from "../shared-kernel/index.ts"

/** Opens Settings on what a link is about, and on one account when it's about that. */
export const OpenSettings = createContext<(link: LinkToSettings, account?: AccountId) => void>(() => undefined)
/** Opens the page that says who can see what's here. */
export const OpenPrivacy = createContext<() => void>(() => undefined)
export const useOpenPrivacy = () => useContext(OpenPrivacy)

export const useOpenSettings = () => useContext(OpenSettings)
