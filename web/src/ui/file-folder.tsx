import { type ReactNode, useState } from "react"
import { Button, Dialog, Heading, Modal } from "react-aria-components"
import { finishSaving } from "../application/session.ts"
import { folderName, type Moving, type Place, type WhereKept } from "../application/where-kept.ts"
import type { Moment } from "../shared-kernel/index.ts"
import { whenFocusIsLost } from "./focus.ts"
import { Problem } from "./problem.tsx"
import { type Session, useServices } from "./services.ts"
import { headingOf } from "./settings-parts.tsx"
import { useSheet } from "./use-sheet.ts"
import { usePlace } from "./where-kept.tsx"

/* Keeping the household's file in a folder the person picks, like one that Google Drive keeps in step, and finding it again when that's gone. */

const Ask = ({ children, onClose, title }: { readonly title: string; readonly onClose: () => void; readonly children: ReactNode }) => (
  <Modal className="sheet" isOpen isDismissable onOpenChange={(open) => !open && onClose()}><Dialog role="alertdialog"><Heading slot="title">{title}</Heading>{children}</Dialog></Modal>
)

const FileThere = ({ at, folder, onClose, onOther, onUse }: { readonly folder: string; readonly at: Moment; readonly onClose: () => void; readonly onOther: () => void; readonly onUse: () => void }) => {
  const { sayWhen } = useServices()
  return (
    <Ask title={`There's already a Financy file in “${folderName(folder)}”`} onClose={onClose}>
      <p className="subtitle">It was last changed {sayWhen(at)}. Financy won't save over it. You can use that file from now on, and the one you have now is kept under another name, or choose another folder.</p>
      <div className="buttons">
        <Button className="button" autoFocus onPress={onClose}>Cancel</Button>
        <Button className="button" onPress={onOther}>Choose another folder…</Button>
        <Button className="button prominent" onPress={onUse}>Use that file</Button>
      </div>
    </Ask>
  )
}

const MoveBack = ({ folder, onClose, onMove }: { readonly folder: string; readonly onClose: () => void; readonly onMove: () => void }) => (
  <Ask title="Keep this household on this computer again?" onClose={onClose}>
    <p className="subtitle">Financy copies its file back to this computer and renames the one in “{folderName(folder)}”, so nothing else goes on changing a file that this computer no longer reads.</p>
    <div className="buttons"><Button className="button" autoFocus onPress={onClose}>Cancel</Button><Button className="button prominent" onPress={onMove}>Keep it on this computer</Button></div>
  </Ask>
)

type Asking = { readonly kind: "back"; readonly folder: string } | { readonly kind: "there"; readonly folder: string; readonly at: Moment }

const Kept = ({ onMoved, place: { folder }, session, whereKept }: { readonly place: Place; readonly session: Session; readonly whereKept: WhereKept; readonly onMoved: () => void }) => {
  const [asks, setAsks] = useSheet<Asking>(session), [isMoving, setMoving] = useState(false), [problem, setProblem] = useState<string>()
  const tell = (text: string) => () => session.send({ type: "tell", notice: { kind: "news", text } })
  /** Saves first. When that fails, the banner says so and nothing moves. */
  const move = async (work: () => Promise<Moving>, done: () => void): Promise<Moving | undefined> => {
    setAsks(undefined)
    setProblem(undefined)
    setMoving(true)
    try {
      if (!(await finishSaving(session))) return undefined
      const moved = await work()
      if (moved.isDone) {
        done()
        if (moved.problem !== undefined) tell(moved.problem)()
        onMoved()
      }
      return moved
    } catch (e) {
      return { isDone: false, message: e instanceof Error ? e.message : String(e) }
    } finally {
      setMoving(false)
      // The button can't be pressed while it moves, and what it says can differ after.
      whenFocusIsLost(() => document.getElementById(headingOf("dataFile")))
    }
  }
  const say = (moved: Moving | undefined) => {
    if (moved?.isDone === false) setProblem(moved.message)
  }
  const choose = async () => {
    setAsks(undefined)
    const to = await whereKept.choose()
    if (to === undefined) return
    const moved = await move(whereKept.moveThere, tell(`This household's file is in “${folderName(to)}” now.`))
    if (moved?.isDone === false && moved.there !== undefined) setAsks({ kind: "there", folder: to, at: moved.there })
    else say(moved)
  }
  return (
    <>
      <h3 className="kept-title">Where this household's file is kept</h3>
      <p className="subtitle">Keep it in a folder you choose, like one that Google Drive keeps in step, and Financy on another computer can open it too. Your bills and pay statements stay on this computer.</p>
      <p className="kept-in">{folder === undefined ? "On this computer." : `In “${folderName(folder)}”. Whatever syncs that folder has a copy of it.`}</p>
      <div className="buttons-row start">
        <Button className="button" isDisabled={isMoving} onPress={() => void choose()}>{folder === undefined ? "Keep it in a folder…" : "Keep it in another folder…"}</Button>
        {folder !== undefined && <Button className="button" isDisabled={isMoving} onPress={() => setAsks({ kind: "back", folder })}>Keep it on this computer again…</Button>}
      </div>
      {problem !== undefined && <Problem text={problem} />}
      {asks?.kind === "there" && (
        <FileThere
          {...asks} onClose={() => setAsks(undefined)} onOther={() => void choose()}
          onUse={() => void move(whereKept.useTheOneThere, () => session.send({ type: "reopen", says: `Financy uses the file in “${folderName(asks.folder)}” now. The one from before is kept where it was, under another name.` })).then(say)}
        />
      )}
      {asks?.kind === "back" && <MoveBack folder={asks.folder} onClose={() => setAsks(undefined)} onMove={() => void move(whereKept.moveBack, tell("This household's file is on this computer again.")).then(say)} />}
    </>
  )
}

