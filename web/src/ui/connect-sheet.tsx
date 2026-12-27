import { useCallback, useEffect, useState } from "react"
import { Button, Dialog, Heading, Modal } from "react-aria-components"
import type { AtClaude, ConnectingApps, ToClaude, ToConnect } from "../application/assistant/connecting.ts"
import type { Desk } from "../application/assistant/desk.ts"
import { PresenceLine } from "./assistants.tsx"
import { Check } from "./icons.tsx"

/** Text to copy, or to read before it's put somewhere. */
const Code = ({ canCopy = false, of, text }: { readonly text: string; readonly of: string; readonly canCopy?: boolean }) => {
  const [says, setSays] = useState<"Copied" | "Couldn't copy">()
  return (
    <div className="code">
      <pre tabIndex={0} aria-label={of}>{text}</pre>
      {canCopy && <Button className="button" aria-label={`Copy ${of}`} onPress={() => void navigator.clipboard.writeText(text).then(() => setSays("Copied"), () => setSays("Couldn't copy"))}>{says ?? "Copy"}</Button>}
    </div>
  )
}
const CopyKept = () => <p className="hint">A copy of the file as it is now is kept beside it.</p>

const Claude = ({ at, entry, onConnect }: { readonly at: AtClaude; readonly entry: string; readonly onConnect: (shown: ToClaude) => void }) => {
  switch (at.kind) {
    case "notHere": return <p className="hint">A test copy doesn't change Claude's settings.</p>
    case "temporary": return <p className="hint warn">Financy is running from somewhere temporary (its disk image, an AppImage, or where a download is first opened), and an assistant couldn't find it there later. Install Financy first, on a Mac by moving it to your Applications folder. Then open it from there and connect.</p>
    case "noApp": return <p className="hint">Claude's desktop app doesn't look to be on this computer. Once it's installed and has been opened once, come back here.</p>
    case "connected": return (
      <>
        <p className="done"><Check />Claude's settings already start this copy of Financy.</p>
        <p className="hint">If Claude doesn't show as connected below, quit it and open it again.</p>
      </>
    )
    case "canAdd": return (
      <>
        <p className="hint">Financy will add this to Claude's settings file and change nothing else in it:</p>
        <Code of="what's added" text={at.entry} />
        <p className="hint path">{at.file}</p>
        {!at.isNew && <CopyKept />}
        <div className="buttons-row start"><Button className="button prominent" onPress={() => onConnect(at.to)}>Add to Claude's Settings</Button></div>
      </>
    )
    case "elsewhere": return (
      <>
        <p className="hint">Claude's settings start Financy from somewhere else, an older copy or the app under its old name:</p>
        <Code of="what it starts now" text={at.to.replaces ?? ""} />
        <p className="hint">Financy will point that entry (“{at.to.name}”) at this copy and change nothing else in the file:</p>
        <Code of="what it will start" text={at.entry} />
        <p className="hint path">{at.file}</p>
        <CopyKept />
        <div className="buttons-row start"><Button className="button prominent" onPress={() => onConnect(at.to)}>Point It at This Copy</Button></div>
      </>
    )
    case "unreadable": return (
      <>
        <p className="hint warn">Claude's settings file can't be changed from here. {at.why}</p>
        <p className="hint">To add it by hand, in Claude choose Settings, Developer, Edit Config, and put this in the file:</p>
        <Code of="the entry for Claude" text={entry} canCopy />
      </>
    )
  }
}

/** Connects an AI app: Claude's desktop app with one click, after showing what changes, and the words to copy for any other. */
export const ConnectSheet = ({ connecting, desk, onClose }: { readonly connecting: ConnectingApps; readonly desk: Desk; readonly onClose: () => void }) => {
  const [to, setTo] = useState<ToConnect>(), [done, setDone] = useState<string>(), [problem, setProblem] = useState<string>()
  const look = useCallback(() => connecting.look().then(setTo, (e: unknown) => setProblem(e instanceof Error ? e.message : String(e))), [connecting])
  useEffect(() => void look(), [look])
  const connect = async (shown: ToClaude) => {
    const why = await connecting.connectClaude(shown).catch((e: unknown) => (e instanceof Error ? e.message : String(e)))
    setProblem(why === undefined ? undefined : `Nothing was changed. ${why}`)
    if (why === undefined) setDone(shown.replaces === undefined ? "Added to Claude's settings." : "Claude's settings now start this copy.")
    // It's shown as it is by now, before another try.
    else await look()
  }
  return (
    <Modal className="sheet wide" isOpen isDismissable onOpenChange={(open) => !open && onClose()}>
      <Dialog className="connect">
        <Heading slot="title">Connect an AI assistant</Heading>
        <p className="subtitle">Your assistant starts a small program inside Financy, on this computer. Financy sends nothing anywhere. What you hand your assistant goes to its provider.</p>
        <section>
          <h3>Claude's desktop app</h3>
          {done !== undefined
            ? (
              <div role="status">
                <p className="done"><Check />{done}</p>
                <p className="hint">Quit Claude and open it again: it reads its settings when it starts. The line at the bottom of this window says when it's connected.</p>
              </div>
            )
            : to && <Claude at={to.claude} entry={to.entry} onConnect={(shown) => void connect(shown)} />}
          {problem !== undefined && <p className="hint warn" role="alert">{problem}</p>}
        </section>
        {/* Every one of these names the place the app runs from, so there's nothing to copy while that's a temporary one. */}
        {to && to.claude.kind !== "temporary" && (
          <>
            <section>
              <h3>Claude Code</h3>
              <p className="hint">Run this once in a terminal:</p>
              <Code of="the line for Claude Code" text={to.claudeCode} canCopy />
            </section>
            <section>
              <h3>Another assistant</h3>
              <p className="hint">Any app that can run a local MCP server: put this in its settings. An assistant that only runs in a browser can't reach Financy.</p>
              <Code of="the entry for another assistant" text={to.entry} canCopy />
            </section>
          </>
        )}
        <div className="buttons"><span className="aside"><PresenceLine desk={desk} /></span><Button className="button prominent" onPress={onClose}>Done</Button></div>
      </Dialog>
    </Modal>
  )
}
