import { randomUUID } from "node:crypto"
import { homedir } from "node:os"
import { join } from "node:path"
import { app, type BrowserWindow, ipcMain, type IpcMainInvokeEvent, type WebContents } from "electron"
import { no } from "../src/application/assistant/relay.ts"
import type { ToClaude } from "../src/application/assistant/connecting.ts"
import { claudeSettingsPath, connectClaude, type Started, toConnect } from "../src/infrastructure/connector/claude-settings.ts"
import { type Listening, listenAt } from "../src/infrastructure/connector/listening.ts"
import { keyFile, socketPath } from "../src/infrastructure/connector/places.ts"

/* Passes on what a connector asks to the page, which has the household, and the page's answer back. */

/**
 * Lets the page connect an AI app to this copy, whose program runs the connector beside this file. A copy for checks only touches the settings file
 * it's given.
 */
export const handleConnecting = (isForChecks: boolean, today: () => string, fromPage: <A>(work: (...asked: ReadonlyArray<unknown>) => Promise<A>) => (event: IpcMainInvokeEvent, ...asked: ReadonlyArray<unknown>) => Promise<A>): void => {
  const { env, execPath, platform } = process
  const started: Started = {
    command: execPath, args: [join(import.meta.dirname, "financy-mcp.js")], env: { ELECTRON_RUN_AS_NODE: "1" },
    // An AppImage says where it unpacked itself, to what it starts as well.
    ...(env.APPIMAGE && env.APPDIR ? { mountedAt: env.APPDIR } : {})
  }
  const file = isForChecks ? env.FINANCES_CLAUDE_CONFIG || undefined : claudeSettingsPath({ platform, home: homedir(), env })
  ipcMain.handle("connecting:look", fromPage(() => toConnect(file, started, platform)))
  ipcMain.handle("connecting:claude", fromPage(async (shown) => {
    const { name, replaces } = (shown ?? {}) as Partial<Record<keyof ToClaude, unknown>>
    if (file === undefined) return "A test copy doesn't change Claude's settings."
    if (typeof name !== "string" || (replaces !== undefined && typeof replaces !== "string")) return "That isn't a change to make."
    return connectClaude(file, started, today(), { name, ...(replaces === undefined ? {} : { replaces }) }).then(() => undefined, (e: unknown) => (e instanceof Error ? e.message : String(e)))
  }))
}

/** How long a page is given to load, in ms. */
const loadsWithin = 20_000
/** The longest it's waited for once it's there. The two together are a little less than the connector waits, so it's told why. */
const answersWithin = 90_000

interface AssistantsOver {
  readonly household: string
  readonly isOwnPage: (url: string | undefined) => boolean
  readonly isQuitting: () => boolean
  readonly window: () => BrowserWindow | undefined
}

export const letAssistantsIn = ({ household, isOwnPage, isQuitting, window }: AssistantsOver): void => {
  let page: WebContents | undefined, listening: Promise<Listening | undefined> | undefined
  const heard = new WeakSet<WebContents>()
  const waiting = new Map<string, (line: string | undefined) => void>()
  const settle = (id: string, line: string | undefined): void => {
    waiting.get(id)?.(line)
    waiting.delete(id)
  }
  /** Those waiting for a page that's loading. */
  const forPage = new Set<() => void>()
  const pageThere = (): Promise<void> => page && !page.isDestroyed() ? Promise.resolve() : new Promise((resolve) => {
    const go = (): void => {
      clearTimeout(timer)
      forPage.delete(go)
      resolve()
    }, timer = setTimeout(go, loadsWithin)
    forPage.add(go)
  })
  const answer = async (line: string): Promise<string | undefined> => {
    await pageThere()
    if (isQuitting()) return JSON.stringify(no("The Financy app is closing."))
    if (!page || page.isDestroyed()) return JSON.stringify(no("Financy's window isn't answering. Tell the user to look at it, or to quit Financy and open it again."))
    const id = randomUUID(), said = new Promise<string | undefined>((resolve) => waiting.set(id, resolve))
    const late = setTimeout(() => settle(id, JSON.stringify(no("The Financy app isn't answering. Look in the app whether anything changed before you try again."))), answersWithin)
    page.send("assistant:asked", id, line)
    return said.finally(() => clearTimeout(late))
  }
  const gone = (one: WebContents) => (): void => {
    if (page !== one) return
    page = undefined
    for (const id of waiting.keys()) settle(id, undefined)
  }

  // Only once the page can answer: until then a connector waits as it does for an app that's still starting.
  ipcMain.on("assistant:ready", (event) => {
    if (!isOwnPage(event.senderFrame?.url)) return
    const { sender } = event
    if (!heard.has(sender)) {
      heard.add(sender)
      sender.on("render-process-gone", gone(sender)).on("destroyed", gone(sender))
        // Going back to a screen is the same page still.
        .on("did-start-navigation", ({ isMainFrame, isSameDocument }) => { if (isMainFrame && !isSameDocument) gone(sender)() })
    }
    page = sender
    for (const go of [...forPage]) go()
    listening ??= listenAt(socketPath(household, process.platform), process.platform, answer, { keyFile: keyFile(household, process.platform) }).catch((e: unknown) => {
      // The next page tries again.
      listening = undefined
      sender.send("assistant:trouble", `AI assistants can't reach the app: ${e instanceof Error ? e.message : String(e)}`)
      return undefined
    })
  })
  ipcMain.on("assistant:answered", (event, id: unknown, line: unknown) => {
    if (isOwnPage(event.senderFrame?.url) && typeof id === "string") settle(id, typeof line === "string" ? line : undefined)
  })
  ipcMain.on("assistant:attention", (event) => {
    const here = window()
    if (!isOwnPage(event.senderFrame?.url) || !here || here.isFocused()) return
    if (process.platform === "darwin") app.dock?.bounce("informational")
    else {
      here.flashFrame(true)
      here.once("focus", () => here.flashFrame(false))
    }
  })
  app.on("will-quit", () => void listening?.then((l) => l?.stop()))
}
