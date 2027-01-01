import { createContext, useContext, useEffect, useState } from "react"

/** What each screen was last set to, such as a month or a filter. It's for as long as this household is open. */
export const Kept = createContext<Map<string, unknown>>(new Map())

/** State that's still there when its screen is opened again. */
export const useKept = <T>(key: string, initial: T) => {
  const kept = useContext(Kept), [value, setValue] = useState<T>(() => (kept.has(key) ? kept.get(key) as T : initial))
  useEffect(() => void kept.set(key, value), [kept, key, value])
  return [value, setValue] as const
}
