import { Warning } from "./icons.tsx"

export const Problem = ({ text }: { readonly text: string }) => (
  <p className="problem" role="alert"><Warning /><span>{text}</span></p>
)
