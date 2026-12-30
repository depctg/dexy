import { useState, useRef, useCallback, useEffect, useEffectEvent, useMemo } from "react"
import { needsSignIn } from "./access"
import { useHome } from "./useHome"
import { useTranscript } from "./useTranscript"
import { Connection } from "./connection"
import { forgetDraft, hasSavedDrafts, saveDraft, takeDraft, Draft } from "./drafts"
import { messageText, transcriptOptions, type Call, type Target, type Thread } from "./types"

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
const onlyServerKey = "roxy.onlyServer"
const initialOnlyServer = localStorage.getItem(onlyServerKey)

// Only an update resumes this window's chat, including its original server.
const update = window.history.state?.roxyUpdate
const resumeUpdate = initialOnlyServer && initialOnlyServer !== update?.target ? undefined : update
if (update) window.history.replaceState(null, "")
// Other tabs may change the preference while this window has an unsent draft.
const initialServer: string =
  initialOnlyServer || resumeUpdate?.target || localStorage.getItem(preferredServer) || ""

// Both layouts own one logical chat. Reconnecting preserves its composer.
export function useChat() {
  const connection = useRef<Connection | null>(null)
  const activeServer = useRef(initialServer)
  const [assignments, setAssignments] = useState<Target[]>([]),
    [target, setTarget] = useState<Target>()
  const [onlyServer, setOnlyServer] = useState(initialOnlyServer)
  // Changing visibility must not reconnect the chat or replace its composer.
  const retainedServer = useEffectEvent(() => onlyServer)
  const targets = useMemo(
    () => (onlyServer ? assignments.filter((t) => t.id === onlyServer) : assignments),
    [assignments, onlyServer],
  )
  // Home selects a list, never a destination for messages. Keep target bound to
  // the chat even if the list switches or a different server becomes reachable.
  const [home, setHome] = useState<boolean>(
    () => resumeUpdate?.home ?? localStorage.getItem(homePreference) === "true",
  )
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
  const selection = useRef<Selection>(resumeUpdate?.selection ?? {})
  const { transcript, session, rows, shown, reading } =
    useTranscript(connection, target?.id, selection.current.thread, ready, setError)
  const forget = useCallback((server: string, thread: string) => {
    transcript.remove(server, thread)
    forgetDraft(server, thread)
  }, [transcript])
  const combined = useHome(targets, home, target?.id, forget)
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
      view.current = token
      setGeneration(token)
      setCreating(undefined)
      // A new workspace cannot be reopened until its first turn is saved.
      const previous = selection.current.thread
      if (previous && composer.current && !transcript.latest?.deleted)
        saveDraft(activeServer.current, previous, composer.current)
      setInitialDraft((next.thread && takeDraft(destination, next.thread)) || new Draft())
      transcript.reset(destination, next.thread)
      selection.current = next
      lastUser.current = { thread: next.thread }
      unsentSettings.current = !!next.value || !!next.inherit
      setError("")
      setAlert(false)
    },
    [transcript],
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
      thread: transcript.latest?.id,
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
            (result as { accepted?: boolean }).accepted
          )
            transcript.accepted()
        },
        () => {},
      )
    }
    return request
  }, [transcript])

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
      ...transcriptOptions(),
      fold: localStorage.fold === "true",
    }).catch((e) => {
      if (token === view.current) setError(e.message)
    })
  }
  async function createChat(kind: "fork" | "fresh") {
    const thread = transcript.latest?.id
    if (!thread || creating) return
    if (kind === "fresh" && !selection.current.thread && composer.current?.occupied)
      return setError("Send or clear this draft before starting another chat.")
    const client = connection.current
    const token = view.current
    const current = () =>
      client === connection.current && token === view.current && transcript.latest?.id === thread
    setCreating(kind)
    setError("")
    try {
      if (kind === "fresh") {
        const next = ++nextView.current
        const { inherit } = await call("fresh", {
          thread,
          view: next,
          ...transcriptOptions(),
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
      transcript.latest?.plan ||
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
    if (!ready || !transcript.latest?.id) {
      // A stalled handshake has no live session to retry. Restart the
      // connection without changing the selected chat or its draft.
      setReady(false)
      setReconnectAttempt((n) => n + 1)
      return
    }
    refreshLists()
    call("retry").catch((e) => setError(e.message))
  }
  function toggleOtherServers() {
    if (onlyServer) {
      localStorage.removeItem(onlyServerKey)
      setOnlyServer(null)
      if (!target) reconnect()
    } else if (target) {
      // A chat opened from Home may differ from the last profile selection.
      localStorage.setItem(onlyServerKey, target.id)
      setOnlyServer(target.id)
    }
  }
  function switchTo(next?: Target) {
    if (next && !targets.some((t) => t.id === next.id)) return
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
    // Keep the handshaking socket private. Until selection succeeds, list,
    // preview and other UI requests would reach the host's first assignment.
    let socket: Connection
    let signIn: BroadcastChannel | undefined
    let timer = 0,
      attempt = 0
    function connect() {
      if (signal.aborted) return
      clearTimeout(timer)
      signIn?.close()
      signIn = undefined
      connection.current = null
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
              forget(packet.target, packet.deleted)
              // The host follows deletion cleanup with a coalesced list refresh.
              return
            }
            refreshLists()
            return
          }
          if (packet.event === "reverted") {
            const draft = composer.current
            transcript.revert(
              activeServer.current,
              packet.thread,
              packet.view === view.current && packet.thread === selection.current.thread,
              draft?.read().busy ? draft.readEdit()?.key : undefined,
            )
            return
          }
          if (packet.view !== view.current) return
          if (packet.event === "finished") {
            const prev = transcript.latest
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
          transcript.receive(activeServer.current, selection.current.thread, packet)
          setAlert(!!s.id && localStorage[notificationKey(activeServer.current, s.id)] === "true")
        },
        async () => {
          opened = true
          try {
            const { items } = await client.call("targets")
            if (signal.aborted || socket !== client) return
            // Reopening the chat socket must not restart Home pagination.
            setAssignments((old) =>
              old.length === items.length &&
              items.every((t, i) => t.id === old[i].id && t.name === old[i].name)
                ? old
                : items,
            )
            const retained = retainedServer()
            const active = retained || activeServer.current
            const chosen = items.find((t) => t.id === active)
            if (!chosen && active) {
              resetTarget()
              if (retained) {
                setTarget(undefined)
                setLost(null)
                setError("This server is unavailable. Turn off Hide other servers in Settings to switch servers.")
                return
              }
              if (localStorage.getItem(preferredServer) === active) localStorage.removeItem(preferredServer)
            }
            const next = chosen || items[0]
            activeServer.current = next.id
            setTarget(next)
            if (chosen) await client.call("select", { target: chosen.id })
            if (signal.aborted || socket !== client) return
            connection.current = client
            setLost(null)
            setError("")
            attempt = 0
            const token = view.current
            await client
              .call("open", {
                view: token,
                ...selection.current,
                ...transcriptOptions(),
                fold: localStorage.fold === "true",
              })
              .catch((e) => {
                // A host restart can expire unsaved settings. Keep navigation
                // available without reopening the draft under default permissions.
                if (!selection.current.inherit || view.current !== token) throw e
                if (connection.current === client) {
                  transcript.reset()
                  setError(e.message)
                }
              })
            if (connection.current === client) {
              setReady(true)
              refreshLists()
            }
          } catch (e) {
            if (!signal.aborted && socket === client) setError((e as Error).message)
          }
        },
        async () => {
          if (signal.aborted || socket !== client) return
          setReady(false)
          setLost("offline")
          if (!opened && navigator.onLine) {
            const expired = await needsSignIn(signal)
            if (signal.aborted || socket !== client) return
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
      socket = client
    }
    connect()
    function resume() {
      if (document.hidden) return
      const ws = socket.ws
      if (ws.readyState >= WebSocket.CLOSING) {
        connect()
      } else if (
        ws.readyState === WebSocket.OPEN &&
        transcript.latest?.id &&
        !transcript.latest.connected &&
        !transcript.latest.connecting
      )
        call("retry").catch((e) => setError(e.message))
    }
    function disconnected() {
      setLost("offline")
      setReady(false)
      socket.ws.close()
    }
    window.addEventListener("offline", disconnected, { signal })
    document.addEventListener("visibilitychange", resume, { signal })
    window.addEventListener("online", resume, { signal })
    window.addEventListener("pageshow", resume, { signal })
    return () => {
      signIn?.close()
      clearTimeout(timer)
      events.abort()
      socket.ws.close()
      connection.current = null
    }
  }, [reconnectAttempt, call, refreshLists, resetTarget, forget, transcript])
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
    try {
      if (item.source && (!ready || owner !== activeServer.current)) {
        await combined.act(op, item)
        if (op === "delete") forget(owner, thread)
        return
      }
      await call(op, { thread })
      if (client === connection.current && view.current === token && thread === transcript.latest?.id) open()
      if (op === "delete") forget(owner, thread)
      if (client === connection.current) refreshLists()
    } catch (e) {
      if (client === connection.current) setError((e as Error).message)
    }
  }
  return {
    targets,
    target,
    hideOtherServers: !!onlyServer,
    missingServer: !!onlyServer && assignments.length > 0 && !target,
    toggleOtherServers,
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
