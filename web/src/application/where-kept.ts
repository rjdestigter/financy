import type { Moment } from "../shared-kernel/index.ts"

/* Where the household is on this computer. Only the desktop app knows, and can move it: a browser keeps it somewhere of its own. */

export interface Place {
  /** The household's own file. */
  readonly file: string
  /** The folder with everything Financy keeps by itself, for deleting it all. */
  readonly everything: string
  /** The folder a person picked for the file, such as one that Google Drive keeps in step. Missing when it's in Financy's own. */
  readonly folder?: string
  /** That folder, or the file in it, isn't there. */
  readonly isMissing: boolean
  /** Other folders it was in, which have an older copy of it. */
  readonly before: ReadonlyArray<string>
  /** When the copy that was left in Financy's own folder was last saved. Missing when none was. */
  readonly copyLeft?: Moment
}

export type Moving =
  /** With what's left to tidy up, if anything. */
  | { readonly isDone: true; readonly problem?: string }
  /** Nothing has changed. `there` is when the file that's in the folder already was last saved: the person may want that one. */
  | { readonly isDone: false; readonly message: string; readonly there?: Moment }

export interface WhereKept {
  readonly look: () => Promise<Place>
  /** Opens its folder in Finder, or what the computer has for it. */
  readonly show: (which: "file" | "everything") => Promise<void>
  /** Has the person pick a folder, and gives its path. It's what the next two are about. */
  readonly choose: () => Promise<string | undefined>
  /** Takes the file there, and keeps the old one under another name. Never over a file that's there. */
  readonly moveThere: () => Promise<Moving>
  /** Goes on with the file that's there already. */
  readonly useTheOneThere: () => Promise<Moving>
  /** Back to Financy's own folder. */
  readonly moveBack: () => Promise<Moving>
  /** For when the folder is gone: goes on with the copy that was left. */
  readonly useCopyLeft: () => Promise<Moving>
}

/** The last part of a path, on any computer. */
export const folderName = (path: string): string => path.split(/[/\\]/).findLast((part) => part !== "") ?? path
