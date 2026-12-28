import { type AccountGroupId, accountGroups, groupOf } from "../contexts/ledger/index.ts"
import { type AccountId, Money } from "../shared-kernel/index.ts"
import { groupTotal, type GroupView } from "./account-view.ts"

/*
 * Sections someone made in the sidebar, for accounts they want to see together. Like the order of the groups, a
 * preference of this computer: an account's kind, and so what it counts as everywhere else, stays what it was.
 */

export type SectionId = `section-${string}`
export interface Section {
  readonly id: SectionId
  readonly name: string
  /** In the order they're listed. An account is in one section at most. Those of another household are left alone. */
  readonly accounts: ReadonlyArray<AccountId>
}
export type Sections = ReadonlyArray<Section>
/** What the sidebar lists accounts under: the group their kind is in, or a section. */
export type HeadingId = AccountGroupId | SectionId

export const isSection = (id: string): id is SectionId => id.startsWith("section-")

// ── Kept as text ────────────────────────────────────────────────────────────────────────────────────────────────────

/** What was saved, without what can't be one. */
export const readSections = (text: string | undefined): Sections => {
  try {
    const saved: unknown = JSON.parse(text ?? "[]")
    if (!Array.isArray(saved)) return []
    return (saved as ReadonlyArray<Partial<Record<keyof Section, unknown>> | null>).reduce<Sections>((all, s) => {
      const id = s?.id, name = typeof s?.name === "string" ? s.name.trim() : ""
      if (typeof id !== "string" || !isSection(id) || name === "" || all.some((x) => x.id === id)) return all
      const accounts = Array.isArray(s?.accounts) ? s.accounts.filter((a): a is AccountId => typeof a === "string") : []
      return [...all, { id, name, accounts: [...new Set(accounts)].filter((a) => !all.some((x) => x.accounts.includes(a))) }]
    }, [])
  } catch {
    return []
  }
}
export const writeSections = (all: Sections): string => JSON.stringify(all)

// ── Making them ─────────────────────────────────────────────────────────────────────────────────────────────────────

/** Why one can't be called that, if it can't. */
export const nameProblem = (all: Sections, typed: string, own?: SectionId): string | undefined => {
  const name = typed.trim(), same = (other: string) => other.toLowerCase() === name.toLowerCase()
  return name === "" ? "Give it a name."
    : accountGroups.some((g) => same(g.name)) || all.some((s) => s.id !== own && same(s.name)) ? `There's already a “${name}” in the sidebar.`
    : undefined
}
export const withSection = (all: Sections, id: SectionId, name: string): Sections => [...all, { id, name: name.trim(), accounts: [] }]
export const renamed = (all: Sections, id: SectionId, name: string): Sections => all.map((s) => (s.id === id ? { ...s, name: name.trim() } : s))
/** Its accounts are back in the groups of their kinds. */
export const withoutSection = (all: Sections, id: SectionId): Sections => all.filter((s) => s.id !== id)

// ── What's in them ──────────────────────────────────────────────────────────────────────────────────────────────────

export const sectionOf = (all: Sections, account: AccountId): SectionId | undefined => all.find((s) => s.accounts.includes(account))?.id

/** Back in the group of its kind. */
export const takenOut = (all: Sections, account: AccountId): Sections =>
  all.map((s) => (s.accounts.includes(account) ? { ...s, accounts: s.accounts.filter((a) => a !== account) } : s))

/** Puts an account in a section: in the place of another one there, or last. */
export const putIn = (all: Sections, account: AccountId, section: SectionId, onto?: AccountId): Sections => {
  const to = all.find((s) => s.id === section)
  if (!to || account === onto) return all
  // Where the other one was before anything moved, so one from above it ends up below it.
  const at = onto === undefined ? -1 : to.accounts.indexOf(onto)
  return takenOut(all, account).map((s) => (s.id === section ? { ...s, accounts: s.accounts.toSpliced(at < 0 ? s.accounts.length : at, 0, account) } : s))
}

// ── As the sidebar lists them ───────────────────────────────────────────────────────────────────────────────────────

export interface SidebarGroup extends Omit<GroupView, "id"> { readonly id: HeadingId }

/**
 * The groups without what's in a section, then the sections. A group with nothing left isn't listed; a section is, to
 * have something put in it. A section's total is what its accounts have less what they owe.
 */
export const sidebarGroups = (groups: ReadonlyArray<GroupView>, all: Sections): ReadonlyArray<SidebarGroup> => {
  const every = groups.flatMap((g) => g.accounts)
  return [
    ...groups.flatMap((g) => {
      const accounts = g.accounts.filter((a) => sectionOf(all, a.account.id) === undefined)
      return accounts.length === 0 ? [] : [{ ...g, accounts, total: groupTotal(accountGroups.find((x) => x.id === g.id)!.owed, accounts) }]
    }),
    ...all.map(({ accounts: ids, id, name }) => {
      const accounts = ids.flatMap((a) => every.filter((x) => x.account.id === a))
      return { id, name, accounts, total: Money.sum(accounts.map((a) => a.balance)) }
    })
  ]
}

/** Where an account can be put from here: every section it isn't in, and the group of its kind when it's in one. */
export const placesFor = (all: Sections, account: GroupView["accounts"][number]["account"]): ReadonlyArray<{ readonly id: HeadingId; readonly name: string }> => {
  const now = sectionOf(all, account.id), { id, name } = groupOf(account)
  return [...all.filter((s) => s.id !== now).map((s) => ({ id: s.id, name: s.name })), ...(now === undefined ? [] : [{ id, name }])]
}