export const FileFolder = ({ onMoved, session }: { readonly session: Session; readonly onMoved: () => void }) => {
  const { whereKept } = useServices(), place = usePlace()
  return whereKept && place ? <Kept place={place} session={session} whereKept={whereKept} onMoved={onMoved} /> : null
}

/** In place of the app when the picked folder is gone. Nothing is made in its place, and an older file isn't opened without asking. */
export const MissingFolder = ({ folder, place: { copyLeft }, session, whereKept }: { readonly folder: string; readonly place: Place; readonly session: Session; readonly whereKept: WhereKept }) => {
  const { sayWhen } = useServices(), [asks, setAsks] = useState(false), [problem, setProblem] = useState<string>(), again = () => session.send({ type: "tryAgain" })
  const take = async (work: () => Promise<Moving>) => {
    setAsks(false)
    setProblem(undefined)
    const moved = await work().catch((e: unknown): Moving => ({ isDone: false, message: e instanceof Error ? e.message : String(e) }))
    if (moved.isDone) again()
    else setProblem(moved.message)
  }
  const find = async () => {
    if ((await whereKept.choose()) !== undefined) await take(whereKept.useTheOneThere)
  }
  return (
    <>
      <h1>Financy can't find this household's file in “{folderName(folder)}”</h1>
      <p className="lead">It's kept in that folder. The folder may have been moved or renamed, or the app that syncs it, like Google Drive, isn't running or hasn't caught up. Financy hasn't made a new file in its place, and saves nothing until it finds the file.</p>
      <p className="path">{folder}</p>
      {problem !== undefined && <Problem text={problem} />}
      <div className="choices">
        <Button className="button prominent" onPress={again}>Try again</Button>
        <Button className="button" onPress={() => void find()}>Choose the folder…</Button>
        {copyLeft !== undefined && <Button className="button" onPress={() => setAsks(true)}>Use the copy left on this computer…</Button>}
      </div>
      {copyLeft !== undefined && <p className="hint">A copy was left on this computer when the file was moved, from {sayWhen(copyLeft)}. Changes made since then aren't in it.</p>}
      {asks && copyLeft !== undefined && (
        <Ask title="Use the copy left on this computer?" onClose={() => setAsks(false)}>
          <p className="subtitle">It's from {sayWhen(copyLeft)}. Changes made since then, here or elsewhere, aren't in it. The household is kept on this computer from now on. The file in the missing folder isn't changed if it comes back.</p>
          <div className="buttons"><Button className="button" autoFocus onPress={() => setAsks(false)}>Cancel</Button><Button className="button prominent" onPress={() => void take(whereKept.useCopyLeft)}>Use the copy</Button></div>
        </Ask>
      )}
    </>
  )
}
