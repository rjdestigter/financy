import { useEffect, useState } from "react"
import { Button } from "react-aria-components"
import type { WhereKept } from "../application/where-kept.ts"
import { Problem } from "./problem.tsx"
import { useServices } from "./services.ts"

const Shown = ({ whereKept, which }: { readonly whereKept: WhereKept; readonly which: "file" | "everything" }) => {
  const [path, setPath] = useState<string>(), [problem, setProblem] = useState<string>()
  useEffect(() => {
    whereKept.look().then((at) => setPath(at[which]), () => setProblem("Financy couldn't look up where it is."))
  }, [whereKept, which])
  return (
    <>
      {path !== undefined && <p className="path">{path}</p>}
      <div className="buttons-row start"><Button className="button" onPress={() => void whereKept.show(which).catch(() => setProblem("The folder couldn't be opened."))}>{which === "file" ? "Show the file in its folder" : "Show the folder"}</Button></div>
      {problem !== undefined && <Problem text={problem} />}
    </>
  )
}

/** A path on this computer to copy or go to. Nothing in a browser, which doesn't tell. */
export const PathHere = ({ which }: { readonly which: "file" | "everything" }) => {
  const { whereKept } = useServices()
  return whereKept ? <Shown whereKept={whereKept} which={which} /> : null
}
