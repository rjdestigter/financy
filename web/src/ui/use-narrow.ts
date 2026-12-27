import { useSyncExternalStore } from "react"

const narrow = matchMedia("(max-width: 760px)")
const watch = (changed: () => void) => {
  narrow.addEventListener("change", changed)
  return () => narrow.removeEventListener("change", changed)
}

/** Room for only one thing at a time, as on a phone. The same width as the styles' narrow rules. */
export const useIsNarrow = (): boolean => useSyncExternalStore(watch, () => narrow.matches)
