import { useState } from "react"
import { Button, Dialog, Heading, Modal } from "react-aria-components"
import { newHousehold } from "../contexts/household/index.ts"
import { FileFolder } from "./file-folder.tsx"
import { KeptCopies } from "./kept-copies.tsx"
import { useOpenPrivacy } from "./open-settings.ts"
import { type Session, useServices } from "./services.ts"
import { TakeOut } from "./taking-out.tsx"
import type { OfSettings } from "./settings.tsx"
import { useSheet } from "./use-sheet.ts"
import { PathHere } from "./where-kept.tsx"

/* The household's file: who can see it, where it is, and taking it out or starting over. */

export const WhoCanSee = () => {
  const openPrivacy = useOpenPrivacy()
  return <div className="buttons-row start"><Button className="link" onPress={openPrivacy}>See what each one can do, and how to delete your data</Button></div>
}

export const DataFile = ({ session }: OfSettings) => {
  const { keptIn, whereKept } = useServices(), [moves, setMoves] = useState(0), [showsCopies, setShowsCopies] = useState(false)
  return (
    <>
      {!whereKept && <p>It's kept {keptIn}.</p>}
      <PathHere key={`path ${moves}`} which="file" />
      <div className="buttons-row start"><Button className="button" onPress={() => setShowsCopies(true)}>Kept copies…</Button></div>
      <FileFolder key={`folder ${moves}`} session={session} onMoved={() => setMoves(moves + 1)} />
      {showsCopies && <KeptCopies onClose={() => setShowsCopies(false)} />}
    </>
  )
}

export const Copies = ({ household, session }: OfSettings) => <TakeOut household={household} session={session} />

const Sure = ({ household, onClose, session }: Pick<OfSettings, "household" | "session"> & { readonly session: Session; readonly onClose: () => void }) => {
  const { fresh } = useServices()
  return (
    <Modal className="sheet" isOpen isDismissable onOpenChange={(open) => !open && onClose()}>
      <Dialog role="alertdialog">
        <Heading slot="title">Replace everything with the starting data?</Heading>
        <p className="subtitle">Your accounts, imported transactions, edits and rules go, and Financy starts empty in the same province. What's here now stays under Kept copies, and Undo in the banner brings it back.</p>
        <div className="buttons">
          <Button className="button" autoFocus onPress={onClose}>Cancel</Button>
          <Button
            className="button danger"
            onPress={() => {
              onClose()
              session.send({ type: "adopt", household: newHousehold(household.daysOff.province, () => fresh().id()), says: "Started over." })
            }}
          >
            Reset
          </Button>
        </div>
      </Dialog>
    </Modal>
  )
}

export const StartOver = ({ household, session }: OfSettings) => {
  const [asks, setAsks] = useSheet<true>(session)
  return (
    <>
      <div className="buttons-row start"><Button className="button danger" onPress={() => setAsks(true)}>Reset to starting data…</Button></div>
      {asks && <Sure household={household} session={session} onClose={() => setAsks(undefined)} />}
    </>
  )
}
