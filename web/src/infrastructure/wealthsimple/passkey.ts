import { at, isJson, type Json } from "./translate.ts"

/*
 * Signing in with a passkey. A passkey for wealthsimple.com only signs in a browser that's on Wealthsimple's own page, so the
 * person runs this there and brings back what it copies.
 */

/** For the browser's console, on Wealthsimple's page. It only asks the browser to sign the challenge, and copies that. */
export const snippetFor = (options: Json): string => `(() => {
  if (location.origin !== "https://my.wealthsimple.com") throw new Error("Open the Wealthsimple sign-in page first.")
  const copyFromConsole = copy
  const publicKey = PublicKeyCredential.parseRequestOptionsFromJSON(${JSON.stringify(options)})
  // The browser only asks for a passkey on a page that was just clicked.
  document.addEventListener("click", async () => {
    const say = (words) => { console.info(words); alert(words) }
    try {
      const credential = await navigator.credentials.get({ publicKey })
      if (!credential) throw new Error("No passkey was given.")
      const signed = JSON.stringify(credential.toJSON())
      try { await navigator.clipboard.writeText(signed) } catch { copyFromConsole(signed) }
      say("Copied. Go back to Financy and choose Paste and sign in.")
    } catch (e) { say("Passkey: " + e.message) }
  }, { once: true, capture: true })
  console.info("Now click anywhere on the Wealthsimple page.")
})()`

/** What the browser signed, or undefined when that isn't what was brought back. */
export const readSigned = (pasted: string): Json | undefined => {
  try {
    const signed: unknown = JSON.parse(pasted.trim())
    const isWhole = isJson(signed) && signed.type === "public-key" && typeof signed.id === "string" && typeof signed.rawId === "string"
      && ["authenticatorData", "clientDataJSON", "signature"].every((part) => typeof at(signed, "response", part) === "string")
    return isWhole ? signed : undefined
  } catch {
    return undefined
  }
}
