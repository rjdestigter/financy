import type { RawFolder } from "./infrastructure/household-file/folder.ts"

/** What the desktop app adds to the page. Missing in a browser. */
export interface Desktop {
  /** Without `alone`: there's one window, so nobody else to wait for, and what `work` gives wouldn't survive the crossing. */
  readonly folder: Omit<RawFolder, "alone">
  readonly beforeClosing: (work: () => Promise<void>) => void
}

declare global {
  interface Window {
    readonly financyDesktop?: Desktop
  }
}
