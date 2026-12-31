import { useState, useEffect, useRef, useMemo, useContext } from "react"
import Lightbox from "yet-another-react-lightbox"
import Zoom from "yet-another-react-lightbox/plugins/zoom"
import Inline from "yet-another-react-lightbox/plugins/inline"
import type { PDFDocumentLoadingTask, PDFDocumentProxy, PDFPageProxy, RenderTask } from "pdfjs-dist"
import type { ZoomRef } from "yet-another-react-lightbox"
import { CodeXml, Eye, Download, Expand, Shrink, X, ZoomIn, ZoomOut, RotateCcw } from "lucide-react"
import "yet-another-react-lightbox/styles.css"
import { Icon } from "./ui"
import { Actions } from "./actions"
import { Code, RichText } from "./Transcript"
import { extension, imageTypes } from "./Files"
import type { FileRef } from "./types"

function PDF({ blob }: { blob: Blob }) {
  const canvas = useRef<HTMLCanvasElement>(null)
  const [page, setPage] = useState(1)
  const [doc, setDocument] = useState<PDFDocumentProxy>()
  const [error, setError] = useState(false)
  useEffect(() => {
    let disposed = false
    let task: PDFDocumentLoadingTask | undefined
    async function load() {
      const [pdf, worker, data] = await Promise.all([
        import("pdfjs-dist"),
        import("pdfjs-dist/build/pdf.worker.min.mjs?url"),
        blob.arrayBuffer(),
      ])
      if (disposed) return
      pdf.GlobalWorkerOptions.workerSrc = worker.default
      task = pdf.getDocument({ data })
      const document = await task.promise
      if (!disposed) setDocument(document)
    }
    load().catch(() => {
      if (!disposed) setError(true)
    })
    return () => {
      disposed = true
      void task?.destroy()
    }
  }, [blob])

  useEffect(() => {
    const target = canvas.current
    const pane = target?.parentElement
    if (!doc || !target || !pane) return
    let disposed = false
    let loadedPage: PDFPageProxy | undefined
    let render: RenderTask | undefined
    let observer: ResizeObserver | undefined
    doc
      .getPage(page)
      .then((item) => {
        if (disposed) return
        loadedPage = item
        const size = item.getViewport({ scale: 1 })
        // Bound raster memory even for exceptionally tall or wide documents.
        const maxScale = Math.sqrt((5 * 1024 * 1024) / (size.width * size.height))
        let width = 0
        observer = new ResizeObserver(([entry]) => {
          const pixels = Math.round(entry.contentRect.width * window.devicePixelRatio)
          if (!pixels || pixels === width) return
          width = pixels
          render?.cancel()
          const viewport = item.getViewport({ scale: Math.min(width / size.width, maxScale) })
          target.width = Math.ceil(viewport.width)
          target.height = Math.ceil(viewport.height)
          const current = item.render({ canvas: target, viewport })
          render = current
          current.promise.catch(() => {
            if (!disposed && current === render) setError(true)
          })
        })
        // The pane allocates the available width. Rendering changes the canvas height.
        observer.observe(pane)
      })
      .catch(() => {
        if (!disposed) setError(true)
      })
    return () => {
      disposed = true
      observer?.disconnect()
      render?.cancel()
      loadedPage?.cleanup()
    }
  }, [doc, page])
  if (error) return <p>Couldn’t display this PDF.</p>
  return (
    <>
      <div className="buttons">
        <button disabled={page === 1} onClick={() => setPage(page - 1)}>
          Previous
        </button>
        {doc ? page + " / " + doc.numPages : "Opening…"}
        <button disabled={!doc || page >= doc.numPages} onClick={() => setPage(page + 1)}>
          Next
        </button>
      </div>
      <canvas ref={canvas} className="pdf" />
    </>
  )
}

