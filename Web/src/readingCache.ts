import { loadSnapshot, storeSnapshot } from "./transcriptStore"
import {
  bookmarkedSnapshot,
  budget,
  cachedPrefix,
  hasHistoryGap,
  missingContext,
  recentSnapshot,
  summaryRows,
  unchanged,
  type Snapshot,
} from "./transcriptPreview"
import type { Row, Session, TurnContext } from "./types"

export type Position = { id: string; offset: number; open?: number[] }
export type Reading = {
  key: string
  restoring: boolean
  readonly position?: Position
  context?: TurnContext
  prefix?: Row[]
  firstVisible?: () => string | undefined
  readOnlyHeight?: number
  measureReadOnly?: () => number
  previewEarlier?: boolean
  save: (position?: Position) => void
  saveLatest: () => void
}

type Bookmark = { position: Position; first: string }
export const readingKey = (target: string, thread: string) =>
  "roxy.reading." + JSON.stringify([target, thread])

const snapshots = new Map<string, Snapshot>()
const loading = new Map<string, Promise<Snapshot | undefined>>()
const deleted = new Set<string>()
let used = 0
let changes: BroadcastChannel | undefined
try {
  changes = new BroadcastChannel("roxy.transcripts")
  changes.onmessage = ({ data }) => {
    if (data.deleted) deleted.add(data.deleted)
    for (const key of data.keys) {
      if (key === data.invalidated) pending.delete(key)
      if (!pending.has(key)) evict(key)
    }
  }
} catch {
  // Cross-window notifications are optional when storage is restricted.
}
window.addEventListener("storage", ({ key }) => {
  if (key && !pending.has(key)) evict(key)
})

function evict(key: string) {
  loading.delete(key)
  used -= snapshots.get(key)?.bytes ?? 0
  snapshots.delete(key)
}
function remember(key: string, snapshot?: Snapshot) {
  evict(key)
  if (!snapshot) return
  while (used + snapshot.bytes > budget && snapshots.size) {
    const oldest = snapshots.keys().next().value!
    flush(oldest)
    evict(oldest)
  }
  snapshots.set(key, snapshot)
  used += snapshot.bytes
}

async function persist(key: string, snapshot?: Snapshot) {
  try {
    const removed = await storeSnapshot(key, snapshot)
    for (const old of removed) if (!pending.has(old)) evict(old)
    changes?.postMessage({ keys: [key, ...removed] })
  } catch {
    // IndexedDB may be unavailable or out of quota. Keep the memory copy.
  }
}

// A scroll may move the bookmark many times over the same immutable snapshot.
// Batch the two writes together, updating IndexedDB only when rows changed.
const pending = new Map<string, { mark: Bookmark; dirty: boolean }>()
let timer = 0
function flush(key: string) {
  const update = pending.get(key)
  if (!update) return
  if (update.dirty) void persist(key, snapshots.get(key))
  writeBookmark(key, update.mark)
}
export function flushReadings() {
  clearTimeout(timer)
  timer = 0
  for (const key of pending.keys()) flush(key)
}
function writeBookmark(key: string, mark?: Bookmark) {
  pending.delete(key)
  try {
    if (mark) localStorage.setItem(key, JSON.stringify(mark))
    else localStorage.removeItem(key)
  } catch {
    // Storage may be full or disabled.
  }
}

