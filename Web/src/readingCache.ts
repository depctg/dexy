import { budget, loadSnapshot, storeSnapshot, type Snapshot } from "./transcriptStore"
import { actionCount, folder, type Message, type Row, type TurnContext } from "./types"

export type Position = { id: string; offset: number; open?: number[] }
export type Reading = {
  key: string
  restoring: boolean
  readonly position?: Position
  context?: TurnContext
  prefix?: Row[]
  previewEarlier?: boolean
  save: (position?: Position) => void
  saveLatest: () => void
}

type Bookmark = { position: Position; first: string }

export const readingKey = (target: string, thread: string) =>
  "roxy.reading." + JSON.stringify([target, thread])

// Size immutable rows once, so scrolling never re-serializes a transcript.
const sizes = new WeakMap<Row, number>()
const snapshots = new Map<string, Snapshot>()
const deleted = new Set<string>()
const dirty = new Set<string>()
function channel() {
  try {
    return new BroadcastChannel("roxy.transcripts")
  } catch {
    // Cross-window notifications are optional when storage is restricted.
  }
}
const changes = channel()
changes?.addEventListener("message", ({ data }) => {
  for (const key of data.keys) evict(key)
  if (data.deleted) {
    deleted.add(data.deleted)
    pending.delete(data.deleted)
  }
})
let used = 0
function evict(key: string) {
  dirty.delete(key)
  used -= snapshots.get(key)?.bytes ?? 0
  snapshots.delete(key)
}
function rowSize(row: Row) {
  let size = sizes.get(row)
  if (size === undefined) {
    size = new Blob([JSON.stringify(row)]).size
    sizes.set(row, size)
  }
  return size
}
const totals = new WeakMap<Row[], number>()
function sizeOf(rows: Row[]) {
  const known = totals.get(rows)
  if (known !== undefined) return known
  let bytes = 1
  for (const row of rows) {
    bytes += rowSize(row) + 1
    if (bytes > budget) break
  }
  totals.set(rows, bytes)
  return bytes
}
function remember(key: string, snapshot: Snapshot) {
  evict(key)
  while (used + snapshot.bytes > budget && snapshots.size) evict(snapshots.keys().next().value!)
  snapshots.set(key, snapshot)
  used += snapshot.bytes
}

async function persist(key: string, snapshot?: Snapshot) {
  try {
    const removed = await storeSnapshot(key, snapshot)
    for (const old of removed) evict(old)
    changes?.postMessage({ keys: [key, ...removed] })
  } catch {
    // IndexedDB may be unavailable or out of quota. Keep the memory copy.
  }
}

// Retain the conversation around a long run of actions, not just the last
// few raw rows that collapse into a single disclosure. Only read text from
// messages, never command output, tool payloads, or hidden reasoning.
function excerpt(message: Message): string | undefined {
  if (message.kind === "group") {
    for (const child of message.items) {
      const text = excerpt(child)
      if (text) return text
    }
  }
  if (message.kind === "text" || message.kind === "stream" || message.kind === "markdown") {
    if (!message.text.trim()) return
    return message.text.length > 2000 ? message.text.slice(0, 2000) + "…" : message.text
  }
}

function turnContext(rows: Row[], previous?: TurnContext) {
  const turn = rows.at(-1)?.turn
  if (!turn) return
  let prompt: string | undefined
  let update: string | undefined
  for (let i = rows.length - 1; i >= 0 && rows[i].turn === turn; i--) {
    const row = rows[i]
    if (!update && row.role === "assistant") update = excerpt(row.message)
    if (row.role === "user") {
      prompt = excerpt(row.message)
      break
    }
  }
  // A short first page can arrive while the same turn is still running.
  if (previous?.turn === turn && !prompt) {
    prompt = previous.prompt
    update ??= previous.update
  }
  if (prompt || update) return { turn, prompt, update }
}

// This context fills a gap above the first real row. Never splice a
// partial cached turn into live history or expose stale controls.
function missingContext(rows: Row[], context?: TurnContext) {
  if (!context || rows[0]?.turn !== context.turn || rows.at(-1)?.turn !== context.turn) return
  if (rows.some((row) => row.role === "user")) return
  if (rows.some((row) => row.role === "assistant" && excerpt(row.message)))
    return context.prompt ? { turn: context.turn, prompt: context.prompt } : undefined
  return context
}

