import type { Fact, RecordChange } from "./entry.ts"

/* What's different between two states, record by record. States never change in place, so what's the same object is the same. */

/** What a record says of itself: its name, and its facts in the order they're read. */
export interface Told {
  readonly name: string
  readonly facts: ReadonlyArray<readonly [label: string, text: string | undefined]>
}

/** One kind of record a state holds. */
export interface Records<State, R = unknown> {
  readonly what: string
  readonly of: (state: State) => ReadonlyArray<R>
  readonly idOf: (record: R, at: number) => string
  /** Undefined for what's only kept for going back. */
  readonly tell: (record: R, state: State) => Told | undefined
  /** They have no id of their own. As many as before are the same ones, each in its place; otherwise `idOf` tells them apart as well as it can. */
  readonly goesByPlace?: boolean
  /** The order they're in was picked by someone. */
  readonly isOrdered?: boolean
}
/** Keeps the type of a kind's records to itself, so kinds can be in one list. */
export const records = <State, R>(kind: Records<State, R>): Records<State> => kind as unknown as Records<State>

type Plain = Readonly<Record<string, unknown>>
const isPlain = (x: unknown): x is Plain => typeof x === "object" && x !== null
/** The same all the way down. A part that's missing is the same as one that's undefined. */
export const isAlike = (a: unknown, b: unknown): boolean => {
  if (Object.is(a, b)) return true
  if (!isPlain(a) || !isPlain(b) || Array.isArray(a) !== Array.isArray(b)) return false
  return [...new Set([...Object.keys(a), ...Object.keys(b)])].every((key) => isAlike(a[key], b[key]))
}

const factsOf = (before: Told | undefined, after: Told | undefined): ReadonlyArray<Fact> => {
  const was = new Map(before?.facts), is = new Map(after?.facts)
  return [...new Set([...is.keys(), ...was.keys()])].flatMap((label): ReadonlyArray<Fact> => {
    const from = was.get(label), to = is.get(label)
    return from === to ? [] : [{ label, ...(from === undefined ? {} : { before: from }), ...(to === undefined ? {} : { after: to }) }]
  })
}

/** Two that go by the same id are still two. */
const byId = <R>(all: ReadonlyArray<R>, idOf: (record: R, at: number) => string): ReadonlyMap<string, R> =>
  all.reduce((so, r, i) => {
    const id = idOf(r, i)
    return so.set(so.has(id) ? `${id} (${i + 1})` : id, r)
  }, new Map<string, R>())

const changesOf = <S>(kind: Records<S>, before: S, after: S): ReadonlyArray<RecordChange> => {
  const were = kind.of(before), are = kind.of(after)
  if (were === are) return []
  const idOf = kind.goesByPlace && were.length === are.length ? (_: unknown, at: number) => String(at + 1) : kind.idOf
  const was = byId(were, idOf), is = byId(are, idOf)
  const { what } = kind
  const each = [...new Set([...is.keys(), ...was.keys()])].flatMap((id): ReadonlyArray<RecordChange> => {
    const from = was.get(id), to = is.get(id)
    if (isAlike(from, to)) return []
    const said = from === undefined ? undefined : kind.tell(from, before), says = to === undefined ? undefined : kind.tell(to, after)
    const facts = factsOf(said, says), told = says ?? said
    return [{
      what, id, name: told?.name ?? "", facts, ...(from === undefined ? {} : { was: from }), ...(to === undefined ? {} : { is: to }),
      // Something changed that has no words: only worth keeping.
      ...(told === undefined || (from !== undefined && to !== undefined && facts.length === 0) ? { isAside: true as const } : {})
    }]
  })
  if (!kind.isOrdered) return each
  const [first, then] = [[...was.keys()].filter((id) => is.has(id)), [...is.keys()].filter((id) => was.has(id))]
  return isAlike(first, then) ? each : [...each, { what: "order", id: what, name: "", facts: [], was: first, is: then, isAside: true }]
}

/** Every record that was added, changed or removed between two states. */
export const difference = <S>(kinds: ReadonlyArray<Records<S>>, before: S, after: S): ReadonlyArray<RecordChange> =>
  before === after ? [] : kinds.flatMap((kind) => changesOf(kind, before, after))
