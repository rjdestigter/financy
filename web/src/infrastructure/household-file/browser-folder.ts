import type { RawFolder } from "./folder.ts"

const store = "files"

const done = <T>(request: IDBRequest<T>): Promise<T> =>
  new Promise((resolve, reject) => {
    request.onsuccess = () => resolve(request.result)
    request.onerror = () => reject(request.error)
  })

const openDatabase = (name: string): Promise<IDBDatabase> => {
  const request = indexedDB.open(name, 1)
  request.onupgradeneeded = () => request.result.createObjectStore(store)
  return done(request)
}

/** A folder in this browser's own storage, for this site only. Nothing leaves the computer. */
export const browserFolder = (name = "financy"): RawFolder => {
  let database: Promise<IDBDatabase> | undefined
  const files = async (mode: IDBTransactionMode): Promise<IDBTransaction> => {
    database ??= openDatabase(name).catch((e) => {
      database = undefined
      throw e
    })
    return (await database).transaction(store, mode, { durability: "strict" })
  }
  /** Written means on disk: when the transaction completes, not when the request does. */
  const finished = (t: IDBTransaction): Promise<void> =>
    new Promise((resolve, reject) => {
      t.oncomplete = () => resolve()
      t.onabort = () => reject(t.error)
    })

  return {
    read: async (file) => {
      const found: unknown = await done((await files("readonly")).objectStore(store).get(file))
      return typeof found === "string" ? found : null
    },
    list: async () => {
      const names = await done((await files("readonly")).objectStore(store).getAllKeys())
      return names.filter((n) => typeof n === "string")
    },
    replace: async (all) => {
      const t = await files("readwrite")
      for (const { name, text } of all) t.objectStore(store).put(text, name)
      await finished(t)
    },
    create: async (file, text) => {
      const t = await files("readwrite")
      const all = t.objectStore(store)
      const ends = finished(t)
      const free = (await done(all.getKey(file))) === undefined
      if (free) all.put(text, file)
      await ends
      return free
    },
    alone: async (work) => await navigator.locks.request(`${name} household`, work)
  }
}
