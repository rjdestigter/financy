import { useState } from "react"
import { Button, FileTrigger } from "react-aria-components"
import { KeptCopies } from "./kept-copies.tsx"
import { useOpenFile } from "./open-file.ts"
import { Problem } from "./problem.tsx"
import { type Session, useServices } from "./services.ts"

const Page = ({ children }: { readonly children: React.ReactNode }) => <main className="page-alone"><div>{children}</div></main>

export const Welcome = ({ problem, session }: { readonly session: Session; readonly problem: string | undefined }) => {
  const { keptIn, sample } = useServices()
  const openFile = useOpenFile(session)
  /** One at a time: what's picked first is what's opened. */
  const [loading, setLoading] = useState<"file" | "sample">()
  const [showsCopies, setShowsCopies] = useState(false)
  const load = async (what: "file" | "sample", work: () => Promise<void>) => {
    setLoading(what)
    await work().finally(() => setLoading(undefined))
  }
  const openSample = async () => {
    try {
      session.send({ type: "adopt", household: await sample() })
    } catch {
      session.send({ type: "tell", notice: { kind: "problem", text: "The sample household couldn't be loaded. Check your connection and try again." } })
    }
  }
  return (
    <Page>
      <h1>Financy</h1>
      <p className="lead">Open your household's file to get started. The file you pick is only read, never changed: your household is kept {keptIn}.</p>
      {problem && <Problem text={problem} />}
      <div className="choices">
        <FileTrigger acceptedFileTypes={[".json", "application/json"]} onSelect={(files) => void load("file", () => openFile(files?.[0]))}>
          <Button className="button prominent" isDisabled={loading === "sample"} isPending={loading === "file"}>Open a Financy file…</Button>
        </FileTrigger>
        <Button
          className="button"
          isDisabled={loading === "file"}
          isPending={loading === "sample"}
          onPress={() => void load("sample", openSample)}
        >
          Look around a sample household
        </Button>
      </div>
      <p className="hint">On a Mac, the file is finances.json in Library › Application Support › Finances, inside your home folder.</p>
      <p className="hint">Had a household here before? <Button className="link" onPress={() => setShowsCopies(true)}>Kept copies…</Button></p>
      {showsCopies && <KeptCopies onClose={() => setShowsCopies(false)} />}
    </Page>
  )
}

export const Refused = ({ problem, session }: { readonly session: Session; readonly problem: string | undefined }) => {
  const [showsCopies, setShowsCopies] = useState(false)
  return (
    <Page>
      <h1>This household can't be opened</h1>
      {problem && <Problem text={problem} />}
      <p className="lead">Nothing has been changed. Neither the file nor its backup will be written to.</p>
      <div className="choices">
        <Button className="button" onPress={() => session.send({ type: "tryAgain" })}>Try again</Button>
        <Button className="button" onPress={() => setShowsCopies(true)}>Kept copies…</Button>
      </div>
      {showsCopies && <KeptCopies onClose={() => setShowsCopies(false)} />}
    </Page>
  )
}
