import type { ReactNode } from "react"

const icon = (children: ReactNode, size = 14) => () => (
  <svg width={size} height={size} viewBox="0 0 16 16" fill="none" stroke="currentColor" strokeWidth="1.5" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    {children}
  </svg>
)

export const Check = icon(<><circle cx="8" cy="8" r="7" fill="currentColor" stroke="none" /><path d="m5 8.2 2.1 2.1L11 6" stroke="var(--accSoft)" /></>)
export const Warning = icon(<><path d="M8 2 14.5 13.5h-13z" /><path d="M8 6.5v3M8 11.6v.1" /></>)
export const Close = icon(<path d="m4 4 8 8M12 4l-8 8" />, 11)
export const Chevron = icon(<path d="m6 4 4 4-4 4" />, 11)
export const More = icon(<><circle cx="3.5" cy="8" r=".8" fill="currentColor" /><circle cx="8" cy="8" r=".8" fill="currentColor" /><circle cx="12.5" cy="8" r=".8" fill="currentColor" /></>, 16)
export const Eye = icon(<><path d="M1.5 8S4 3.5 8 3.5 14.5 8 14.5 8 12 12.5 8 12.5 1.5 8 1.5 8Z" /><circle cx="8" cy="8" r="1.8" /></>)
