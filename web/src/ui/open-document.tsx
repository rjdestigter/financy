import { Button } from "react-aria-components"
import { type Session, useServices } from "./services.ts"

/** Says something that changed nothing. */
export const tellNow = (session: Session, text: string): void => session.send({ type: "tell", notice: { kind: "news", text } })

/** Opens the copy that's kept of a bill or a pay statement. Nothing where copies can't be kept, as in a browser. */
export const OpenDocument = ({ document, label, missing, session, text }: {
  readonly document: string | undefined; readonly session: Session; readonly text: string; readonly label: string
  /** What to say when it's gone. */
  readonly missing: (name: string) => string
}) => {
  const { documents } = useServices()
  if (!documents || document === undefined) return null
  const open = async () => {
    if (!await documents.open(document)) tellNow(session, missing(document))
  }
  return <Button className="link" aria-label={label} onPress={() => void open()}>{text}</Button>
}
