import { useEffect, useEffectEvent, useRef } from "react"
import { afterUndo, type DownloadsFolder, type DownloadsWatch, importReady, lookEvery, newWatch, notOpened, readyIn } from "../application/downloads.ts"
import { type Session, useServices } from "./services.ts"

/* Looks in Downloads while the household says so. Only the desktop app can. */

const name = "undoneDownloads"
const kept = (text: string | undefined): ReadonlyArray<string> => {
  try {
    const read: unknown = JSON.parse(text ?? "[]")
    return Array.isArray(read) ? read.filter((k) => typeof k === "string") : []
  } catch {
    return []
  }
}
/** Someone is in the middle of something: a question of ours, or picking files in the system's own window. */
const isBusy = (): boolean => document.querySelector("[role=dialog], [role=alertdialog], [data-choosing]") !== null

export const useDownloads = (session: Session, folder: DownloadsFolder | undefined, isOn: boolean, opened: number): void => {
  const { fresh, preferences, today } = useServices(), watch = useRef<DownloadsWatch>(undefined), isLooking = useRef(false)
  const now = (): DownloadsWatch => (watch.current ??= newWatch(kept(preferences.read(name))))
  const set = (next: DownloadsWatch) => {
    const was = now()
    watch.current = next
    if (was.undone.size !== next.undone.size || [...next.undone].some((k) => !was.undone.has(k))) preferences.write(name, JSON.stringify([...next.undone]))
  }
  const canTake = () => session.getSnapshot().matches({ ready: "saved" }) && !isBusy()
  const look = useEffectEvent(async () => {
    if (!folder || isLooking.current || !canTake()) return
    isLooking.current = true
    try {
      const files = await folder.list()
      if (!files) return
      const before = now(), { ready, watch: seen } = readyIn(before, files, Date.now())
      const opened = await Promise.all(ready.map(async (file) => ({ file, text: await folder.read(file) })))
      const read = opened.flatMap(({ file, text }) => (text === undefined ? [] : [{ file, text }])), unread = opened.flatMap(({ file, text }) => (text === undefined ? [file] : []))
      const { household } = session.getSnapshot().context
      // Reading took a moment. If something else began in it, these are for the next look.
      if (watch.current !== before || !canTake() || !household?.preferences.importFromDownloads) return
      const { dealt, watch: after } = importReady(household, notOpened(seen, unread, Date.now()), read, today(), fresh)
      set(after)
      if (dealt) session.send({ type: "change", ...dealt })
    } catch {
      // It couldn't be read. The next look tries again.
    } finally {
      isLooking.current = false
    }
  })
  useEffect(() => {
    if (!folder || !isOn) return
    const go = () => void look()
    go()
    const timer = setInterval(go, lookEvery)
    addEventListener("focus", go)
    const undone = session.on("undone", ({ from, to }) => set(afterUndo(now(), from, to)))
    return () => {
      clearInterval(timer)
      removeEventListener("focus", go)
      undone.unsubscribe()
      // Turned on again, or for another household, everything that's there is looked at as new, but for what was undone.
      watch.current = newWatch(now().undone)
    }
  }, [folder, isOn, opened, session])
}
