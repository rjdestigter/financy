import { spawn } from "node:child_process"
import { homedir } from "node:os"
import { dirname, join } from "node:path"
import { createInterface } from "node:readline"
import { setTimeout as wait } from "node:timers/promises"
import { type Catalogue, relayVersion } from "../src/application/assistant/relay.ts"
import { askApp } from "../src/infrastructure/connector/asking.ts"
import { householdFolder, keyFile, socketPath } from "../src/infrastructure/connector/places.ts"
import { connectorOver } from "../src/infrastructure/connector/server.ts"

/*
 * What an AI app starts to reach Financy. It's run by the app's own program as plain Node (`ELECTRON_RUN_AS_NODE`), so there's nothing else to install.
 * It never opens the household's file.
 */

/** The app's list on the day this was built, put in by the build. */
declare const builtInCatalogue: Catalogue

const { env, execPath, platform } = process
const isInstalled = import.meta.dirname.includes("app.asar"), testFolder = isInstalled ? undefined : env.FINANCY_FOLDER || undefined
const household = householdFolder({ platform, home: homedir(), env }, testFolder), path = socketPath(household, platform), key = { keyFile: keyFile(household, platform) }
const log = (said: string): void => void process.stderr.write(`financy-mcp: ${said}\n`)

const openApp = (): void => {
  const { ELECTRON_RUN_AS_NODE: _, ...rest } = env
  // On a Mac the system opens it, as if from the Dock but without bringing it to the front. Its bundle holds the program three folders down.
  const [program, given]: readonly [string, ReadonlyArray<string>] = platform === "darwin" && isInstalled
    ? ["/usr/bin/open", ["-g", dirname(dirname(dirname(execPath))), "--args", "--in-background"]]
    : [execPath, [...(isInstalled ? [] : [join(import.meta.dirname, "../..")]), "--in-background"]]
  const app = spawn(program, given, { detached: true, stdio: "ignore", env: rest })
  app.on("error", (e) => log(`couldn't open the app: ${e.message}`))
  app.unref()
}

const connector = connectorOver({
  builtIn: builtInCatalogue, relay: relayVersion, log, openApp, wait,
  ask: (line) => askApp(path, platform, line, key),
  send: (line) => void process.stdout.write(`${line}\n`)
})

/** Seconds between looks at whether the app's tools changed. 0 turns them off. */
const given = Number(env.FINANCES_MCP_WATCH ?? ""), every = env.FINANCES_MCP_WATCH && Number.isFinite(given) ? given : 30
if (every > 0) setInterval(() => void connector.look(), every * 1000).unref()

// The AI app has gone.
process.stdout.on("error", () => process.exit())
log(`relaying to ${path}`)
// One after another, as they come: a call is answered from what the one before it left.
let last: Promise<unknown> = Promise.resolve()
createInterface({ input: process.stdin }).on("line", (line) => {
  last = last.then(() => connector.take(line))
})
