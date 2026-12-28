import type { ReactNode } from "react"
import { Button, Dialog, Heading, Modal } from "react-aria-components"
import { alwaysAllowed } from "../contexts/assistance/index.ts"
import type { Household } from "../contexts/household/index.ts"
import { ConnectAssistant, WhatTheyDid, WhatTheyMay, WhatTools } from "./assistants.tsx"
import { useOpenSettings } from "./open-settings.ts"
import { Problem } from "./problem.tsx"
import { type Session, useServices } from "./services.ts"
import { TakeOut } from "./taking-out.tsx"
import type { AtWealthsimpleNow } from "./use-wealthsimple.ts"
import { folderName } from "../application/where-kept.ts"
import { PathHere, usePlace } from "./where-kept.tsx"

/* Who can see a household's data, where it's kept, and how to take it out or delete it. Every line has to be true of the app it's in: a browser's page and the desktop app differ. */

export const privacyTitle = "Your data and who can see it"

interface Open { readonly household: Household; readonly session: Session; readonly at: AtWealthsimpleNow }

const Part = ({ about, children, id, title }: { readonly id: string; readonly title: string; readonly about: string; readonly children?: ReactNode }) => (
  <section aria-labelledby={`privacy-${id}`}><h2 id={`privacy-${id}`}>{title}</h2><p className="subtitle">{about}</p>{children}</section>
)
const Points = ({ of }: { readonly of: ReadonlyArray<string | false> }) => <ul className="points">{of.map((point) => point !== false && <li key={point}>{point}</li>)}</ul>

const Assistants = ({ open }: { readonly open: Open | undefined }) => (
  <>
    {open && (
      <>
        <ConnectAssistant session={open.session} />
        <h3>What assistants have done</h3>
        <WhatTheyDid household={open.household} session={open.session} />
      </>
    )}
    <p className="hint">Even with both switches off, it can see what's set up, the receipts and bills you've added with their totals, and the names and dates of what repeats in your statements, but not your balances, those amounts or your other transactions. It can also add what you hand it:</p>
    <WhatTools may={alwaysAllowed} />
    {open && <WhatTheyMay household={open.household} session={open.session} listed />}
  </>
)

const Wealthsimple = ({ at }: { readonly at: AtWealthsimpleNow }) => {
  const { signedIn } = at
  return (
    <div className="connection">
      <p className="who">{signedIn ? "Signed in." : "Not signed in."}</p>
      {signedIn && <div className="buttons"><Button className="button" isDisabled={at.isSyncing} onPress={at.onSignOut}>Sign out</Button></div>}
      {at.problem !== undefined && <Problem text={at.problem} />}
    </div>
  )
}

const DeleteOnDesktop = ({ folders }: { readonly folders: ReadonlyArray<string> }) => (
  <>
    <ol className="points">
      <li>Sign out of Wealthsimple above, if you've signed in. That takes the sign-in off this computer.</li>
      <li>Remove Financy from your AI app's connectors or MCP servers, if you've connected one.</li>
      <li>Quit Financy.</li>
      <li>Move this folder to the trash{folders.length > 0 && ", and the files whose names start with “household” in each folder below it"}. Then empty the trash.</li>
    </ol>
    <PathHere which="everything" />
    {folders.map((f) => <p key={f} className="path">{f}</p>)}
    <p className="hint">Copies and spreadsheets you saved from here are where you put them.{folders.length > 0 && " An app that syncs a folder can keep older versions, so empty its trash too."}</p>
  </>
)
const DeleteInBrowser = () => (
  <ol className="points">
    <li>Close every other tab that has Financy open.</li>
    <li>Open this site's settings in your browser. Most have them behind the icon beside the address.</li>
    <li>Delete the site's data, and close this tab.</li>
    <li>Delete the files you saved from here, in your downloads.</li>
  </ol>
)

