import { useState, useRef, useMemo, useCallback, useEffect, useLayoutEffect } from "react"
import { needsSignIn } from "./access"
import { useHome } from "./useHome"
import {
  forgetReading,
  clearReading,
  readingFor,
  readingKey,
  savedReading,
  storedReading,
  type Reading,
} from "./readingCache"
import { Connection } from "./connection"
import { forgetDraft, hasSavedDrafts, saveDraft, takeDraft, Draft } from "./drafts"
import {
  messageText,
  rowContaining,
  type Call,
  type Row,
  type Session,
  type Target,
  type Thread,
} from "./types"

type Page = { items: Thread[]; cursor?: string }
type Selection = { thread?: string; archived?: boolean; title?: string; value?: string; inherit?: string }
const notificationKey = (target: string, id: string) => "alert." + target + "." + id
const emptyPage = { items: [] }
const listState = () => ({
  history: { pages: 1, request: 0 },
  archives: { pages: 0, request: 0 },
  pending: 0,
  refresh: false,
})
const homePreference = "roxy.home"
const preferredServer = "roxy.lastServer"

// Only an update resumes this window's chat, including its original server.
const resumeUpdate = window.history.state?.roxyUpdate
if (resumeUpdate) window.history.replaceState(null, "")
// Other tabs may change the preference while this window has an unsent draft.
const initialServer: string = resumeUpdate?.target || localStorage.getItem(preferredServer) || ""

