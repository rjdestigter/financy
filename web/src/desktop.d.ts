import type { DownloadsFolder } from "./application/downloads.ts"
import type { RawFolder } from "./infrastructure/household-file/folder.ts"

/** What the desktop app adds to the page. Missing in a browser. */
export interface Desktop {
  /** Without `alone`: there's one window, so nobody else to wait for, and what `work` gives wouldn't survive the crossing. */
  readonly folder: Omit<RawFolder, "alone">
  /** Bank files in Downloads, which can only be read. */
  readonly downloads: DownloadsFolder
  /** The menus along the top of the window or the screen. They show which screens there are, and tell what was chosen in them. */
  readonly menu: {
    /** Nothing while no household is open, and then nothing that needs one can be chosen. */
    readonly show: (screens: { readonly shown: ReadonlyArray<string>; readonly hidden: ReadonlyArray<string> } | undefined) => void
    /** Gives the way to stop listening. */
    readonly onChosen: (run: (command: string) => void) => () => void
  }
  /** `work` says whether everything is saved. */
  readonly beforeClosing: (work: () => Promise<boolean>) => void
}

declare global {
  interface Window {
    readonly financyDesktop?: Desktop
  }
}
