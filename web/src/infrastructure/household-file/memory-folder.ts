import type { RawFolder } from "./folder.ts"

/** A folder that's only in memory. */
export const memoryFolder = (files: Map<string, string> = new Map()): RawFolder => ({
  read: async (name) => files.get(name) ?? null,
  list: async () => [...files.keys()],
  replace: async (all) => all.forEach(({ name, text }) => files.set(name, text)),
  create: async (name, text) => !files.has(name) && !!files.set(name, text),
  alone: (work) => work()
})