/** `open` is missing before there's a household, when it's opened from the setup. */
export const Privacy = ({ open, title }: { readonly open: Open | undefined; readonly title: ReactNode }) => {
  const { assistants, sayWhen, wealthsimple, whereKept } = useServices(), isDesktop = whereKept !== undefined, { before = [], folder } = usePlace() ?? {}, lastSync = open?.household.investments.wealthsimple?.lastSync
  return (
    <div className="privacy">
      {title}
      <p className="subtitle">
        {isDesktop ? `Only you${folder === undefined ? "" : ", and whatever syncs the folder you keep it in"}, unless you connect an AI assistant or Wealthsimple. Both are off until you turn them on, and this page says what each can do.`
          : "Only you, and anyone else who uses this browser on this computer. AI assistants and Wealthsimple can only be connected to the desktop app."}
      </p>
      <Part id="kept" title="Where it's kept" about={`${isDesktop ? (folder === undefined ? "On this computer, in one file." : `In one file, in “${folderName(folder)}”, a folder you chose.`) : "In this browser, on this computer."} Financy has no account or server of its own, and never sends your data anywhere.`}>
        <PathHere which="file" />
        <Points
          of={[
            isDesktop ? "Your accounts, transactions, budget, plan and settings are all in this one file." : "Your accounts, transactions, budget, plan and settings are all in one file that only this site can read. Another browser, or a private window, doesn't have it.",
            "The version before your last change is kept beside it, as household.backup.json. A copy is also kept when you open another household, or when the file changes somewhere else.",
            isDesktop && (folder === undefined ? "Bills and pay statements you've attached are in the Documents folder beside it."
              : `It's in “${folderName(folder)}”, a folder you chose, so whatever syncs that folder has a copy. Bills and pay statements you've attached stay in Financy's own folder on this computer.`),
            `What was changed, by whom and when, is listed under Activity for 12 months, with everything that was changed as it was before and after, also what you deleted and households you had here before. ${isDesktop ? "It's in a file of its own in Financy's own folder on this computer." : "It's kept in this browser."} Clear activity there deletes it.`,
            isDesktop && "Your Wealthsimple sign-in, when you've signed in, is kept apart from the file, locked with your computer's own key. A computer without one doesn't keep it. Sign-ins and syncs are noted in a log, without passwords, codes or account details.",
            !isDesktop && "Clearing your browser's data for this site deletes it. Save a copy now and then."
          ]}
        />
      </Part>
      {assistants && (
        <Part id="assistants" title="AI assistants" about="An assistant you've connected, like Claude, talks to Financy on this computer. What it sees becomes part of your conversation with it, so it goes to the company that makes it.">
          <Assistants open={open} />
        </Part>
      )}
      {wealthsimple && (
        <Part id="wealthsimple" title="Wealthsimple" about="When you've signed in, Financy reads your Wealthsimple accounts. It can't trade, move money or change anything there.">
          {open && <><Wealthsimple at={open.at} /><p className="hint">{lastSync === undefined ? "Never synced." : `Last synced ${sayWhen(lastSync)}.`}</p></>}
          <p className="hint">It reads balances, holdings and activity when Financy opens, if it hasn't in 4 hours, and when you choose Sync now. Signing out removes the sign-in from this computer and keeps what was already brought in.</p>
        </Part>
      )}
      <Part id="nothing-else" title="Nothing else" about={isDesktop ? "No tracking, no update checks, no crash reports." : "No tracking, no crash reports."}>
        <p>Bank statements come in only when you import them yourself{isDesktop ? ", or from your Downloads folder when you've turned that on" : ""}. Financy never signs in to your bank.</p>
      </Part>
      {open && (
        <Part id="take-out" title="Take it all out" about={`Files you save go ${isDesktop ? "where you choose" : "to your browser's downloads"}, on this computer. Nothing is sent anywhere.`}>
          <TakeOut household={open.household} session={open.session} />
          {isDesktop && <p className="hint">Attached bills and pay statements stay in the Documents folder of Financy's own folder.</p>}
        </Part>
      )}
      <Part id="delete" title="Delete it all" about="Four steps remove everything Financy keeps.">
        {isDesktop ? <DeleteOnDesktop folders={[...(folder === undefined ? [] : [folder]), ...before]} /> : <DeleteInBrowser />}
        {isDesktop && <p className="hint">What an assistant has already seen stays with the company that makes it; ask them to delete it.</p>}
      </Part>
    </div>
  )
}

export const PrivacyScreen = (open: Open) => {
  const openSettings = useOpenSettings()
  return (
    <>
      <div className="buttons-row start"><Button className="link" onPress={() => openSettings("privacyBack")}>‹ Settings</Button></div>
      <Privacy open={open} title={<h1 id="privacy-title" tabIndex={-1}>{privacyTitle}</h1>} />
    </>
  )
}

/** For the welcome screen, which comes before there's any Settings to open. */
export const PrivacySheet = ({ onClose }: { readonly onClose: () => void }) => (
  <Modal className="sheet wide" isOpen isDismissable onOpenChange={(open) => !open && onClose()}>
    <Dialog>
      <Privacy open={undefined} title={<Heading slot="title">{privacyTitle}</Heading>} />
      <div className="buttons"><Button className="button" autoFocus onPress={onClose}>Done</Button></div>
    </Dialog>
  </Modal>
)
