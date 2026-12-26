import { randomUUID } from "node:crypto"
import { app, type BrowserWindow, ipcMain, type WebContents } from "electron"
import { no } from "../src/application/assistant/relay.ts"
import { type Listening, listenAt } from "../src/infrastructure/connector/listening.ts"
import { socketPath } from "../src/infrastructure/connector/places.ts"

/* Passes on what a connector asks to the page, which has the household, and the page's answer back. */

interface AssistantsOver {
  readonly household: string
  readonly isOwnPage: (url: string | undefined) => boolean
  readonly isQuitting: () => boolean
  readonly window: () => BrowserWindow | undefined
}

export const letAssistantsIn = ({ household, isOwnPage, isQuitting, window }: AssistantsOver): void => {
  let page: WebContents | undefined, listening: Promise<Listening | undefined> | undefined
  const waiting = new Map<string, (line: string | undefined) => void>()
  const settle = (id: string, line: string | undefined): void => {
    waiting.get(id)?.(line)
    waiting.delete(id)
  }
  const answer = (line: string): Promise<string | undefined> => {
    if (isQuitting()) return Promise.resolve(JSON.stringify(no("The Financy app is closing.")))
    if (!page || page.isDestroyed()) return Promise.resolve(undefined)
    const id = randomUUID(), said = new Promise<string | undefined>((resolve) => waiting.set(id, resolve))
    page.send("assistant:asked", id, line)
    return said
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
    if (page !== sender) sender.on("render-process-gone", gone(sender)).on("destroyed", gone(sender)).on("did-start-loading", gone(sender))
    page = sender
    listening ??= listenAt(socketPath(household, process.platform), process.platform, answer).catch((e: unknown) => {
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