function bookmark(key: string): Bookmark | undefined {
  if (pending.has(key)) return pending.get(key)!.mark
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

export function invalidateReading(key: string, reason: "delete" | "revert") {
  if (deleted.has(key)) return
  if (reason === "delete") deleted.add(key)
  evict(key)
  writeBookmark(key)
  void persist(key)
  changes?.postMessage({ keys: [key], invalidated: key, deleted: reason === "delete" ? key : undefined })
}

// Both sources must match the current bookmark, which another tab may have
// changed before the storage event. A bookmark alone still drives paging.
function matchingPreview(key: string, snapshot?: Snapshot) {
  if (deleted.has(key)) return
  const mark = bookmark(key)
  if (snapshot && snapshot.first === mark?.first) {
    remember(key, snapshot)
    return { first: mark?.first, rows: snapshot.rows }
  }
  if (mark) return { first: mark.first, rows: [] }
}

export function savedReading(key: string) {
  const preview = matchingPreview(key, snapshots.get(key))
  if (preview?.rows.length) void loadSnapshot(key, "touch").catch(() => {})
  return preview
}

// A write, revert or deletion detaches any outstanding read for this key.
// An obsolete result must not even repopulate the warm cache.
export async function storedReading(key: string) {
  if (deleted.has(key)) return
  const request = loading.get(key) ?? loadSnapshot(key)
  loading.set(key, request)
  try {
    const snapshot = await request
    if (loading.get(key) === request) {
      // Preexisting IndexedDB snapshots can still contain active timers.
      if (snapshot) snapshot.rows = summaryRows(snapshot.rows)
      return matchingPreview(key, snapshot)
    }
    return matchingPreview(key, snapshots.get(key))
  } catch {
    // The server remains authoritative when the database is unavailable.
  } finally {
    if (loading.get(key) === request) loading.delete(key)
  }
}

function save(key: string, snapshot?: Snapshot, mark?: Bookmark) {
  if (deleted.has(key)) return
  const changed = !snapshot || !unchanged(snapshots.get(key), snapshot)
  if (changed) remember(key, snapshot)
  if (!mark) {
    if (changed) void persist(key, snapshot)
    return
  }
  pending.set(key, { mark, dirty: changed || !!pending.get(key)?.dirty })
  if (!timer) timer = window.setTimeout(flushReadings, 250)
}

export function readingFor(
  key: string,
  rows: Row[],
  session: Session | undefined,
  restoring: boolean,
  onLatest: () => void,
): Reading {
  let mark = bookmark(key)
  const cached = snapshots.get(key)
  const earlier = restoring ? !!cached?.earlier : !!session?.earlier
  const prefix = !restoring && earlier ? cachedPrefix(rows, cached) : undefined
  const visible = prefix ? prefix.concat(rows) : rows
  // A turn can span thousands of items. An old assistant excerpt (even
  // an unfinished stream) belongs to its preview, not a later live page.
  const previous = cached?.context
  const prompt = previous?.prompt ? { turn: previous.turn, prompt: previous.prompt } : undefined
  const recovered = session?.turnContext ?? (restoring ? previous : prompt)
  const context = restoring || earlier ? missingContext(visible, recovered) : undefined
  function saveSnapshot(snapshot?: Snapshot, position?: Bookmark) {
    if (snapshot) snapshot.readOnlyHeight = reading.measureReadOnly?.()
    save(key, snapshot, position)
  }
  function saveTail() {
    if (rows.length && !deleted.has(key))
      saveSnapshot(recentSnapshot(visible, earlier, recovered, reading.firstVisible?.()))
  }
  const reading: Reading = {
    key,
    restoring,
    prefix,
    previewEarlier: restoring && earlier,
    readOnlyHeight: restoring ? cached?.readOnlyHeight : undefined,
    context,
    get position() {
      return mark?.position
    },
    saveLatest() {
      flush(key)
      // Use the same handoff as the display. A shorter page may already
      // contain a newer reply, or have a cached prefix covering the gap.
      const prior = snapshots.get(key)?.rows
      if (session?.loadingRecent && prior && hasHistoryGap(prior, rows, session.turn)) return
      // Switching chats must not clear a bookmark set by another window.
      if (!restoring && !mark && !bookmark(key)) saveTail()
    },
    save(position) {
      if (deleted.has(key)) return
      if (!position) {
        if (mark) writeBookmark(key)
        mark = undefined
        saveTail()
        if (restoring) onLatest()
        return
      }
      if (!rows.length) return
      mark = { first: visible[0].id, position }
      saveSnapshot(bookmarkedSnapshot(visible, earlier, context), mark)
    },
  }
  return reading
}
