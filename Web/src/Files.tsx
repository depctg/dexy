import { useContext, useMemo, useState } from "react"
import { FileArchive, FileText, FileImage, File, Globe, Paperclip, Plus } from "lucide-react"
import { unified } from "unified"
import remarkParse from "remark-parse"
import remarkGfm from "remark-gfm"
import { visit } from "unist-util-visit"
import { folder, type FileRef, type Message, type Row } from "./types"
import { Actions } from "./Transcript"

const parser = unified().use(remarkParse).use(remarkGfm)
const cache = new WeakMap<Message, FileRef[]>()
function references(m: Message) {
  const cached = cache.get(m)
  if (cached) return cached
  const files: FileRef[] = []
  function add(path: string) {
    if (!path || /^(?!https:|file:)[a-z][\w+.-]*:|^\/\/|^#/i.test(path)) return
    let title = folder(path.split("#")[0])
    try {
      title = decodeURIComponent(title)
    } catch {}
    files.push({ path, title })
  }
  switch (m.kind) {
    case "markdown":
      visit(parser.parse(m.text), (node) => {
        if (node.type === "link" || node.type === "image" || node.type === "definition") add(node.url)
      })
      break
    case "preview":
      files.push(m)
      break
    case "edits":
      for (const batch of m.batches)
        for (const change of batch.changes)
          if (change.action !== "delete") add(change.destination || change.path)
      break
    case "detail":
      if (m.body) files.push(...references(m.body))
      break
    case "group":
      files.push(...m.items.flatMap(references))
      break
    case "activities":
      files.push(...m.rows.flatMap((row) => references(row.message)))
      break
  }
  cache.set(m, files)
  return files
}

export function extension(file: FileRef) {
  return file.ext || file.title.split(".").at(-1)?.toLowerCase() || ""
}
export const imageTypes = ["jpg", "jpeg", "avif", "webp", "png", "gif", "bmp", "svg", "heic", "tiff"]
const web = (f: FileRef) => /^https:\/\//i.test(f.path || "")
export function Files({ rows, attach }: { rows: Row[]; attach: () => void }) {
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
    <aside className="files">
      <div className="file-label">Outputs</div>
      {(all ? outputs : outputs.slice(0, 6)).map(item)}
      {outputs.length > 6 && (
        <button onClick={() => setAll(!all)}>
          {all ? "Show less" : "Show " + (outputs.length - 6) + " more"}
        </button>
      )}
      {!outputs.length && <small>No outputs yet</small>}
      <hr />
      <button className="file-label" onClick={attach}>
        Sources <Plus size={18} />
      </button>
      <button onClick={attach}>
        <Paperclip size={17} />
        Attach images
      </button>
      {sources.map(item)}
    </aside>
  )
}
