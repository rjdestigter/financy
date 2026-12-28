import type { ReactNode } from "react"

/** A part of Investments: its title, a line about it, and what can be picked in it. */
export const Section = ({ children, controls, id, says, title }: { readonly id: string; readonly title: string; readonly says: string; readonly controls?: ReactNode; readonly children: ReactNode }) => (
  <section aria-labelledby={id}>
    <div className="section-title"><div><h2 id={id}>{title}</h2><p className="subtitle">{says}</p></div>{controls}</div>
    {children}
  </section>
)
