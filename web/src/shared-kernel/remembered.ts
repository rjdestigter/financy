/** Works something out once for each thing it's worked out from. Only for things that never change. */
export const remembered = <From extends object, To>(work: (from: From) => To): ((from: From) => To) => {
  const known = new WeakMap<From, To>()
  return (from) => {
    if (known.has(from)) return known.get(from) as To
    const to = work(from)
    known.set(from, to)
    return to
  }
}
