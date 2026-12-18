import { useEffect, useRef, useState } from "react"
import { useRegisterSW } from "virtual:pwa-register/react"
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
export const standalone = () =>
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

export function useAppUpdate(connected: boolean) {
  const [pending, setPending] = useState(false)
  const [visible, setVisible] = useState(!document.hidden)
  const [failed, setFailed] = useState(false)
  const registration = useRef<ServiceWorkerRegistration | undefined>(undefined)
  const etag = useRef<string | null>(null)
  const {
    offlineReady: [cached],
  } = useRegisterSW({
    onRegisteredSW: (_, value) => {
      registration.current = value
    },
    onRegisterError: () => setFailed(true),
    onNeedReload: () => setPending(true),
  })

  useEffect(() => {
    function visibility() {
      setVisible(!document.hidden)
    }
    document.addEventListener("visibilitychange", visibility)
    return () => document.removeEventListener("visibilitychange", visibility)
  }, [])

  useEffect(() => {
    if (!connected || !visible || pending) return
    const abort = new AbortController()
    async function check() {
      if (navigator.serviceWorker) {
        await registration.current?.update()
        return
      }
      // Plain HTTP has no service worker. Revalidate the HTML that references
      // Vite's fingerprinted JS and CSS without downloading the page again.
      const response = await fetch("/", { method: "HEAD", cache: "no-cache", signal: abort.signal })
      const tag = response.headers.get("ETag")
      if (!response.ok || response.redirected || !tag) return
      // A deployment can happen before our first successful HEAD request.
      const modified = response.headers.get("Last-Modified")
      const changed = etag.current
        ? etag.current !== tag
        : modified && Date.parse(modified) > Date.parse(document.lastModified)
      if (changed) setPending(true)
      etag.current = tag
    }
    // Failed checks retry on the next foreground or WebSocket reconnect.
    check().catch(() => {})
    return () => abort.abort()
  }, [connected, visible, pending])

  const status = !navigator.serviceWorker
    ? "Offline launch requires service workers and HTTPS"
    : failed
      ? "Offline launch unavailable. Reload to try again."
      : cached || navigator.serviceWorker.controller
        ? "Ready for offline launch"
        : "Preparing offline launch…"
  return {
    updateReady: pending && visible && connected,
    appStatus: (
      <small>
        {standalone() ? "Standalone app" : "Browser"} · {status}
      </small>
    ),
  }
}
