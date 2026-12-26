import { Context, Effect, Layer } from "effect"
import { StoreFailed } from "../../application/refusals.ts"

/**
 * The folder a household is kept in, as plainly as a disk or a browser can offer it. The rules about what may be written
 * live in the repository; this only does as it's told, and never half of it.
 */
export interface RawFolder {
  /** The whole file, or null when there's none. */
  readonly read: (name: string) => Promise<string | null>
  /** Writes the whole file in one step: afterwards it's either the old text or the new. */
  readonly replace: (name: string, text: string) => Promise<void>
  /** Makes the file only if there's none with that name, and says whether it did. */
  readonly create: (name: string, text: string) => Promise<boolean>
  /** Runs `work` while nothing else, such as another tab, is saving. */
  readonly alone: <A>(work: () => Promise<A>) => Promise<A>
}

export interface FolderShape {
  readonly read: (name: string) => Effect.Effect<string | null, StoreFailed>
  readonly replace: (name: string, text: string) => Effect.Effect<void, StoreFailed>
  readonly create: (name: string, text: string) => Effect.Effect<boolean, StoreFailed>
  readonly alone: <A, E>(work: Effect.Effect<A, E>) => Effect.Effect<A, E | StoreFailed>
}

const attempt = <A>(run: () => Promise<A>): Effect.Effect<A, StoreFailed> =>
  Effect.tryPromise({
    try: run,
    catch: (e) => new StoreFailed({ detail: e instanceof Error ? e.message : String(e) })
  })

export class Folder extends Context.Service<Folder, FolderShape>()("financy/Folder") {
  static readonly from = (raw: RawFolder): Layer.Layer<Folder> =>
    Layer.succeed(Folder, {
      read: (name) => attempt(() => raw.read(name)),
      replace: (name, text) => attempt(() => raw.replace(name, text)),
      create: (name, text) => attempt(() => raw.create(name, text)),
      // The outcome crosses the promise as a value, so a refusal keeps its type.
      alone: (work) =>
        Effect.flatMap(Effect.context<never>(), (context) =>
          Effect.flatten(attempt(() => raw.alone(() => Effect.runPromiseWith(context)(Effect.exit(work))))))
    })
}
