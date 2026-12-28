import { contextBridge, ipcRenderer } from "electron"
import type { Desktop } from "../src/desktop.d.ts"

/** The only door between the page and the computer: what to do with the household's own folder, what was changed in it, the bank files in Downloads, copies of bills, reading at Wealthsimple, where all of it is, light or dark, the menus, the menu bar, assistants, and closing. */
const desktop: Desktop = {
  folder: {
    read: (name) => ipcRenderer.invoke("folder:read", name),
    list: () => ipcRenderer.invoke("folder:list"),
    replace: (files) => ipcRenderer.invoke("folder:replace", files),
    create: (name, text) => ipcRenderer.invoke("folder:create", name, text)
  },
  activity: {
    read: () => ipcRenderer.invoke("activity:read"),
    add: (lines) => ipcRenderer.invoke("activity:add", lines),
    remove: (lines) => ipcRenderer.invoke("activity:remove", lines),
    clear: () => ipcRenderer.invoke("activity:clear")
  },
  downloads: {
    list: () => ipcRenderer.invoke("downloads:list"),
    read: (seen) => ipcRenderer.invoke("downloads:read", seen)
  },
  documents: {
    keep: (from, as) => ipcRenderer.invoke("documents:keep", from, as),
    choose: () => ipcRenderer.invoke("documents:choose"),
    open: (name) => ipcRenderer.invoke("documents:open", name)
  },
  whereKept: {
    look: () => ipcRenderer.invoke("where-kept:look"),
    show: (which) => ipcRenderer.invoke("where-kept:show", which),
    choose: () => ipcRenderer.invoke("where-kept:choose"),
    moveThere: () => ipcRenderer.invoke("where-kept:moveThere"),
    useTheOneThere: () => ipcRenderer.invoke("where-kept:useTheOneThere"),
    moveBack: () => ipcRenderer.invoke("where-kept:moveBack"),
    useCopyLeft: () => ipcRenderer.invoke("where-kept:useCopyLeft")
  },
  appearance: { show: (appearance) => ipcRenderer.send("appearance:show", appearance) },
  wealthsimple: {
    signedIn: () => ipcRenderer.invoke("wealthsimple:signedIn"),
    signIn: (typed) => ipcRenderer.invoke("wealthsimple:signIn", typed),
    startPasskey: () => ipcRenderer.invoke("wealthsimple:startPasskey"),
    finishPasskey: () => ipcRenderer.invoke("wealthsimple:finishPasskey"),
    stopSigningIn: () => ipcRenderer.invoke("wealthsimple:stopSigningIn"),
    signOut: () => ipcRenderer.invoke("wealthsimple:signOut"),
    read: (what) => ipcRenderer.invoke("wealthsimple:read", what)
  },
  menu: {
    show: (screens) => ipcRenderer.send("menu:show", screens),
    onChosen: (run) => {
      const chosen = (_: unknown, command: string) => run(command)
      ipcRenderer.on("menu:chosen", chosen)
      return () => ipcRenderer.off("menu:chosen", chosen)
    }
  },
  menuBar: { show: (now) => ipcRenderer.send("menu-bar:show", now) },
  assistant: {
    onAsked: (answer) => {
      const asked = (_: unknown, id: string, line: string) =>
        void answer(line).then((said) => ipcRenderer.send("assistant:answered", id, said), () => ipcRenderer.send("assistant:answered", id))
      ipcRenderer.on("assistant:asked", asked)
      ipcRenderer.send("assistant:ready")
      return () => ipcRenderer.off("assistant:asked", asked)
    },
    onTrouble: (tell) => {
      const told = (_: unknown, why: string) => tell(why)
      ipcRenderer.on("assistant:trouble", told)
      return () => ipcRenderer.off("assistant:trouble", told)
    },
    callForAttention: () => ipcRenderer.send("assistant:attention")
  },
  connecting: {
    look: () => ipcRenderer.invoke("connecting:look"),
    connectClaude: (shown) => ipcRenderer.invoke("connecting:claude", shown)
  },
  beforeClosing: (work) => {
    ipcRenderer.on("closing", () => void work().then((isSaved) => ipcRenderer.send("closed", isSaved), () => ipcRenderer.send("closed", false)))
  }
}

contextBridge.exposeInMainWorld("financyDesktop", desktop)