// Keep only labels, counts and status for actions in either preview.
// Real rows return with history. Deferred results live only in the active view.
const summaries = new WeakMap<Row, Row>()
const summarized = new WeakMap<Row[], Row[]>()
function summaryRows(rows: Row[]): Row[] {
  const previous = summarized.get(rows)
  if (previous) return previous
  const compact = rows.map(summary)
  summarized.set(rows, compact)
  return compact
}

function preview(m: Message): Message {
  const label = (category: string, text: string, status?: string): Message => ({
    kind: "actionSummary",
    category,
    label: text.length > 128 ? text.slice(0, 128) + "…" : text,
    status,
    count: actionCount(m),
  })
  switch (m.kind) {
    case "group":
      return { kind: "group", items: m.items.map(preview) }
    case "activities":
      return { kind: "activities", rows: summaryRows(m.rows) }
    case "reasoning":
      // Preserve the action timer without storing hidden reasoning steps.
      return { ...m, steps: [] }
    case "run":
      return label("run", m.summary, m.status)
    case "edits": {
      const batch = m.batches.at(-1)
      const change = batch?.changes.at(-1)
      return label("edits", change ? folder(change.destination || change.path) : "File edits", batch?.status)
    }
    case "plan":
      return label("plan", m.title)
    case "detail": {
      if (m.category === "session" || m.category === "compression") return m
      const site = m.actions?.at(-1)?.sites[0]
      return label(m.category, site ? "Web access · " + site : m.title, m.status)
    }
    default:
      return m
  }
}

function summary(row: Row): Row {
  let compact = summaries.get(row)
  if (!compact) {
    const message = preview(row.message)
    compact = message === row.message ? row : { ...row, message }
    summaries.set(row, compact)
  }
  return compact
}

function cache(key: string, rows: Row[], earlier: boolean, first?: string, recovered?: TurnContext) {
  if (deleted.has(key)) return
  if (first !== undefined) rows = summaryRows(rows)
  const previous = snapshots.get(key)
  if (
    previous?.first === first &&
    previous?.rows === rows &&
    previous.context === recovered &&
    previous.earlier === earlier
  )
    return
  let context: TurnContext | undefined
  let bytes = 1
  if (first !== undefined) {
    // A bookmark can point into the excerpt above the first loaded row.
    // Keep it with the snapshot so live deltas and reopens retain that offset.
    context = recovered
    bytes = sizeOf(rows) + (context ? new Blob([JSON.stringify(context)]).size : 0)
    if (bytes > budget) {
      if (previous) {
        evict(key)
        void persist(key)
      }
      return
    }
  } else {
    context = turnContext(rows, recovered ?? previous?.context)
    if (context) bytes += new Blob([JSON.stringify(context)]).size
    const tail: Row[] = []
    let prompts = 0
    let messages = 0
    for (let i = rows.length - 1; i >= 0 && tail.length < 2500; i--) {
      const row = summary(rows[i])
      const next = bytes + rowSize(row) + 1
      if (next > 2 * 1024 * 1024) break
      tail.push(row)
      bytes = next
      if (row.role === "user") prompts++
      if (row.role) messages++
      if (tail.length >= 32 && prompts && (messages >= 6 || (prompts >= 2 && messages > prompts))) break
    }
    if (!tail.length && context) {
      // A large message or attachment can exceed the whole preview budget.
      // Keep the excerpt and explicitly mark the gap until live data arrives.
      const last = rows.at(-1)!
      const omitted: Row = {
        id: last.id,
        turn: context.turn,
        final: false,
        message: { kind: "status", text: "Large item omitted from preview" },
      }
      bytes += rowSize(omitted) + 1
      tail.push(omitted)
    }
    if (!tail.length) {
      evict(key)
      void persist(key)
      return
    }
    earlier ||= tail.length < rows.length
    rows = tail.reverse()
    if (
      previous &&
      !previous.first &&
      previous.earlier === earlier &&
      previous.rows.length === rows.length &&
      previous.rows.every((row, i) => rows[i] === row) &&
      previous.context?.prompt === context?.prompt &&
      previous.context?.update === context?.update
    )
      return
  }
  const snapshot = { rows, bytes, first, context, earlier }
  remember(key, snapshot)
  // A turn may be streaming below the saved position. Batch those writes
  // with bookmark updates instead of cloning the transcript for each token.
  if (first === undefined) void persist(key, snapshot)
  else dirty.add(key)
}

