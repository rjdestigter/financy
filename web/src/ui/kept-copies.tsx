import { useEffect, useState } from "react"
import { Button, Dialog, Heading, Modal } from "react-aria-components"
import { Problem } from "./problem.tsx"
import { useServices } from "./services.ts"

/** Gives the person a file of their own. */
export const download = (file: Blob, name: string): void => {
  const url = URL.createObjectURL(file)
  Object.assign(document.createElement("a"), { href: url, download: name }).click()
  // The download has its own hold on the file by the next turn.
  setTimeout(() => URL.revokeObjectURL(url), 1_000)
}

/** The copies Financy kept by itself: what was here when the file changed elsewhere, or before another was opened. */
export const KeptCopies = ({ onClose }: { readonly onClose: () => void }) => {
  const { copies, readCopy } = useServices()
  const [names, setNames] = useState<ReadonlyArray<string>>()
  const [problem, setProblem] = useState<string>()
  useEffect(() => {
    copies().then(setNames, (e: Error) => setProblem(e.message))
  }, [copies])

  const save = async (name: string) => {
    try {
      const file = await readCopy(name)
      if (file) download(file, name)
      else setProblem("That copy isn't there any more.")
    } catch (e) {
      setProblem(e instanceof Error ? e.message : String(e))
    }
  }

  return (
    <Modal className="sheet" isOpen isDismissable onOpenChange={(open) => !open && onClose()}>
      <Dialog>
        <Heading slot="title">Kept copies</Heading>
        <p className="subtitle">Financy keeps the household as it was when its file changes somewhere else, or when you open another one. The backup is from before the last save.</p>
        {problem && <Problem text={problem} />}
        {names?.length === 0 && <p className="none">There are none.</p>}
        {names && names.length > 0 && (
          <ul className="copies">
            {names.map((name) => (
              <li key={name}>
                <span>{name}</span>
                <Button className="link" aria-label={`Download ${name}`} onPress={() => void save(name)}>Download</Button>
              </li>
            ))}
          </ul>
        )}
        <div className="buttons"><Button className="button" onPress={onClose}>Done</Button></div>
      </Dialog>
    </Modal>
  )
}
