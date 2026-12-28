/*
 * The sidebar's screens and groups the way the person put them. A preference of this computer, not part of the household:
 * so it's read from plain text, and forgives what an older or newer app wrote.
 */

export interface Arrangement<Id extends string> {
  /** Every one of them once, in the order picked. */
  readonly order: ReadonlyArray<Id>
  /** Screens left out of the sidebar, or groups folded to their heading. */
  readonly put: ReadonlySet<Id>
}

/** One added since goes in after the one it usually follows. */
const complete = <Id extends string>(usual: ReadonlyArray<Id>, saved: ReadonlyArray<string>): ReadonlyArray<Id> =>
  usual.reduce<ReadonlyArray<Id>>((order, id, i) => {
    if (order.includes(id)) return order
    const before = usual.slice(0, i).findLast((x) => order.includes(x))
    return order.toSpliced(before === undefined ? 0 : order.indexOf(before) + 1, 0, id)
  }, [...new Set(saved)].filter((id): id is Id => (usual as ReadonlyArray<string>).includes(id)))

export const usualArrangement = <Id extends string>(usual: ReadonlyArray<Id>): Arrangement<Id> => ({ order: usual, put: new Set() })
export const isUsual = <Id extends string>(a: Arrangement<Id>, usual: ReadonlyArray<Id>): boolean =>
  a.put.size === 0 && a.order.every((id, i) => id === usual[i])

/** The same, for what there is now: without what's gone, and with what's new. */
export const fitted = <Id extends string>(a: Arrangement<Id>, usual: ReadonlyArray<Id>): Arrangement<Id> =>
  ({ order: complete(usual, a.order), put: new Set(usual.filter((id) => a.put.has(id))) })

/** What was saved, fitted to what the app has now. */
export const readArrangement = <Id extends string>(usual: ReadonlyArray<Id>, text: string | undefined): Arrangement<Id> => {
  const list = (x: unknown): ReadonlyArray<string> => (Array.isArray(x) ? x.filter((v) => typeof v === "string") : [])
  try {
    const { order, put } = JSON.parse(text ?? "{}") as { readonly order?: unknown; readonly put?: unknown }
    return { order: complete(usual, list(order)), put: new Set(usual.filter((id) => list(put).includes(id))) }
  } catch {
    return usualArrangement(usual)
  }
}
export const writeArrangement = <Id extends string>({ order, put }: Arrangement<Id>): string => JSON.stringify({ order, put: [...put] })

/** Takes the other one's place: the ones between shift toward where it came from. */
export const ontoPlaceOf = <Id extends string>(a: Arrangement<Id>, id: Id, other: Id): Arrangement<Id> => {
  const from = a.order.indexOf(id), to = a.order.indexOf(other)
  return from < 0 || to < 0 ? a : { ...a, order: a.order.toSpliced(from, 1).toSpliced(to, 0, id) }
}

/** The one above (-1) or below (1) among those in view, to trade places with. */
export const neighbour = <Id extends string>({ order }: Arrangement<Id>, id: Id, by: -1 | 1, isInView: (id: Id) => boolean): Id | undefined => {
  const seen = order.filter((x) => x === id || isInView(x))
  return seen[seen.indexOf(id) + by]
}
/** Trades places, so what isn't in view between them stays where it is. */
export const moved = <Id extends string>(a: Arrangement<Id>, id: Id, by: -1 | 1, isInView: (id: Id) => boolean): Arrangement<Id> => {
  const other = neighbour(a, id, by, isInView)
  return other === undefined ? a : { ...a, order: a.order.map((x) => (x === id ? other : x === other ? id : x)) }
}
export const toggled = <Id extends string>(a: Arrangement<Id>, id: Id): Arrangement<Id> => ({
  ...a, put: new Set(a.put.has(id) ? [...a.put].filter((x) => x !== id) : [...a.put, id])
})

// ── The screens ─────────────────────────────────────────────────────────────────────────────────────────────────────

/** In the usual order. */
export const screens = [
  { id: "overview", name: "Overview" }, { id: "cashFlow", name: "Cash flow" }, { id: "whereItWent", name: "Where it went" }, { id: "calendar", name: "Calendar" },
  { id: "scheduled", name: "Scheduled" }, { id: "budget", name: "Budget" }, { id: "bills", name: "Bills" }, { id: "pay", name: "Pay" }, { id: "investments", name: "Investments" }, { id: "items", name: "Items" }, { id: "mortgage", name: "Mortgage" },
  { id: "plan", name: "Plan" }, { id: "import", name: "Import" }, { id: "activity", name: "Activity" }
] as const
export type Screen = (typeof screens)[number]["id"]
export const usualScreens: ReadonlyArray<Screen> = screens.map((s) => s.id)

/** The sidebar never has none: if every one was hidden, none is. */
export const withAScreen = (a: Arrangement<Screen>): Arrangement<Screen> => (a.order.every((id) => a.put.has(id)) ? { ...a, put: new Set() } : a)
/** The ones the sidebar has. */
export const shownScreens = (a: Arrangement<Screen>): ReadonlyArray<Screen> => {
  const { order, put } = withAScreen(a)
  return order.filter((id) => !put.has(id))
}
export const hiddenScreens = (a: Arrangement<Screen>): ReadonlyArray<Screen> => {
  const { order, put } = withAScreen(a)
  return order.filter((id) => put.has(id))
}
