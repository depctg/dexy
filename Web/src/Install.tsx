import { useEffect, useState } from "react"
import { Download, Share, SquarePlus } from "lucide-react"
import { Dialog } from "./ui"

interface InstallEvent extends Event {
  prompt(): Promise<{ outcome: "accepted" | "dismissed" }>
}
let prompt: InstallEvent | undefined
window.addEventListener("beforeinstallprompt", (event) => {
  event.preventDefault()
  prompt = event as InstallEvent
})
const standalone = () =>
  window.matchMedia("(display-mode: standalone)").matches ||
  !!(navigator as Navigator & { standalone?: boolean }).standalone

// iPhone Safari cannot hand a URL to an installed Home Screen app.
// Decide before mounting the client so no server connection is opened here.
export const needsInstallation =
  !standalone() && /iPhone/i.test(navigator.userAgent + " " + navigator.platform)

function PhoneSteps() {
  return (
    <ol>
      <li>
        Open this page in Safari and tap <Share size={17} /> <b>Share</b> in the page menu.
      </li>
      <li>
        Choose <SquarePlus size={17} /> <b>Add to Home Screen</b>. If it’s hidden, tap View More.
      </li>
      <li>
        Keep <b>Open as Web App</b> on and tap <b>Add</b>.
      </li>
    </ol>
  )
}

export function PhoneInstall() {
  return (
    <main className="phone-install">
      <section>
        <img src="/icon.svg" width="84" height="84" alt="" />
        <h1>Roxy for iPhone</h1>
        <p>Open Roxy from your Home Screen to start chatting.</p>
        <h2>First time here?</h2>
        <PhoneSteps />
        {!isSecureContext && (
          <p className="error">Use the HTTPS address for offline launch and notifications.</p>
        )}
      </section>
    </main>
  )
}

export function Install() {
  const [show, setShow] = useState(false),
    [installed, setInstalled] = useState(standalone)
  useEffect(() => {
    function done() {
      prompt = undefined
      setInstalled(true)
      setShow(false)
    }
    window.addEventListener("appinstalled", done)
    return () => window.removeEventListener("appinstalled", done)
  }, [])
  if (installed) return null
  async function install() {
    if (prompt) {
      const event = prompt
      prompt = undefined
      try {
        await event.prompt()
        return
      } catch {
        /* Show manual installation steps. */
      }
    }
    setShow(true)
  }
  return (
    <>
      <button className="install" onClick={install}>
        <Download size={18} />
        Install Roxy
      </button>
      {show && (
        <Dialog title="Install Roxy" close={() => setShow(false)}>
          {!isSecureContext && (
            <p className="error">Open this site over HTTPS to enable the app shell and notifications.</p>
          )}
          <strong>iPhone and iPhone Duo</strong>
          <PhoneSteps />
          <p>Launch Roxy from its Home Screen icon for a standalone window.</p>
          <strong>Desktop</strong>
          <p>Use Install in your browser’s address bar or Add to Dock in Safari’s File menu.</p>
        </Dialog>
      )}
    </>
  )
}

const worker = needsInstallation ? undefined : navigator.serviceWorker
const registration = worker?.register("/sw.js").catch(() => undefined)

export function AppStatus() {
  const [status, setStatus] = useState(
    worker ? "Preparing offline launch…" : "Offline launch requires service workers and HTTPS",
  )
  useEffect(() => {
    if (!worker) return
    let disposed = false
    function ready() {
      if (!disposed) setStatus("Ready for offline launch")
    }
    worker.addEventListener("controllerchange", ready)
    registration?.then((r) => {
      if (disposed) return
      if (!r) setStatus("Offline launch unavailable. Reload to try again.")
      else if (worker.controller) ready()
    })
    return () => {
      disposed = true
      worker.removeEventListener("controllerchange", ready)
    }
  }, [])
  return (
    <small>
      {standalone() ? "Standalone app" : "Browser"} · {status}
    </small>
  )
}