// Both layouts own one logical chat. Reconnecting preserves its composer.
export function useChat() {
  const connection = useRef<Connection | null>(null)
  const activeServer = useRef(initialServer)
  const [targets, setTargets] = useState<Target[]>([]),
    [target, setTarget] = useState<Target>()
  // Home selects a list, never a destination for messages. Keep target bound to
  // the chat even if the list switches or a different server becomes reachable.
  const [home, setHome] = useState<boolean>(
    () => resumeUpdate?.home ?? localStorage.getItem(homePreference) === "true",
  )
  const combined = useHome(targets, home, target?.id)
  const homeActive = useRef(home)
  const [lost, setLost] = useState<"offline" | "sign-in" | null>(navigator.onLine ? null : "offline")
  const [ready, setReady] = useState(false),
    [version, setVersion] = useState(""),
    [diagnostic, setDiagnostic] = useState("")
  const [online, setOnline] = useState<boolean>(),
    [error, setError] = useState("")
  const [history, setHistory] = useState<Page>(emptyPage),
    [archives, setArchives] = useState<Page>(emptyPage)
  const [listing, setListing] = useState(false)
  const [canRename, setCanRename] = useState(false)
  const lists = useRef(listState())
  const [session, setSession] = useState<Session>(),
    [rows, setRows] = useState<Row[]>([])
  const latest = useRef<Session | undefined>(undefined),
    selection = useRef<Selection>(resumeUpdate?.selection ?? {})
  // Cached rows are a read-only placeholder. The host always splices against
  // its own fresh projection, never against last visit's rows.
  const [preview, setPreview] = useState(() => {
    const thread = selection.current.thread
    return thread ? savedReading(readingKey(initialServer, thread)) : undefined
  })
  const activeReading = useRef<Reading>(undefined)
  const liveRows = useRef<Row[]>([])
  // A fresh chat reserves a view before the host confirms its settings.
  // Navigating away while it opens must never reuse that view.
  const nextView = useRef(0)
  const view = useRef(0)
  // New thread settings are only durable once a turn has started.
  const unsentSettings = useRef(false)
  const lastUser = useRef<{ thread?: string; row?: string }>({ thread: selection.current.thread })
  const [generation, setGeneration] = useState(0)
  const [reconnectAttempt, setReconnectAttempt] = useState(0)
  const [creating, setCreating] = useState<"fork" | "fresh">()
  const composer = useRef<Draft>(null)
  const [initialDraft, setInitialDraft] = useState(() => new Draft())

  const [alert, setAlert] = useState(false)
  const resetChat = useCallback(
    (next: Selection = {}, destination = activeServer.current, token = ++nextView.current) => {
      // Snapshot only on departure, never on every token of a streaming turn.
      activeReading.current?.saveLatest()
      activeReading.current = undefined
      view.current = token
      setGeneration(token)
      setCreating(undefined)
      // A new workspace cannot be reopened until its first turn is saved.
      const previous = selection.current.thread
      if (previous && composer.current && !latest.current?.deleted)
        saveDraft(activeServer.current, previous, composer.current)
      setInitialDraft((next.thread && takeDraft(destination, next.thread)) || new Draft())
      liveRows.current = []
      setPreview(next.thread ? savedReading(readingKey(destination, next.thread)) : undefined)
      selection.current = next
      lastUser.current = { thread: next.thread }
      unsentSettings.current = !!next.value || !!next.inherit
      latest.current = undefined
      setSession(undefined)
      setRows([])
      setError("")
      setAlert(false)
    },
    [],
  )
  const resetTarget = useCallback(
    (next?: Selection, destination?: string) => {
      resetChat(next, destination)
      lists.current = listState()
      setHistory(emptyPage)
      setArchives(emptyPage)
      setCanRename(false)
      setListing(false)
      setOnline(undefined)
      setDiagnostic("")
      setVersion("")
      setReady(false)
    },
    [resetChat],
  )
  const call = useCallback<Call>((op, fields) => {
    const client = connection.current
    if (!client) return Promise.reject(Error("Disconnected"))
    const request = client.call(op, {
      thread: latest.current?.id,
      ...(op === "edit" && { view: view.current }),
      ...fields,
    })
    const token = view.current
    if (["model", "effort", "profile", "directory"].includes(op)) unsentSettings.current = true
    if (op === "send" || op === "retryEdit") {
      // The accepted message and its response belong on the live tail,
      // even when an older history page is still in flight.
      request.then(
        (result) => {
          if (
            view.current === token &&
            connection.current === client &&
            (result as { accepted?: boolean }).accepted &&
            activeReading.current?.restoring
          ) {
            activeReading.current.save()
          }
        },
        () => {},
      )
    }
    return request
  }, [])
  const shown = preview?.rows.length ? preview.rows : rows
  const thread = session?.id ?? selection.current.thread
  // A cold preview races the server. A lookup from another selection, or
  // one that finishes after the session opens, must never replace live rows.
  useEffect(() => {
    if (
      !target ||
      !thread ||
      preview?.rows.length ||
      session?.connected ||
      session?.issue ||
      !targets.some((item) => item.id === target.id)
    )
      return
    let cancelled = false
    storedReading(readingKey(target.id, thread)).then((snapshot) => {
      if (
        !cancelled &&
        generation === view.current &&
        activeServer.current === target.id &&
        !latest.current?.connected &&
        !latest.current?.issue &&
        snapshot?.rows.length
      )
        setPreview(snapshot)
    })
    return () => {
      cancelled = true
    }
  }, [target, thread, targets, generation, preview?.rows.length, session?.connected, session?.issue])
  const reading = useMemo(
    () =>
      target && thread && !session?.deleted
        ? readingFor(
            readingKey(target.id, thread),
            shown,
            !!preview,
            () => {
              if (latest.current?.connected) setPreview(undefined)
            },
            session?.earlier,
            session?.turnContext,
            session?.loadingRecent,
          )
        : undefined,
    [target, thread, shown, preview, session?.deleted, session?.earlier, session?.turnContext, session?.loadingRecent],
  )
  useLayoutEffect(() => {
    activeReading.current = session?.connected ? reading : undefined
  }, [reading, session?.connected])

  // Throttle snapshots instead of waiting for a full second of silence,
  // which a busy turn may never provide.
  const snapshotTimer = useRef(0)
  useEffect(() => {
    if (!session?.connected || !reading || reading.restoring || snapshotTimer.current) return
    snapshotTimer.current = window.setTimeout(() => {
      snapshotTimer.current = 0
      activeReading.current?.saveLatest()
    }, 2000)
  }, [session?.connected, reading])
  useEffect(() => {
    const save = () => activeReading.current?.saveLatest()
    const hidden = () => {
      if (document.hidden) save()
    }
    window.addEventListener("pagehide", save)
    document.addEventListener("visibilitychange", hidden)
    return () => {
      clearTimeout(snapshotTimer.current)
      snapshotTimer.current = 0
      window.removeEventListener("pagehide", save)
      document.removeEventListener("visibilitychange", hidden)
    }
  }, [])

  // One background read at a time, bounded by the previously loaded row.
  // Newer turns can change the number of pages since the last visit. The
  // host acknowledges each batch after publishing its transcript splice.
  useEffect(() => {
    const client = connection.current
    if (!preview || !client || generation !== view.current || !ready || !session?.connected) return
    // Let the host finish its initial automatic prepends before resuming
    // towards a deeper bookmark. Current live controls stay usable at the tail.
    if (preview.first && session.loadingRecent) return
    const boundary = preview.first ?? preview.rows[0]?.id
    let cancelled = false
    const current = () => !cancelled && connection.current === client && view.current === generation
    async function restore() {
      while (
        current() &&
        boundary &&
        activeReading.current?.position &&
        latest.current?.earlier &&
        !latest.current.notice &&
        !rowContaining(liveRows.current, boundary)
      ) {
        const first = liveRows.current[0]?.id
        const result = await client!.call("earlier", { thread, restore: true })
        // Old hosts acknowledge without an advanced flag. Avoid looping
        // if neither the host cursor nor the first visible message moved.
        if (!(result.advanced ?? first !== liveRows.current[0]?.id)) break
      }
    }
    restore()
      .catch((error) => {
        if (current()) setError(error.message)
      })
      .finally(() => {
        if (current()) setPreview(undefined)
      })
    return () => {
      cancelled = true
    }
  }, [preview, generation, ready, session?.connected, session?.loadingRecent, thread])

  const load = useCallback(async function load(archived = false, cursor?: string, refresh = false) {
    const client = connection.current
    if (!client) return
    const state = lists.current
    const list = archived ? state.archives : state.history
    const request = ++list.request
    const current = () => !homeActive.current && client === connection.current && state === lists.current
    state.pending++
    if (!refresh) setListing(true)
    try {
      // Reconcile the loaded pages atomically so a change to Recents never
      // removes an older search result just because it is off the first page.
      const items: Thread[] = []
      let next = cursor
      let page
      let count = 0
      do {
        page = await client.call("list", { archived, cursor: next })
        if (!current()) return
        if (request !== list.request) {
          state.refresh = true
          return
        }
        items.push(...page.items.map((item) => ({ ...item, archived })))
        next = page.cursor
        count++
      } while (refresh && next && count < list.pages)
      list.pages = cursor ? list.pages + 1 : count
      const put = archived ? setArchives : setHistory
      put((prev) => ({
        items: [...new Map([...(cursor ? prev.items : []), ...items].map((t) => [t.id, t])).values()],
        cursor: next,
      }))
      setOnline(true)
      setCanRename(page.canRename)
      setVersion(page.version || "")
      setDiagnostic(page.diagnostic || "")
    } catch (e) {
      if (current() && request === list.request) {
        setOnline(false)
        setError((e as Error).message)
      }
    } finally {
      state.pending--
      if (current() && !state.pending) {
        setListing(false)
        if (state.refresh) {
          state.refresh = false
          load(false, undefined, true)
          if (state.archives.pages) load(true, undefined, true)
        }
      }
    }
  }, [])

  const refreshLists = useCallback(() => {
    // Home already observes this server. A duplicate thread list here
    // would queue ahead of the next send or history read on the chat socket.
    if (homeActive.current) return
    const state = lists.current
    if (state.pending) state.refresh = true
    else {
      load(false, undefined, true)
      if (state.archives.pages) load(true, undefined, true)
    }
  }, [load])

  function changeServer(destination: Target, next?: Selection) {
    resetTarget(next, destination.id)
    activeServer.current = destination.id
    setTarget(destination)
    setReconnectAttempt((n) => n + 1)
  }
  function open(next: Selection = {}, source?: Target) {
    // A reconnecting socket still points to the first assignment until select
    // succeeds. Let the handshake open this chat on its confirmed destination.
    if (source && (!ready || source.id !== activeServer.current)) {
      if (!targets.some((t) => t.id === source.id)) return setError("This server is no longer available.")
      return changeServer(source, next)
    }
    resetChat(next)
    const token = view.current
    call("open", {
      view: token,
      ...next,
      lazyOutput: true,
      lazyToolOutput: true,
      fold: localStorage.fold === "true",
    }).catch((e) => {
      if (token === view.current) setError(e.message)
    })
  }
  async function createChat(kind: "fork" | "fresh") {
    const thread = latest.current?.id
    if (!thread || creating) return
    if (kind === "fresh" && !selection.current.thread && composer.current?.occupied)
      return setError("Send or clear this draft before starting another chat.")
    const client = connection.current
    const token = view.current
    const current = () =>
      client === connection.current && token === view.current && latest.current?.id === thread
    setCreating(kind)
    setError("")
    try {
      if (kind === "fresh") {
        const next = ++nextView.current
        const { inherit } = await call("fresh", {
          thread,
          view: next,
          lazyOutput: true,
          lazyToolOutput: true,
          fold: localStorage.fold === "true",
        })
        // The host acknowledges first, followed by the new view's reset.
        if (current()) resetChat({ inherit }, activeServer.current, next)
        return
      }
      const { id } = await call("fork", { thread })
      if (client === connection.current) refreshLists()
      if (!current()) return
      if (!id || id === thread) throw Error("Couldn’t open the fork.")
      if (composer.current?.read().busy)
        return setError("Fork saved in Recents. Finish your upload or send before switching.")
      open({ thread: id })
    } catch (e) {
      if (current()) setError((e as Error).message)
    } finally {
      if (token === view.current) setCreating(undefined)
    }
  }
  function reloadForUpdate() {
    if (
      !target ||
      hasSavedDrafts() ||
      unsentSettings.current ||
      latest.current?.plan ||
      window.history.state?.roxyUpdate
    )
      return
    const { thread, archived } = selection.current
    window.history.replaceState(
      {
        roxyUpdate: {
          target: target.id,
          home,
          selection: { thread, archived },
        },
      },
      "",
    )
    window.location.reload()
  }
  function reconnect() {
    if (home) combined.refresh()
    if (!ready || !latest.current?.id) {
      // A stalled handshake has no live session to retry. Restart the
      // connection without changing the selected chat or its draft.
      setReady(false)
      setReconnectAttempt((n) => n + 1)
      return
    }
    refreshLists()
    call("retry").catch((e) => setError(e.message))
  }
  function switchTo(next?: Target) {
    // Home owns a separate list subscription for every assignment. Keep the
    // chat socket open but release its old single-server observer.
    if (!next && !homeActive.current) {
      setListing(false)
      connection.current?.call("unlist").catch(() => {})
    }
    homeActive.current = !next
    setHome(!next)
    if (!next) {
      localStorage.setItem(homePreference, "true")
      return
    }
    localStorage.removeItem(homePreference)
    localStorage.setItem(preferredServer, next.id)
    if (next.id !== activeServer.current) changeServer(next)
    else if (home && ready) refreshLists()
  }
  useEffect(() => {
    const events = new AbortController()
    const { signal } = events
    let signIn: BroadcastChannel | undefined
    let timer = 0,
      attempt = 0
    function connect() {
      if (signal.aborted) return
      clearTimeout(timer)
      signIn?.close()
      signIn = undefined
      let opened = false
      const previous = lists.current
      lists.current = listState()
      lists.current.history.pages = previous.history.pages
      lists.current.archives.pages = previous.archives.pages
      const client = new Connection(
        (packet) => {
          if (connection.current !== client) return
          if (packet.event === "sessions") {
            if (packet.target !== activeServer.current) return
            if (packet.deleted) {
              forgetReading(readingKey(packet.target, packet.deleted))
              forgetDraft(packet.target, packet.deleted)
              // The host follows deletion cleanup with a coalesced list refresh.
              return
            }
            refreshLists()
            return
          }
          if (packet.event === "reverted") {
            clearReading(readingKey(activeServer.current, packet.thread))
            if (packet.view === view.current && packet.thread === selection.current.thread) {
              activeReading.current = undefined
              setPreview(undefined)
              // Keep the visible prefix on screen while waiting for the
              // replacement splice, whose indices still refer to liveRows.
              const draft = composer.current
              const key = draft?.read().busy && draft.readEdit()?.key
              const cut = key ? liveRows.current.findIndex((row) => row.id === key) : -1
              setRows(cut < 0 ? [] : liveRows.current.slice(0, cut))
            }
            return
          }
          if (packet.view !== view.current) return
          if (packet.event === "finished") {
            const prev = latest.current
            if (
              prev?.turn === packet.turn &&
              prev.id &&
              document.hidden &&
              localStorage[notificationKey(activeServer.current, prev.id)] === "true" &&
              "Notification" in window &&
              Notification.permission === "granted"
            ) {
              navigator.serviceWorker?.ready.then((r) =>
                r.showNotification(prev.title, { body: "Turn " + packet.status, tag: packet.turn }),
              )
            }
            return
          }
          const s = packet.state
          // Earlier context arrives just once on the active turn, independently
          // of transcript splices. Never carry it across views or turns.
          if (!packet.reset && s.turn && s.turn === latest.current?.turn)
            s.turnContext ??= latest.current.turnContext
          if (s.id && s.id === selection.current.thread) selection.current.archived = s.archived
          // A new thread can have an ID before its first turn has been persisted.
          // Reopen an empty workspace as new so an unsent draft stays editable.
          if (s.id && s.connected) {
            if (s.turn) unsentSettings.current = false
            if (s.turn || packet.rows.some((row) => row.role)) {
              selection.current.thread = s.id
              delete selection.current.inherit
            }
            if (!selection.current.thread && s.directory) selection.current.value = s.directory
          }
          if (packet.reset) {
            const id = s.id ?? selection.current.thread
            // A socket reconnect can reset the same chat without resetChat.
            activeReading.current?.saveLatest()
            const snapshot = id ? savedReading(readingKey(activeServer.current, id)) : undefined
            setPreview(snapshot)
          }
          if (s.deleted && s.id && !latest.current?.deleted) {
            activeReading.current = undefined
            forgetReading(readingKey(activeServer.current, s.id))
            setPreview(undefined)
          }
          if (s.issue && !s.connecting && !s.connected) setPreview(undefined)
          latest.current = s
          setSession(s)
          setAlert(!!s.id && localStorage[notificationKey(activeServer.current, s.id)] === "true")
          if (packet.reset || packet.remove || packet.rows.length) {
            const next = packet.reset ? [] : liveRows.current.slice()
            next.splice(packet.at, packet.remove, ...packet.rows)
            liveRows.current = next
            setRows(next)
          }
        },
        async () => {
          opened = true
          try {
            const { items } = await client.call("targets")
            if (connection.current !== client) return
            // Reopening the chat socket must not restart Home pagination.
            setTargets((old) =>
              old.length === items.length &&
              items.every((t, i) => t.id === old[i].id && t.name === old[i].name)
                ? old
                : items,
            )
            const active = activeServer.current
            const chosen = items.find((t) => t.id === active)
            if (!chosen && active) {
              if (localStorage.getItem(preferredServer) === active) localStorage.removeItem(preferredServer)
              resetTarget()
            }
            const next = chosen || items[0]
            activeServer.current = next.id
            setTarget(next)
            if (chosen) await client.call("select", { target: chosen.id })
            if (connection.current !== client) return
            setLost(null)
            setError("")
            attempt = 0
            const token = view.current
            await client
              .call("open", {
                view: token,
                ...selection.current,
                lazyOutput: true,
                lazyToolOutput: true,
                fold: localStorage.fold === "true",
              })
              .catch((e) => {
                // A host restart can expire unsaved settings. Keep navigation
                // available without reopening the draft under default permissions.
                if (!selection.current.inherit || view.current !== token) throw e
                if (connection.current === client) {
                  latest.current = undefined
                  setSession(undefined)
                  setError(e.message)
                }
              })
            if (connection.current === client) {
              setReady(true)
              refreshLists()
            }
          } catch (e) {
            if (connection.current === client) setError((e as Error).message)
          }
        },
        async () => {
          if (connection.current !== client) return
          setReady(false)
          setLost("offline")
          if (!opened && navigator.onLine) {
            const expired = await needsSignIn(signal)
            if (connection.current !== client) return
            if (expired) {
              // Pause backoff. A protected return page can wake the original
              // window without needing an opener or reading session cookies.
              setLost("sign-in")
              signIn = new BroadcastChannel("roxy-access")
              signIn.onmessage = (event) => {
                if (event.data === "signed-in") resume()
              }
              return
            }
          }
          timer = window.setTimeout(connect, Math.min(15000, 500 * 2 ** attempt++))
        },
      )
      connection.current = client
    }
    connect()
    function resume() {
      if (document.hidden) return
      const ws = connection.current?.ws
      if (!ws || ws.readyState >= WebSocket.CLOSING) {
        connect()
      } else if (
        ws.readyState === WebSocket.OPEN &&
        latest.current?.id &&
        !latest.current.connected &&
        !latest.current.connecting
      )
        call("retry").catch((e) => setError(e.message))
    }
    function disconnected() {
      setLost("offline")
      setReady(false)
      connection.current?.ws.close()
    }
    window.addEventListener("offline", disconnected, { signal })
    document.addEventListener("visibilitychange", resume, { signal })
    window.addEventListener("online", resume, { signal })
    window.addEventListener("pageshow", resume, { signal })
    return () => {
      signIn?.close()
      clearTimeout(timer)
      events.abort()
      connection.current?.ws.close()
      connection.current = null
    }
  }, [reconnectAttempt, call, refreshLists, resetTarget])
  const userRow = rows.findLast((row) => row.role === "user")?.id
  useEffect(() => {
    if (!session?.connected || !session.id || !userRow || session.archived) return
    const id = session.id
    // Opening a transcript establishes its last message. Only a subsequent
    // user message moves an existing chat ahead of other recent chats.
    const { thread, row } = lastUser.current
    const sent = !thread || (thread === id && row !== undefined && row !== userRow)
    lastUser.current = { thread: id, row: userRow }
    setHistory((prev) => {
      const index = prev.items.findIndex((t) => t.id === id)
      const old = prev.items[index]
      // Reconnection reloads the first page and may leave this chat off it.
      if (!old && !sent) return prev
      const first = rows.find((r) => r.role === "user")?.message
      const title =
        session.title === "New Session" && first
          ? messageText(first).split("\n")[0] || session.title
          : session.title
      const next = {
        id,
        title,
        directory: session.directory,
        time: old && !sent ? old.time : Date.now() / 1000,
        status: session.turn ? "running" : "idle",
      }
      if (old && !sent) return { ...prev, items: prev.items.with(index, next) }
      return { ...prev, items: [next, ...prev.items.filter((t) => t.id !== id)] }
    })
  }, [
    session?.id,
    session?.connected,
    session?.title,
    session?.directory,
    session?.turn,
    userRow,
    session?.archived,
  ])
  async function toggleAlert() {
    if (!session?.id || !target) return
    if (
      !alert &&
      (!("Notification" in window) ||
        !navigator.serviceWorker ||
        (await Notification.requestPermission()) !== "granted")
    ) {
      setError("Allow notifications for this site. On iPhone, open Roxy from the Home Screen.")
      return
    }
    localStorage[notificationKey(target.id, session.id)] = String(!alert)
    setAlert(!alert)
  }
  async function rename(thread: Thread, value: string) {
    const client = connection.current
    if (thread.source && (!ready || thread.source.id !== activeServer.current))
      return combined.act("rename", thread, value)
    await call("rename", { thread: thread.id, value })
    if (client !== connection.current) return
    if (selection.current.thread === thread.id) selection.current.title = value
    setHistory((prev) => ({
      ...prev,
      items: prev.items.map((item) =>
        item.id === thread.id && item.title === thread.title ? { ...item, title: value } : item,
      ),
    }))
  }
  async function manage(op: "archive" | "delete", item: Thread) {
    const thread = item.id
    const owner = item.source?.id ?? activeServer.current
    const client = connection.current
    const token = view.current
    const forget = () => {
      const key = readingKey(owner, thread)
      if (activeReading.current?.key === key) activeReading.current = undefined
      forgetReading(key)
      forgetDraft(owner, thread)
    }
    try {
      if (item.source && (!ready || owner !== activeServer.current)) {
        await combined.act(op, item)
        if (op === "delete") forget()
        return
      }
      await call(op, { thread })
      if (client === connection.current && view.current === token && thread === latest.current?.id) open()
      if (op === "delete") forget()
      if (client === connection.current) refreshLists()
    } catch (e) {
      if (client === connection.current) setError((e as Error).message)
    }
  }
  return {
    targets,
    target,
    switchTo,
    home,
    available: combined.available,
    unavailable: combined.unavailable,
    reloadForUpdate,
    reconnect,
    ready,
    online: home ? combined.server?.online : online,
    lost,
    error,
    setError,
    version: home ? combined.server?.version : version,
    diagnostic: home ? combined.server?.diagnostic : diagnostic,
    session,
    selectedThread: selection.current.thread,
    selectedTitle: selection.current.title,
    rows: shown,
    reading,
    generation,
    composer,
    initialDraft,
    creating,
    createChat,
    open,
    call,
    alert,
    toggleAlert,
    history: home ? combined.history : history,
    archives: home ? combined.archives : archives,
    listing: home ? combined.listing : listing,
    load: home ? combined.load : load,
    refreshProjects: home ? combined.refreshProjects : refreshLists,
    canRename,
    rename,
    manage,
  }
}
