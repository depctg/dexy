import { unified } from "unified"
import remarkParse from "remark-parse"
import remarkGfm from "remark-gfm"
import { visit } from "unist-util-visit"
import { remarkVisualizations } from "./visualizations"
import { folder, type FileRef, type Message } from "./types"

const parser = unified().use(remarkParse).use(remarkGfm).use(remarkVisualizations)
const cache = new WeakMap<Message, FileRef[]>()
export function references(m: Message) {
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
    case "lazyAction":
      m.paths?.forEach(add)
      if (m.files) files.push(...m.files)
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
