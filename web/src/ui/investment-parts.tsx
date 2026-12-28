import type { ReactNode } from "react"

/* What the parts of the Investments screen are made of. */

export const Missing = () => <span className="faint" role="img" aria-label="Not known">—</span>
export const Section = ({ children, controls, id, says, title }: { readonly id: string; readonly title: string; readonly says: string; readonly controls?: ReactNode; readonly children: ReactNode }) => (
  <section aria-labelledby={id}>
    <div className="section-title"><div><h2 id={id}>{title}</h2><p className="subtitle">{says}</p></div>{controls}</div>
    {children}
  </section>
)
