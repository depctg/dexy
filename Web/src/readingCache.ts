import { loadSnapshot, storeSnapshot } from "./transcriptStore"
import {
  bookmarkedSnapshot,
  budget,
  cachedPrefix,
  missingContext,
  recentSnapshot,
  unchanged,
  type Snapshot,
} from "./transcriptPreview"
import type { Row, TurnContext } from "./types"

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

function cache(key: string, rows: Row[], earlier: boolean, first?: string, recovered?: TurnContext) {
  if (deleted.has(key)) return
  const previous = snapshots.get(key)
  const snapshot =
    first !== undefined
      ? bookmarkedSnapshot(rows, earlier, recovered)
      : recentSnapshot(rows, earlier, recovered ?? previous?.context)
  if (unchanged(previous, snapshot) && snapshot) return
  if (!snapshot) {
    evict(key)
    void persist(key)
    return
  }
  remember(key, snapshot)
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
  const prefix = !restoring && loadingRecent && earlier ? cachedPrefix(rows, cached) : undefined
  const visible = prefix ? prefix.concat(rows) : rows
  const context = restoring || earlier ? missingContext(visible, recovered ?? cached?.context) : undefined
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
      if (loadingRecent && prior && prior.length > rows.length && prior.at(-1)?.turn === rows.at(-1)?.turn)
        return
      // Switching chats must not clear a bookmark set by another window.
      if (rows.length && !restoring && !mark && !bookmark(key))
        cache(key, visible, earlier, undefined, recovered)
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
