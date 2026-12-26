import { useState } from "react"
import { Button, FileTrigger } from "react-aria-components"
import { Warning } from "./icons.tsx"
import { useOpenFile } from "./open-file.ts"
import { type Session, useServices } from "./services.ts"

const Page = ({ children }: { readonly children: React.ReactNode }) => <main className="page-alone"><div>{children}</div></main>

export const Problem = ({ text }: { readonly text: string }) => (
  <p className="problem" role="alert"><Warning /><span>{text}</span></p>
)

export const Welcome = ({ problem, session }: { readonly session: Session; readonly problem: string | undefined }) => {
  const { keptIn, sample } = useServices()
  const openFile = useOpenFile(session)
  const [loading, setLoading] = useState(false)
  return (
    <Page>
      <h1>Financy</h1>
      <p className="lead">Open your household's file to get started. The file you pick is only read, never changed: your household is kept {keptIn}.</p>
      {problem && <Problem text={problem} />}
      <div className="choices">
        <FileTrigger acceptedFileTypes={[".json", "application/json"]} onSelect={(files) => void openFile(files?.[0])}>
          <Button className="button prominent">Open a Financy file…</Button>
        </FileTrigger>
        <Button
          className="button"
          isPending={loading}
          onPress={() => {
            setLoading(true)
            void sample().then((household) => session.send({ type: "adopt", household })).finally(() => setLoading(false))
          }}
        >
          Look around a sample household
        </Button>
      </div>
      <p className="hint">On a Mac, the file is finances.json in Library › Application Support › Finances, inside your home folder.</p>
    </Page>
  )
}

export const Refused = ({ problem, session }: { readonly session: Session; readonly problem: string | undefined }) => (
  <Page>
    <h1>This household can't be opened</h1>
    {problem && <Problem text={problem} />}
    <p className="lead">Nothing has been changed. Neither the file nor its backup will be written to.</p>
    <Button className="button" onPress={() => session.send({ type: "tryAgain" })}>Try again</Button>
  </Page>
)