function DocumentView({ blob, ext, renderHTML }: { blob: Blob; ext: string; renderHTML: boolean }) {
  const [content, setContent] = useState<React.ReactNode>("Opening…")
  useEffect(() => {
    let active = true
    async function read() {
      if (ext === "docx") {
        const [mammoth, purify] = await Promise.all([import("mammoth"), import("dompurify")])
        const doc = await mammoth.convertToHtml({ arrayBuffer: await blob.arrayBuffer() })
        const html = purify.default.sanitize(doc.value, {
          USE_PROFILES: { html: true },
          FORBID_TAGS: ["form", "input", "style", "video", "audio", "source"],
          FORBID_ATTR: ["style", "href", "srcset"],
        })
        return <div className="prose" dangerouslySetInnerHTML={{ __html: html }} />
      }
      if (ext === "zip") {
        const { unzipSync } = await import("fflate")
        const names: string[] = []
        unzipSync(new Uint8Array(await blob.arrayBuffer()), {
          filter: (f) => {
            names.push(f.name)
            return false
          },
        })
        return <pre>{names.join("\n")}</pre>
      }
      if (["xlsx", "csv", "tsv"].includes(ext)) {
        const sheets =
          ext === "xlsx"
            ? await (await import("read-excel-file/browser")).default(blob)
            : [
                {
                  sheet: "",
                  data: (await import("papaparse")).default.parse<string[]>(await blob.text(), {
                    preview: 2001,
                  }).data,
                },
              ]
        return sheets.map(({ sheet, data }, i) => (
          <div key={i}>
            <h3>{sheet}</h3>
            {data.length > 2000 && <small>Showing the first 2,000 rows</small>}
            <div className="table">
              <table>
                <tbody>
                  {data.slice(0, 2000).map((row, j) => (
                    <tr key={j}>
                      {row.map((cell, k) => (
                        <td key={k}>{String(cell ?? "")}</td>
                      ))}
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </div>
        ))
      }
      const text = new TextDecoder("utf-8", { fatal: true }).decode(await blob.arrayBuffer())
      if (text.includes("\0")) throw Error()
      if (renderHTML) {
        const { htmlPreview } = await import("./HTMLPreview")
        return htmlPreview(text)
      }
      if (ext === "md" || ext === "markdown") return <RichText text={text} />
      return <Code text={text} lang={ext} />
    }
    read()
      .then((result) => {
        if (active) setContent(result)
      })
      .catch(() => {
        if (active) setContent("No preview available. Download to open this file.")
      })
    return () => {
      active = false
    }
  }, [blob, ext, renderHTML])
  return content
}

function decodeFile(data: string) {
  // Avoid materializing an array of individual characters for multi-MiB previews.
  if ("fromBase64" in Uint8Array && typeof Uint8Array.fromBase64 === "function") {
    return Uint8Array.fromBase64(data) as Uint8Array<ArrayBuffer>
  }
  const binary = atob(data)
  const bytes = new Uint8Array(binary.length)
  for (let i = 0; i < bytes.length; ++i) bytes[i] = binary.charCodeAt(i)
  return bytes
}

function Pane({
  file,
  requestedTitle,
  close,
  error,
}: {
  file: FileRef | null
  requestedTitle: string
  close: () => void
  error: string
}) {
  const title = file?.title || requestedTitle || "Preview"
  const [expanded, setExpanded] = useState(false)
  const pane = useRef<HTMLElement>(null)
  const zoom = useRef<ZoomRef>(null)
  const ext = file ? extension(file) : ""
  const html = ext === "html" || ext === "htm"
  const [source, setSource] = useState(false)
  const image = imageTypes.includes(ext)
  const media = ["mp4", "webm", "mov", "mp3", "wav", "ogg", "m4a"].includes(ext)
  const blob = useMemo(() => {
    if (!file) return null
    const mime = image
      ? "image/" + (ext === "svg" ? "svg+xml" : ext === "jpg" ? "jpeg" : ext)
      : ext === "pdf"
        ? "application/pdf"
        : media
          ? {
              mp4: "video/mp4",
              mov: "video/quicktime",
              webm: "video/webm",
              mp3: "audio/mpeg",
              m4a: "audio/mp4",
            }[ext] || "audio/" + ext
          : "application/octet-stream"
    return new Blob([file.data ? decodeFile(file.data) : file.text || ""], { type: mime })
  }, [file, ext, image, media])
  const [url, setUrl] = useState("")
  useEffect(() => {
    if (!blob) return
    const u = URL.createObjectURL(blob)
    setUrl(u)
    return () => URL.revokeObjectURL(u)
  }, [blob])
  useEffect(() => {
    const previous = document.activeElement
    pane.current?.focus({ preventScroll: true })
    return () => {
      if (previous instanceof HTMLElement) previous.focus({ preventScroll: true })
    }
  }, [])
  useEffect(() => {
    function escape(e: KeyboardEvent) {
      if (e.key !== "Escape" || document.querySelector("dialog[open],.popup")) return
      if (expanded) setExpanded(false)
      else close()
    }
    window.addEventListener("keydown", escape)
    return () => window.removeEventListener("keydown", escape)
  }, [expanded, close])
  return (
    <aside
      ref={pane}
      tabIndex={-1}
      className={"preview" + (expanded ? " expanded" : "")}
      aria-label="File preview"
    >
      <header>
        <span className="grow truncate" title={title}>
          {title}
        </span>
        {url && file && (
          <div className="preview-actions">
            {html && (
              <Icon
                icon={source ? Eye : CodeXml}
                label={source ? "Show HTML preview" : "Show HTML source"}
                action={() => setSource(!source)}
              />
            )}
            {image && (
              <>
                <Icon icon={ZoomOut} label="Zoom out" action={() => zoom.current?.zoomOut()} />
                <Icon icon={ZoomIn} label="Zoom in" action={() => zoom.current?.zoomIn()} />
                <Icon icon={RotateCcw} label="Reset zoom" action={() => zoom.current?.changeZoom(1)} />
              </>
            )}
            <a className="icon" title="Download" aria-label="Download" href={url} download={file.title}>
              <Download size={17} />
            </a>
          </div>
        )}
        <Icon
          className="preview-size"
          icon={expanded ? Shrink : Expand}
          label={expanded ? "Restore preview" : "Expand preview"}
          action={() => setExpanded(!expanded)}
        />
        <Icon icon={X} label="Close" action={close} />
      </header>
      <div className={"preview-body" + (image ? " picture" : "")}>
        {error ? (
          <p className="error">{error}</p>
        ) : !url || !blob || !file ? (
          "Opening…"
        ) : image ? (
          <Lightbox
            plugins={[Inline, Zoom]}
            inline={{ style: { width: "100%", height: "100%" } }}
            carousel={{ finite: true, padding: 0 }}
            toolbar={{ buttons: [] }}
            styles={{ container: { backgroundColor: "var(--bg)" } }}
            zoom={{ ref: zoom, scrollToZoom: true, maxZoom: 8 }}
            render={{ buttonPrev: () => null, buttonNext: () => null, buttonZoom: () => null }}
            slides={[{ src: url, alt: file.title }]}
          />
        ) : ext === "pdf" ? (
          <PDF blob={blob} />
        ) : media ? (
          <video src={url} controls playsInline />
        ) : (
          <DocumentView blob={blob} ext={ext} renderHTML={html && !source} />
        )}
      </div>
    </aside>
  )
}
export default function Preview({ file, close }: { file: FileRef; close: () => void }) {
  const { call } = useContext(Actions)
  const [loaded, setLoaded] = useState<FileRef | null>(null),
    [error, setError] = useState("")
  useEffect(() => {
    let active = true
    if (file.path)
      call("preview", { value: file.path })
        .then((f) => {
          if (active) setLoaded(f)
        })
        .catch((e) => {
          if (active) setError(e.message)
        })
    return () => {
      active = false
    }
  }, [file, call])
  return <Pane file={file.path ? loaded : file} requestedTitle={file.title} close={close} error={error} />
}
