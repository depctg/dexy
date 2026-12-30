import { useEffect, useRef, useState } from "react"
import DOMPurify from "dompurify"

// Parse in an inert template. Even the initial parse must not fetch resources.
export function htmlPreview(text: string) {
  if (!DOMPurify.isSupported) throw Error()
  const template = document.createElement("template")
  template.innerHTML = text
  const scripted = !!template.content.querySelector("script")
  const html = DOMPurify.sanitize(template.content, {
    USE_PROFILES: { html: true, svg: true, svgFilters: true },
    FORBID_ATTR: ["href", "xlink:href", "autofocus"],
    FORBID_TAGS: ["form", "input", "textarea", "template"],
  })
  const policy =
    "default-src 'none'; style-src 'unsafe-inline'; img-src data:; base-uri 'none'; form-action 'none'"
  const srcDoc = `<!doctype html><meta http-equiv="Content-Security-Policy" content="${policy}">${html}`
  return <HTMLPreview text={text} scripted={scripted} srcDoc={srcDoc} />
}

function Interactive({ text }: { text: string }) {
  const [failed, setFailed] = useState(false)
  const frame = useRef<HTMLIFrameElement>(null)
  useEffect(() => {
    const target = frame.current!
    const timer = window.setTimeout(() => {
      window.removeEventListener("message", ready)
      setFailed(true)
    }, 15000)
    function ready(event: MessageEvent) {
      if (
        event.source !== target.contentWindow ||
        event.origin !== "null" ||
        event.data !== "roxy-visualization-ready" ||
        !event.ports[0]
      )
        return
      window.removeEventListener("message", ready)
      clearTimeout(timer)
      // Reply only on the dedicated port. A later navigation cannot receive the file.
      event.ports[0].postMessage(text)
      event.ports[0].close()
    }
    window.addEventListener("message", ready)
    target.src = "/visualization.html"
    return () => {
      clearTimeout(timer)
      window.removeEventListener("message", ready)
    }
  }, [text])
  if (failed)
    return <p>Couldn’t load the interactive preview. You can still view the source or download the file.</p>
  return <iframe title="Interactive HTML" sandbox="allow-scripts" referrerPolicy="no-referrer" ref={frame} />
}

function HTMLPreview({ text, scripted, srcDoc }: { text: string; scripted: boolean; srcDoc: string }) {
  const [running, setRunning] = useState(false)
  return (
    <div className="html-preview">
      {scripted && !running && (
        <div>
          <span>Scripts paused. Only run files you trust. Scripts may share file contents.</span>
          <button onClick={() => setRunning(true)}>Run interactive HTML</button>
        </div>
      )}
      {running ? <Interactive text={text} /> : <iframe title="Static HTML" sandbox="" srcDoc={srcDoc} />}
    </div>
  )
}