const pending = new Map<string, Bookmark>()
let timer = 0
function flush() {
  clearTimeout(timer)
  timer = 0
  for (const [key, bookmark] of pending) {
    if (dirty.delete(key)) void persist(key, snapshots.get(key))
    try {
      localStorage.setItem(key, JSON.stringify(bookmark))
    } catch {
      // Storage may be full or disabled.
    }
  }
  pending.clear()
}
window.addEventListener("pagehide", flush)
document.addEventListener("visibilitychange", () => {
  if (document.hidden) flush()
})
window.addEventListener("storage", ({ key }) => {
  if (key && !pending.has(key)) evict(key)
})

export function forgetReading(key: string) {
  deleted.add(key)
  changes?.postMessage({ keys: [key], deleted: key })
  clearReading(key)
}

export function clearReading(key: string) {
  evict(key)
  clearBookmark(key)
  void persist(key)
}

function clearBookmark(key: string) {
  pending.delete(key)
  try {
    localStorage.removeItem(key)
  } catch {
    // No persistent storage.
  }
}

function bookmark(key: string): Bookmark | undefined {
  if (pending.has(key)) return pending.get(key)
  try {
    const mark: Bookmark = JSON.parse(localStorage.getItem(key) || "null")
    if (
      typeof mark?.first === "string" &&
      typeof mark.position?.id === "string" &&
      Number.isFinite(mark.position.offset) &&
      (mark.position.open === undefined ||
        (Array.isArray(mark.position.open) && mark.position.open.every(Number.isInteger)))
    )
      return mark
  } catch {
    // Ignore malformed or inaccessible bookmarks.
  }
}

export function savedReading(key: string) {
  const mark = bookmark(key)
  const entry = snapshots.get(key)
  // Another tab may have changed the bookmark before its storage event.
  if (entry && entry.first === mark?.first) {
    snapshots.delete(key)
    snapshots.set(key, entry)
    void loadSnapshot(key, true).catch(() => {})
    return { ...mark, rows: entry.rows }
  }
  if (mark) return { ...mark, rows: [] }
}

// Cold startup only. A slow database must never gate opening a live session.
export async function storedReading(key: string) {
  try {
    const entry = await loadSnapshot(key)
    if (!entry || deleted.has(key) || entry.first !== bookmark(key)?.first) return
    if (snapshots.has(key)) return savedReading(key)
    remember(key, entry)
    return { ...bookmark(key), rows: entry.rows }
  } catch {
    // A cache miss or storage failure leaves the server as the source of truth.
  }
}

export function readingFor(
  key: string,
  rows: Row[],
  restoring: boolean,
  onLatest?: () => void,
  earlier = false,
  recovered?: TurnContext,
  loadingRecent = false,
): Reading {
  let mark = bookmark(key)
  const cached = snapshots.get(key)
  if (restoring) earlier = !!cached?.earlier
  // The live tail can span only a few commands. Keep the older cached
  // rows on screen until automatic history reaches them. An exact overlap
  // is required, and only authoritative rows can provide live controls.
  let prefix: Row[] | undefined
  if (!restoring && loadingRecent && earlier && cached && rows.length) {
    const start = cached.rows.findIndex((row) => row.id === rows[0].id && row.turn === rows[0].turn)
    if (start > 0) {
      const live = new Set(rows.map((row) => row.id))
      prefix = cached.rows.slice(0, start).filter((row) => !live.has(row.id))
    }
  }
  const visible = prefix ? prefix.concat(rows) : rows
  const context =
    restoring || earlier ? missingContext(visible, recovered ?? cached?.context) : undefined
  return {
    key,
    restoring,
    prefix,
    previewEarlier: restoring && earlier,
    context,
    get position() {
      return mark?.position
    },
    saveLatest() {
      if (pending.has(key)) flush()
      // Avoid replacing the previous conversation with just the first page.
      const prior = snapshots.get(key)?.rows
      if (loadingRecent && prior && prior.length > rows.length && prior.at(-1)?.turn === rows.at(-1)?.turn) return
      // Switching chats must not clear a bookmark set by another window.
      if (rows.length && !restoring && !mark && !bookmark(key)) cache(key, visible, earlier, undefined, recovered)
    },
    save(position) {
      if (deleted.has(key)) return
      if (!position) {
        if (mark) clearBookmark(key)
        mark = undefined
        if (rows.length) cache(key, visible, earlier, undefined, recovered)
        if (restoring) onLatest?.()
        return
      }
      if (!rows.length) return
      mark = { first: visible[0].id, position }
      cache(key, visible, earlier, mark.first, context)
      pending.set(key, mark)
      if (!timer) timer = window.setTimeout(flush, 250)
    },
  }
}
