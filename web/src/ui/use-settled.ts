import { useEffect, useState } from "react"

const settlesIn = 1_000

/** Whether this has been in its place for a moment. A click that was meant for what was there before it isn't one for this. */
export const useSettled = (what: string | object | undefined): boolean => {
  const [settled, setSettled] = useState<string | object>()
  useEffect(() => {
    const timer = setTimeout(() => setSettled(what), settlesIn)
    return () => clearTimeout(timer)
  }, [what])
  return what !== undefined && settled === what
}
