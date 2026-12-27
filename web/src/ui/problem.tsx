import type { ReactNode } from "react"
import { Warning } from "./icons.tsx"

/** What's wrong, with what can be done about it beside it. */
export const Problem = ({ children, text }: { readonly text: string; readonly children?: ReactNode }) => (
  <p className="problem" role="alert"><Warning /><span>{text}{children !== undefined && <> {children}</>}</span></p>
)
