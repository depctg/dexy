import { useEffect, useLayoutEffect, useMemo, useRef, useState, type RefObject } from "react"
import type { Connection } from "./connection"
import {
  flushReadings,
  invalidateReading,
  readingFor,
  readingKey,
  savedReading,
  storedReading,
  type Reading,
} from "./readingCache"
import { hasHistoryGap, needsResponse } from "./transcriptPreview"
import { rowContaining, type Row, type Session, type Update } from "./types"

type StatePacket = Extract<Update, { event: "state" }>

function canPreview(session: Session | undefined, rows: Row[]) {
  return session?.historyUnavailable ? !rows.length : !session?.connected && !session?.issue
}

// Keep cached presentation independent of the live row indices used by the
// host. A partial preview or an edit must never become the next splice base.
export function useTranscript(
  connection: RefObject<Connection | null>,
  server: string | undefined,
  selected: string | undefined,
  ready: boolean,
  onError: (message: string) => void,
) {
  const latest = useRef<Session>(undefined)
  const live = useRef<Row[]>([])
  const [session, setSession] = useState<Session>()
  const [rows, setRows] = useState<Row[]>([])
  const [preview, setPreview] = useState<ReturnType<typeof savedReading>>()
  const active = useRef<Reading>(undefined)
  const [epoch, setEpoch] = useState(0)
  const revision = useRef(0)
  const thread = session?.id ?? selected
  const key = server && thread && !session?.deleted ? readingKey(server, thread) : undefined

  // A single stable set of handlers for both the socket and navigation.
  // Advancing the revision cancels pending preview reads and restore pages
  // synchronously, even before a render can run the old effect cleanups.
  const transcript = useMemo(() => {
    let openKey: string | undefined
    function detach() {
      active.current = undefined
      setEpoch(++revision.current)
    }
    function reset(server?: string, thread?: string) {
      active.current?.saveLatest()
      detach()
      openKey = server && thread ? readingKey(server, thread) : undefined
      setPreview(openKey ? savedReading(openKey) : undefined)
      live.current = []
      setRows(live.current)
      latest.current = undefined
      setSession(undefined)
    }
    function invalidate(server: string, thread: string, reason: "delete" | "revert") {
      const key = readingKey(server, thread)
      invalidateReading(key, reason)
      if (key === openKey) {
        detach()
        setPreview(undefined)
      }
    }
    return {
      get latest() {
        return latest.current
      },
      reset,
      remove(server: string, thread: string) {
        invalidate(server, thread, "delete")
      },
      revert(server: string, thread: string, current: boolean, id?: string) {
        invalidate(server, thread, "revert")
        // Show only the surviving prefix until the replacement splice arrives.
        if (!current) return
        const cut = id ? live.current.findIndex((row) => row.id === id) : -1
        setRows(cut < 0 ? [] : live.current.slice(0, cut))
      },
      accepted() {
        if (active.current?.restoring) active.current.save()
      },
      receive(server: string, selected: string | undefined, packet: StatePacket) {
        const next = packet.state
        const thread = next.id ?? selected
        if (packet.reset) reset(server, thread)
        else if (thread) openKey = readingKey(server, thread)
        // The host sends turn context only once, independently of transcript splices.
        if (next.turn && next.turn === latest.current?.turn) next.turnContext ??= latest.current.turnContext
        if (next.deleted && next.id && !latest.current?.deleted) invalidate(server, next.id, "delete")
        if (next.issue && !next.connecting && !next.connected) setPreview(undefined)
        latest.current = next
        setSession(next)
        if (packet.remove || packet.rows.length) {
          const updated = live.current.slice()
          updated.splice(packet.at, packet.remove, ...packet.rows)
          live.current = updated
          setRows(updated)
        }
        if (next.historyUnavailable && live.current.length) setPreview(undefined)
      },
    }
  }, [])

  // A cold read can race a session switch, a revert or the live handshake.
  const hasPreview = !!preview?.rows.length
  const allowPreview = canPreview(session, rows)
  useEffect(() => {
    if (!key || hasPreview || !allowPreview) return
    let cancelled = false
    storedReading(key).then((snapshot) => {
      if (
        !cancelled &&
        revision.current === epoch &&
        canPreview(latest.current, live.current) &&
        snapshot?.rows.length
      )
        setPreview(snapshot)
    })
    return () => {
      cancelled = true
    }
  }, [key, epoch, hasPreview, allowPreview])

  const shown = preview?.rows.length ? preview.rows : rows
  // If the history reader failed, live deltas still render but cannot
  // replace a complete snapshot or clear a bookmark outside the live tail.
  const partial = session?.historyUnavailable && !preview
  const reading = useMemo(
    () =>
      key && !partial
        ? readingFor(key, shown, session, !!preview, () => {
            if (latest.current?.connected && !latest.current.historyUnavailable) setPreview(undefined)
          })
        : undefined,
    [key, shown, preview, partial, session?.earlier, session?.loadingRecent, session?.turn, session?.turnContext],
  )
  useLayoutEffect(() => {
    active.current = session?.connected ? reading : undefined
  }, [reading, session?.connected])

  // Throttle snapshots rather than waiting for silence in a streaming turn.
  const timer = useRef(0)
  useEffect(() => {
    if (!session?.connected || !reading || reading.restoring || timer.current) return
    timer.current = window.setTimeout(() => {
      timer.current = 0
      active.current?.saveLatest()
    }, 2000)
  }, [session?.connected, reading])
  useEffect(() => {
    function flush() {
      clearTimeout(timer.current)
      timer.current = 0
      active.current?.saveLatest()
      flushReadings()
    }
    const hidden = () => {
      if (document.hidden) flush()
    }
    window.addEventListener("pagehide", flush)
    document.addEventListener("visibilitychange", hidden)
    return () => {
      flush()
      window.removeEventListener("pagehide", flush)
      document.removeEventListener("visibilitychange", hidden)
    }
  }, [])

  // Never strand a live request behind a stalled history page or bookmark.
  const prompt =
    !!preview && rows.some((row) => (row.prompt && !row.prompt.resolution) || needsResponse(row.message))
  // Keep the preview inert until a live prepend bridges the gap or
  // automatic paging finishes, whichever comes first.
  const waitingForHistory = !!(
    preview &&
    (session?.historyUnavailable ||
      (session?.loadingRecent &&
        (preview.first || (session.earlier && hasHistoryGap(preview.rows, rows, session.turn)))))
  )

  // One background page at a time after the host's automatic prepends.
  // The host acknowledges each page after publishing its live splice.
  useEffect(() => {
    const client = connection.current
    if (!preview || !client || !ready || !session?.connected) return
    if (prompt) return setPreview(undefined)
    if (waitingForHistory) return
    const boundary = preview.first ?? preview.rows[0]?.id
    let cancelled = false
    const current = () => !cancelled && connection.current === client && revision.current === epoch
    async function restore() {
      while (
        current() &&
        boundary &&
        active.current?.position &&
        latest.current?.earlier &&
        !latest.current.notice &&
        !rowContaining(live.current, boundary)
      ) {
        const first = live.current[0]?.id
        const result = await client!.call("earlier", { thread, restore: true })
        // Older hosts omit advanced. Stop if neither cursor nor rows moved.
        if (!(result.advanced ?? first !== live.current[0]?.id)) break
      }
    }
    restore()
      .catch((error) => {
        if (current()) onError(error.message)
      })
      .finally(() => {
        if (current()) setPreview(undefined)
      })
    return () => {
      cancelled = true
    }
  }, [connection, preview, ready, session?.connected, prompt, waitingForHistory, thread, epoch, onError])

  return { transcript, session, rows, shown, reading }
}
