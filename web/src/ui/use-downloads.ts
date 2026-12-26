import { useEffect, useEffectEvent, useRef } from "react"
import { afterUndo, type DownloadsFolder, type DownloadsWatch, importReady, lookEvery, newWatch, notOpened, readUndone, readyIn, writeUndone } from "../application/downloads.ts"
import { type Session, useServices } from "./services.ts"

/* Looks in Downloads while the household says so. Only the desktop app can. */

const name = "undoneDownloads"
/** Someone is in the middle of something. */
const isBusy = (): boolean => document.querySelector("[role=dialog], [role=alertdialog]") !== null
/** The system's own window for picking a file is open, for any of the fields that take one. */
const useIsChoosing = (): (() => boolean) => {
  const isChoosing = useRef(false)
  useEffect(() => {
    const hear = (e: Event) => {
      if (e.target instanceof HTMLInputElement && e.target.type === "file") isChoosing.current = e.type === "click"
    }
    const heard = ["click", "change", "cancel"]
    for (const what of heard) addEventListener(what, hear, true)
    return () => {
      for (const what of heard) removeEventListener(what, hear, true)
    }
  }, [])
  return () => isChoosing.current
}

export const useDownloads = (session: Session, folder: DownloadsFolder | undefined, isOn: boolean, opened: number): void => {
  const { fresh, preferences, today } = useServices(), watch = useRef<DownloadsWatch>(undefined), isLooking = useRef(false), isChoosing = useIsChoosing()
  const now = (): DownloadsWatch => (watch.current ??= newWatch(readUndone(preferences.read(name))))
  const set = (next: DownloadsWatch) => {
    const was = now()
    watch.current = next
    const before = writeUndone(was.undone), after = writeUndone(next.undone)
    if (before !== after) preferences.write(name, after)
  }
  const canTake = () => session.getSnapshot().matches({ ready: "saved" }) && !isBusy() && !isChoosing()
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
    const undone = session.on("undone", ({ from, to }) => set(afterUndo(now(), from, to, Date.now())))
    return () => {
      clearInterval(timer)
      removeEventListener("focus", go)
      undone.unsubscribe()
      // Turned on again, or for another household, everything that's there is looked at as new, but for what was undone.
      watch.current = newWatch(now().undone)
    }
  }, [folder, isOn, opened, session])
}
