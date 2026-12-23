import { useContext, useMemo, useState } from "react"
import { FileArchive, FileText, FileImage, File, Globe, Paperclip, Plus, X } from "lucide-react"
import type { FileRef, Row } from "./types"
import { Icon } from "./ui"
import { Actions } from "./actions"
import { references } from "./references"

export function extension(file: FileRef) {
  return file.ext || file.title.split(".").at(-1)?.toLowerCase() || ""
}
export const imageTypes = ["jpg", "jpeg", "avif", "webp", "png", "gif", "bmp", "svg", "heic", "tiff"]
const web = (f: FileRef) => /^https:\/\//i.test(f.path || "")
export function Files({ rows, attach, close }: { rows: Row[]; attach?: () => void; close: () => void }) {
  const { preview } = useContext(Actions)
  const [all, setAll] = useState(false)
  const [sources, outputs] = useMemo(() => {
    const seen = new Set<string>()
    const sources: FileRef[] = [],
      outputs: FileRef[] = []
    for (const row of rows)
      for (const file of references(row.message)) {
        if (file.path && seen.has(file.path)) continue
        if (file.path) seen.add(file.path)
        if (web(file) || row.role === "user") sources.push(file)
        else outputs.push(file)
      }
    return [sources, outputs]
  }, [rows])
  function item(file: FileRef, i: number) {
    const ext = extension(file),
      image = imageTypes.includes(ext)
    const Glyph = web(file)
      ? Globe
      : image
        ? FileImage
        : ext === "pdf"
          ? FileText
          : ext === "zip"
            ? FileArchive
            : File
    return (
      <button
        key={i}
        onClick={() => (web(file) ? window.open(file.path, "_blank", "noopener,noreferrer") : preview(file))}
        title={file.path || file.title}
      >
        <Glyph size={17} className={image ? "pink" : ext === "pdf" ? "red" : ""} />
        <span className="truncate">{file.title}</span>
        <small>{web(file) ? "Web" : image ? "Image" : ext.toUpperCase()}</small>
      </button>
    )
  }
  return (
    <aside className="files" aria-label="Outputs and sources">
      <div className="file-label">
        Outputs <Icon icon={X} label="Close outputs" action={close} />
      </div>
      {(all ? outputs : outputs.slice(0, 6)).map(item)}
      {outputs.length > 6 && (
        <button onClick={() => setAll(!all)}>
          {all ? "Show less" : "Show " + (outputs.length - 6) + " more"}
        </button>
      )}
      {!outputs.length && <small>No outputs yet</small>}
      <hr />
      {attach ? (
        <>
          <button className="file-label" onClick={attach}>
            Sources <Plus size={18} />
          </button>
          <button onClick={attach}>
            <Paperclip size={17} />
            Attach files
          </button>
        </>
      ) : (
        <div className="file-label">Sources</div>
      )}
      {sources.map(item)}
    </aside>
  )
}
