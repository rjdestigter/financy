import { useState } from "react"
import { Button } from "react-aria-components"
import { KeptCopies } from "./kept-copies.tsx"
import { Problem } from "./problem.tsx"
import type { Session } from "./services.ts"

export const Refused = ({ problem, session }: { readonly session: Session; readonly problem: string | undefined }) => {
  const [showsCopies, setShowsCopies] = useState(false)
  return (
    <main className="page-alone"><div>
      <h1>This household can't be opened</h1>
      {problem && <Problem text={problem} />}
      <p className="lead">Nothing has been changed. Neither the file nor its backup will be written to.</p>
      <div className="choices">
        <Button className="button" onPress={() => session.send({ type: "tryAgain" })}>Try again</Button>
        <Button className="button" onPress={() => setShowsCopies(true)}>Kept copies…</Button>
      </div>
      {showsCopies && <KeptCopies onClose={() => setShowsCopies(false)} />}
    </div></main>
  )
}
