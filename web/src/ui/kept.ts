import { createContext, useCallback, useContext, useEffect, useState } from "react"

/** What each screen was last set to, such as a month or a filter. It's for as long as this household is open. */
export const Kept = createContext<Map<string, unknown>>(new Map())

/** State that's still there when its screen is opened again, under a name of its own. */
export const useKept = <T>(key: string, initial: T) => {
  const kept = useContext(Kept), was = () => (kept.has(key) ? kept.get(key) as T : initial)
  const [last, setLast] = useState({ key, value: was() })
  // The same screen for something else, such as another account, goes by what was kept for that.
  const now = last.key === key ? last : { key, value: was() }
  if (now !== last) setLast(now)
  useEffect(() => void kept.set(key, now.value), [kept, key, now.value])
  const setValue = useCallback((to: T | ((value: T) => T)) => setLast((now) => ({ key, value: typeof to === "function" ? (to as (value: T) => T)(now.value) : to })), [key])
  return [now.value, setValue] as const
}
