import { type ReactNode, useEffect, useRef, useState } from "react"
import { Button, Dialog, Heading, Modal } from "react-aria-components"
import { Result } from "effect"
import { type Brought, type FileToImport, importFiles, importWaiting, type NewAccount, type Waiting, waitingWith } from "../application/import-file.ts"
import type { Household } from "../contexts/household/index.ts"
import type { AccountId, Day } from "../shared-kernel/index.ts"
import { Tray } from "./icons.tsx"
import { type Session, useServices } from "./services.ts"
import { useSheet } from "./use-sheet.ts"

/* Statements and receipts come in from any screen: dropped anywhere on the window, or picked. */

export interface ImportingHere {
  readonly onChoose: () => void
  /** Files for an account that isn't here, until the person says which it is. */
  readonly waiting: ReadonlyArray<Waiting>
  /** Gives why it couldn't be done, if it couldn't. */
  readonly onSay: (waiting: Waiting, to: AccountId | NewAccount) => string | undefined
  readonly onLeave: (waiting: Waiting) => void
  /** What goes over the window: the question a file leaves, and where to drop one. */
  readonly over: ReactNode
}

/** One column of amounts, and nothing that says which way they go. Each answer settles its own file. */
const WhichWay = ({ file, onAnswer }: { readonly file: FileToImport; readonly onAnswer: (positiveIs: FileToImport["positiveIs"]) => void }) => (
  <Modal className="sheet" isOpen isDismissable onOpenChange={(open) => !open && onAnswer(undefined)}>
    <Dialog role="alertdialog">
      <Heading slot="title">Are the positive amounts money in?</Heading>
      <p className="subtitle">{file.name} doesn't say whether an amount like 200.00 is money coming in or going out.</p>
      <div className="buttons">
        <Button className="button" onPress={() => onAnswer(undefined)}>Cancel</Button>
        <Button className="button" onPress={() => onAnswer("moneyOut")}>No, money out</Button>
        <Button className="button" onPress={() => onAnswer("moneyIn")}>Yes, money in</Button>
      </div>
    </Dialog>
  </Modal>
)

const isBusy = (): boolean => document.querySelector("[role=dialog], [role=alertdialog]") !== null
const hasFiles = (e: DragEvent): boolean => e.dataTransfer?.types.includes("Files") === true

/** Whether files are held over the window. Dropped, they go to `onDrop`; a browser would otherwise open them in place of the app. */
export const useDrop = (onDrop: (files: ReadonlyArray<File>) => void): boolean => {
  const [isOver, setIsOver] = useState(false)
  useEffect(() => {
    const over = (e: DragEvent) => {
      if (!hasFiles(e)) return
      e.preventDefault()
      e.dataTransfer!.dropEffect = isBusy() ? "none" : "copy"
      setIsOver(!isBusy())
    }
    const leave = (e: DragEvent) => {
      if (e.relatedTarget === null) setIsOver(false)
    }
    const drop = (e: DragEvent) => {
      setIsOver(false)
      if (!hasFiles(e)) return
      e.preventDefault()
      if (!isBusy()) onDrop([...e.dataTransfer!.files])
    }
    addEventListener("dragover", over)
    addEventListener("dragleave", leave)
    addEventListener("drop", drop)
    return () => {
      removeEventListener("dragover", over)
      removeEventListener("dragleave", leave)
      removeEventListener("drop", drop)
    }
  })
  return isOver
}

export const useImporting = ({ onAsk, session, today }: { readonly session: Session; readonly today: Day; readonly onAsk: () => void }): ImportingHere => {
  const { fresh, readText } = useServices()
  const picker = useRef<HTMLInputElement>(null)
  const [asks = [], setAsks] = useSheet<ReadonlyArray<FileToImport>>(session)
  const [waiting = [], setWaiting] = useSheet<ReadonlyArray<Waiting>>(session)
  const tell = (kind: "news" | "problem", text: string) => session.send({ type: "tell", notice: { kind, text } })

  /** While the system's own window for picking files is open, nothing else is brought in. */
  useEffect(() => {
    const input = picker.current
    if (!input) return
    const chosen = () => input.removeAttribute("data-choosing")
    input.addEventListener("cancel", chosen)
    input.addEventListener("change", chosen)
    return () => {
      input.removeEventListener("cancel", chosen)
      input.removeEventListener("change", chosen)
    }
  }, [])

  /** Works from the household as it is by now: reading a file takes a moment. */
  const take = (work: (h: Household) => Result.Result<Brought, { readonly message: string }>): string | undefined => {
    const now = session.getSnapshot(), { household } = now.context
    if (!household || !now.matches("ready")) return "Financy was still opening the household's file, so nothing was imported. Try it again."
    return Result.match(work(household), {
      onFailure: ({ message }) => message,
      onSuccess: ({ asks, command, isRefused, says, waiting }) => {
        if (says !== "" && !isRefused) session.send({ type: "change", command, says })
        if (says !== "" && isRefused) {
          // Only that it was tried is kept: there's nothing to undo.
          const kept = { type: "keepUp", command } as const
          if (now.can(kept)) session.send(kept)
          tell("problem", says)
        }
        if (asks.length > 0) setAsks((before = []) => [...before, ...asks])
        if (waiting.length > 0) {
          setWaiting((before = []) => waitingWith(before, waiting))
          onAsk()
        }
        return undefined
      }
    })
  }
  const bring = async (files: ReadonlyArray<File>) => {
    if (files.length === 0) return
    // They're picked for the household that's here now, not for one that's opened while they're read.
    const { opened } = session.getSnapshot().context
    const read = await Promise.all(files.map(async (f) => ({ name: f.name, text: await readText(f) })))
    if (session.getSnapshot().context.opened !== opened) return tell("problem", "Another file was opened while those were being read, so nothing was imported. Try it again.")
    const why = take((h) => Result.succeed(importFiles(h, read, today, fresh())))
    if (why !== undefined) tell("problem", why)
  }
  const isOver = useDrop((files) => void bring(files))
  const [asked] = asks
  const answer = (file: FileToImport, positiveIs: FileToImport["positiveIs"]) => {
    setAsks((before = []) => before.filter((f) => f !== file))
    const why = positiveIs === undefined ? undefined : take((h) => Result.succeed(importFiles(h, [{ ...file, positiveIs }], today, fresh())))
    if (positiveIs === undefined) tell("news", `${file.name} wasn't read.`)
    else if (why !== undefined) tell("problem", why)
  }
  const leave = (w: Waiting) => setWaiting((before = []) => before.filter((o) => o !== w))

  return {
    waiting, onLeave: leave, onChoose: () => {
      picker.current?.setAttribute("data-choosing", "")
      picker.current?.click()
    },
    onSay: (w, to) => {
      const why = take((h) => importWaiting(h, w, to, today, fresh()))
      if (why === undefined) leave(w)
      return why
    },
    over: (
      <>
        <input
          ref={picker} type="file" multiple hidden aria-label="Statements and receipts"
          onChange={(e) => {
            void bring([...(e.target.files ?? [])])
            e.target.value = ""
          }}
        />
        {isOver && <div className="drop-here"><p><Tray />Drop to import</p></div>}
        {asked && <WhichWay key={asks.length} file={asked} onAnswer={(positiveIs) => answer(asked, positiveIs)} />}
      </>
    )
  }
}
