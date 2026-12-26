import { useEffect, useRef, useState } from "react"
import { Input, Label, Text, TextField } from "react-aria-components"
import type { Answer, SignedIn, Wealthsimple } from "../application/investments/wealthsimple.ts"
import { Sheet } from "./amount-and-day.tsx"
import { Segments } from "./plan-parts.tsx"
import { Problem } from "./problem.tsx"

/* Signing in to Wealthsimple, only to read. What's typed goes to Wealthsimple, and isn't kept here. */

const signInPage = "https://my.wealthsimple.com/app/login"
const ways = [{ id: "passkey", name: "Passkey" }, { id: "password", name: "Email and password" }] as const

export const SignIn = ({ door, onClose, onSignedIn }: { readonly door: Wealthsimple; readonly onClose: () => void; readonly onSignedIn: (as: SignedIn) => void }) => {
  const [way, setWay] = useState<(typeof ways)[number]["id"]>("passkey"), [isAsking, setAsking] = useState(false), [problem, setProblem] = useState<string>()
  const [email, setEmail] = useState(""), [password, setPassword] = useState(""), [code, setCode] = useState("")
  /** The snippet is copied, or a code is asked for. */
  const [isHalfway, setHalfway] = useState(false), isOpen = useRef(true), passwordField = useRef<HTMLInputElement>(null)
  useEffect(() => {
    isOpen.current = true
    return () => {
      isOpen.current = false
      void door.stopSigningIn()
    }
  }, [door])

  const ask = async <T,>(question: Promise<Answer<T>>, onDone: (value: T) => void, onNot: (answer: Extract<Answer<T>, { isDone: false }>) => void): Promise<void> => {
    setAsking(true)
    setProblem(undefined)
    const answer = await question.catch((): Answer<T> => ({ isDone: false, why: "failed", message: "Financy couldn't ask Wealthsimple. Try again." }))
    if (!isOpen.current) return
    setAsking(false)
    if (answer.isDone) onDone(answer.value)
    else onNot(answer)
  }
  const done = (as: SignedIn) => {
    onSignedIn(as)
    onClose()
  }
  const startOver = (why?: string) => {
    setHalfway(false)
    setPassword("")
    setCode("")
    setProblem(why)
    if (why !== undefined) passwordField.current?.focus()
  }
  /** The code was for what was typed before. */
  const otherSignIn = () => {
    setHalfway(false)
    setCode("")
  }
  const go = () => {
    if (isAsking) return
    if (way === "password") {
      void ask(door.signIn({ email: email.trim(), password, ...(isHalfway ? { code } : {}) }), done, ({ message, why }) => (why === "needsCode" ? setHalfway(true) : startOver(message)))
    } else if (isHalfway) {
      // Nothing on the clipboard yet: the challenge still stands.
      void ask(door.finishPasskey(), done, ({ message, why }) => (why === "notYet" ? setProblem(message) : startOver(message)))
    } else void ask(door.startPasskey(), () => setHalfway(true), ({ message }) => setProblem(message))
  }
  // While it asks, the button and the fields stay as they are, so the focus does too; go() asks once.
  const canGo = (way === "passkey" || (email.trim() !== "" && password !== "" && (!isHalfway || code.replace(/\D/g, "").length >= 4)))
  return (
    <Sheet
      title="Sign in to Wealthsimple" action={way === "passkey" ? (isHalfway ? "Paste and sign in" : "Copy the snippet") : isHalfway ? "Verify" : "Sign in"} canSave={canGo} onSave={go} onClose={onClose}
      subtitle="Read-only: Financy can see balances and activity, and can't trade or move money. The session is kept in this computer's keychain, or only until Financy closes where there's none. Nothing you type or paste here is kept."
      aside={<span role="status">{!isAsking ? "" : way === "password" && !isHalfway ? "If Wealthsimple asks, approve the sign-in in its app. This waits up to two minutes." : "Asking Wealthsimple…"}</span>}
    >
      <Segments label="How to sign in" options={ways} value={way} onPick={(to) => { if (!isAsking) { setWay(to); startOver() } }} />
      {problem !== undefined && <Problem text={problem} />}
      {way === "passkey" ? (
        <>
          <ol className="sign-in-steps">
            <li className={isHalfway ? "done" : ""}>Copy the snippet. It holds a one-time challenge from Wealthsimple, and only asks your browser to sign it with your passkey.{isHalfway && <span className="unseen"> Done.</span>}</li>
            <li>Open Wealthsimple's sign-in page in Chrome, then its console (⌥⌘J, or Ctrl+Shift+J). <a className="link" href={signInPage} target="_blank" rel="noopener noreferrer">Open the page</a></li>
            <li>Paste the snippet and press Enter, then click anywhere on the Wealthsimple page. Your browser offers your passkey; once you confirm, the result is copied.</li>
            <li>Come back and choose Paste and sign in. The challenge works once, for a few minutes.</li>
          </ol>
          <p className="hint">Chrome may ask you to type “allow pasting” the first time you paste into its console.</p>
        </>
      ) : (
        <div className="fields one">
          <TextField value={email} onChange={(typed) => { setEmail(typed); otherSignIn() }} type="email" isReadOnly={isAsking} autoComplete="off"><Label>Email</Label><Input className="input" /></TextField>
          <TextField value={password} onChange={(typed) => { setPassword(typed); otherSignIn() }} type="password" isReadOnly={isAsking} autoComplete="off"><Label>Password</Label><Input ref={passwordField} className="input" /></TextField>
          {isHalfway && (
            <TextField value={code} onChange={setCode} inputMode="numeric" autoComplete="one-time-code" isReadOnly={isAsking} autoFocus>
              <Label>Two-step code</Label><Input className="input" />
              <Text slot="description" className="hint">From your authenticator app or the text Wealthsimple sent. A wrong password is only told after this.</Text>
            </TextField>
          )}
        </div>
      )}
    </Sheet>
  )
}
