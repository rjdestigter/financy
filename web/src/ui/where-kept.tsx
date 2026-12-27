import { useEffect, useState } from "react"
import { Button } from "react-aria-components"
import type { Place } from "../application/where-kept.ts"
import { Problem } from "./problem.tsx"
import { useServices } from "./services.ts"

/** Where the household is, once that's been looked up. Nothing in a browser, which doesn't tell. */
export const usePlace = (): Place | undefined => {
  const { whereKept } = useServices(), [place, setPlace] = useState<Place>()
  useEffect(() => {
    let isGone = false
    whereKept?.look().then((at) => { if (!isGone) setPlace(at) }, () => undefined)
    return () => { isGone = true }
  }, [whereKept])
  return place
}

/** A path on this computer to copy or go to. */
export const PathHere = ({ which }: { readonly which: "file" | "everything" }) => {
  const { whereKept } = useServices(), place = usePlace(), [problem, setProblem] = useState<string>()
  if (!whereKept || !place) return null
  return (
    <>
      <p className="path">{place[which]}</p>
      <div className="buttons-row start"><Button className="button" onPress={() => void whereKept.show(which).catch(() => setProblem("The folder couldn't be opened."))}>{which === "file" ? "Show the file in its folder" : "Show the folder"}</Button></div>
      {problem !== undefined && <Problem text={problem} />}
    </>
  )
}
