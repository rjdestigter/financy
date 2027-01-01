import type { ReactNode } from "react"

const icon = (children: ReactNode, size = 14) => () => (
  <svg width={size} height={size} viewBox="0 0 16 16" fill="none" stroke="currentColor" strokeWidth="1.5" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    {children}
  </svg>
)

export const Check = icon(<><circle cx="8" cy="8" r="7" fill="currentColor" stroke="none" /><path d="m5 8.2 2.1 2.1L11 6" stroke="var(--accSoft)" /></>)
/** Not marked yet. */
export const Unmarked = icon(<circle cx="8" cy="8" r="6.3" />)
export const Warning = icon(<><path d="M8 2 14.5 13.5h-13z" /><path d="M8 6.5v3M8 11.6v.1" /></>)
export const Clock = icon(<><circle cx="8" cy="8" r="6" /><path d="M8 4.8V8l2.2 1.6" /></>)
export const Close = icon(<path d="m4 4 8 8M12 4l-8 8" />, 11)
export const Chevron = icon(<path d="m6 4 4 4-4 4" />, 11)
export const More = icon(<><circle cx="3.5" cy="8" r=".8" fill="currentColor" /><circle cx="8" cy="8" r=".8" fill="currentColor" /><circle cx="12.5" cy="8" r=".8" fill="currentColor" /></>, 16)
/** What something is dragged by. */
export const Grip = icon(<><circle cx="6" cy="4" r=".8" fill="currentColor" /><circle cx="6" cy="8" r=".8" fill="currentColor" /><circle cx="6" cy="12" r=".8" fill="currentColor" /><circle cx="10" cy="4" r=".8" fill="currentColor" /><circle cx="10" cy="8" r=".8" fill="currentColor" /><circle cx="10" cy="12" r=".8" fill="currentColor" /></>, 12)
/** What opens the screens and accounts where there's no room to keep them in sight. */
export const Stacked = icon(<path d="M2.5 4.5h11M2.5 8h11M2.5 11.5h11" />, 16)
export const Grid = icon(<><rect x="2" y="2" width="5" height="5" rx="1" /><rect x="9" y="2" width="5" height="5" rx="1" /><rect x="2" y="9" width="5" height="5" rx="1" /><rect x="9" y="9" width="5" height="5" rx="1" /></>)
export const Lines = icon(<path d="M5.5 4H14M5.5 8H14M5.5 12H14M2 4h.1M2 8h.1M2 12h.1" />)
export const Eye = icon(<><path d="M1.5 8S4 3.5 8 3.5 14.5 8 14.5 8 12 12.5 8 12.5 1.5 8 1.5 8Z" /><circle cx="8" cy="8" r="1.8" /></>)
export const Month = icon(<><rect x="2" y="3" width="12" height="11" rx="1.5" /><path d="M2 6.5h12M5 1.5V4M11 1.5V4" /></>)
export const Payday = icon(<><circle cx="8" cy="8" r="6.5" /><path d="M10 6c-.4-.7-1.1-1-2-1-1.2 0-2 .6-2 1.5 0 2 4 1 4 3 0 .9-.8 1.5-2 1.5-1 0-1.7-.4-2-1M8 3.8v8.4" strokeWidth="1.2" /></>, 12)
export const Bolt = icon(<path d="M9 1.5 3.5 9H8l-1 5.5L12.5 7H8z" />)
export const Up = icon(<path d="M4 12 12 4M6 4h6v6" />, 11)
export const Down = icon(<path d="m4 4 8 8M12 6v6H6" />, 11)
/** Something is kept with it. */
export const Clip = ({ label }: { readonly label: string }) => (
  <svg width={11} height={11} viewBox="0 0 16 16" fill="none" stroke="currentColor" strokeWidth="1.5" strokeLinecap="round" role="img" aria-label={label}>
    <path d="m13 7-5.6 5.6a3 3 0 0 1-4.3-4.2l6-6a2 2 0 0 1 2.9 2.8l-6 6a1 1 0 0 1-1.4-1.4L10 4.4" />
  </svg>
)
export const House = icon(<path d="M2 7.5 8 2.5l6 5M3.5 6.5V13.5h9V6.5M6.5 13.5V9.5h3v4" />)
export const Magnifier = icon(<><circle cx="7" cy="7" r="4.5" /><path d="m10.5 10.5 3.5 3.5" /></>)
export const Tray = icon(<path d="M8 2v7M5 6.5 8 9.5l3-3M2 10v2.5A1.5 1.5 0 0 0 3.5 14h9a1.5 1.5 0 0 0 1.5-1.5V10" />)
export const History = icon(<><path d="M2.5 8a5.5 5.5 0 1 0 1.6-3.9L2.5 5.7M2.5 2.5v3.2h3.2" /><path d="M8 5v3.2l2.2 1.3" /></>)
export const Cart = icon(<><path d="M1.5 2.5h2l1.7 7.5h7.3l1.5-5.5H4" /><circle cx="6" cy="13" r="1" /><circle cx="11.5" cy="13" r="1" /></>)
export const Lock = icon(<><rect x="3" y="7" width="10" height="7" rx="1.5" /><path d="M5 7V5a3 3 0 0 1 6 0v2" /></>)
export const Plus = icon(<path d="M8 3v10M3 8h10" />)
export const Info = icon(<><circle cx="8" cy="8" r="6.5" /><path d="M8 7.3v3.8M8 4.8v.1" /></>)
export const ArrowUp = icon(<path d="M8 13V3M4 7l4-4 4 4" />, 12)
export const ArrowDown = icon(<path d="M8 3v10M4 9l4 4 4-4" />, 12)
export const Minus = icon(<path d="M3 8h10" />)
export const Growth = icon(<path d="M3 13.5V9.5M8 13.5V6M13 13.5V2.5" strokeWidth="2.2" />)
export const Sunset = icon(<><path d="M1.5 11.5h13M4 14h8M4.5 11.5a3.5 3.5 0 0 1 7 0M8 2.5v2.5M2.8 5.8l1.4 1.4M13.2 5.8l-1.4 1.4" /></>)
export const Pie = icon(<><circle cx="8" cy="8" r="6" /><path d="M8 2v6l4.2 4.2" /></>)
export const Repeat = icon(<><path d="M2.5 8a5.5 5.5 0 0 1 9.4-3.9L13.5 6M13.5 2.5V6H10M13.5 8a5.5 5.5 0 0 1-9.4 3.9L2.5 10M2.5 13.5V10H6" /></>)
export const Bars = icon(<path d="M2.5 3.5h11M2.5 8h7.5M2.5 12.5h4" strokeWidth="2.2" />)
export const Pencil = icon(<path d="M10.8 2.7 13.3 5.2 5.4 13.1 2.3 13.7 2.9 10.6zM9.2 4.3l2.5 2.5" />)
export const Trash = icon(<path d="M2.5 4.5h11M6 4.5V2.5h4v2M4 4.5l.7 9h6.6l.7-9M6.8 7v4M9.2 7v4" />)
export const Hand = icon(<path d="M5.5 8.5V4a1 1 0 0 1 2 0v3.5V2.7a1 1 0 0 1 2 0v4.8V4a1 1 0 0 1 2 0v6a4.2 4.2 0 0 1-4.2 4.2c-1.7 0-2.7-.8-3.5-2.2L2.4 9.4a1 1 0 0 1 1.7-1z" />)
export const Gear = icon(<><circle cx="8" cy="8" r="2.2" /><path d="M8 1.8v2M8 12.2v2M1.8 8h2M12.2 8h2M3.6 3.6l1.4 1.4M11 11l1.4 1.4M12.4 3.6 11 5M5 11l-1.4 1.4" /></>)
