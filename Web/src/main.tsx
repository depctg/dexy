import { Popover } from "./Popover"
import { AppStatus, Install, needsInstallation, PhoneInstall } from "./Install"
import { useCallback, useEffect, useMemo, useRef, useState, lazy, Suspense } from "react"
import { createRoot } from "react-dom/client"
import {
  Archive,
  BriefcaseBusiness,
  ChevronRight,
  House,
  Moon,
  PanelsTopLeft,
  Bell,
  BellRing,
  Check,
  ChevronDown,
  Ellipsis,
  Folder,
  FolderOpen,
  History,
  ListFilter,
  Menu,
  PanelLeft,
  RefreshCw,
  Search,
  Settings2,
  SquarePen,
  Trash2,
  Upload,
  X,
} from "lucide-react"
import { Connection } from "./connection"
import { Actions, Transcript } from "./Transcript"
import { Files } from "./Files"
import { Composer } from "./Composer"
import { Dialog, Icon } from "./ui"
import {
  messageText,
  folder,
  type Call,
  type Row,
  type Target as Backend,
  type Session,
  type FileRef,
  type Thread,
} from "./types"
import { mobile, useViewport } from "./viewport"
import "./style.css"
import "./mobile.css"

const Preview = lazy(() => import("./Preview"))
type Page = { items: Thread[]; cursor?: string }
type Selection = { thread?: string; archived?: boolean; title?: string; value?: string }
const compact = () => mobile.matches
const notificationKey = (target: string, id: string) => "alert." + target + "." + id
const emptyPage = { items: [] }
function App() {
  const connection = useRef<Connection | null>(null),
    picker = useRef<HTMLInputElement>(null)
  const [targets, setTargets] = useState<Backend[]>([]),
    [selected, setSelected] = useState<Backend>(),
    [target, setTarget] = useState<Backend>()
  const [lost, setLost] = useState(!navigator.onLine),
    [offlineDraft, setOfflineDraft] = useState("")
  const [ready, setReady] = useState(false),
    [version, setVersion] = useState(""),
    [diagnostic, setDiagnostic] = useState("")
  const [online, setOnline] = useState<boolean>(),
    [error, setError] = useState("")
  const [history, setHistory] = useState<Page>(emptyPage),
    [archives, setArchives] = useState<Page>(emptyPage)
  const [listing, setListing] = useState(false)
  const [session, setSession] = useState<Session>(),
    [rows, setRows] = useState<Row[]>([])
  const latest = useRef<Session | undefined>(undefined),
    selection = useRef<Selection>({})
  const view = useRef(0),
    depth = useRef(0)
  const [generation, setGeneration] = useState(0)
  const [phone, setPhone] = useState(compact)
  const [drawer, setDrawer] = useState(!compact()),
    [files, setFiles] = useState(innerWidth >= 1160)
  const [search, setSearch] = useState(false),
    [q, setQ] = useState("")
  const [sheet, setSheet] = useState(""),
    [context, setContext] = useState<Thread>(),
    [file, setFile] = useState<FileRef>()
  const [fold, setFold] = useState(localStorage.fold === "true")
  const [alert, setAlert] = useState(false)
  const [theme, setTheme] = useState(localStorage.theme || "system")
  const [pins, setPins] = useState<string[]>(JSON.parse(localStorage.pins || "[]"))
  const call = useCallback<Call>((op, fields) => {
    const client = connection.current
    if (!client) return Promise.reject(Error("Disconnected"))
    const request = client.call(op, { thread: latest.current?.id, ...fields })
    const token = view.current
    if (op === "earlier")
      request.then(
        () => {
          if (view.current === token) depth.current++
        },
        () => {},
      )
    return request
  }, [])
  const closePreview = useCallback(() => {
    setFile(undefined)
    if (compact()) setFiles(false)
  }, [])
  const actions = useMemo(
    () => ({
      call,
      preview: setFile,
      error: setError,
      locked: !ready || !session?.connected || session.readOnly,
    }),
    [call, ready, session?.connected, session?.readOnly],
  )
  const load = useCallback(async (archived = false, cursor?: string) => {
    const client = connection.current
    if (!client) return
    setListing(true)
    try {
      const page = await client.call("list", { archived, cursor })
      if (client !== connection.current) return
      const items = page.items.map((item) => ({ ...item, archived }))
      const put = archived ? setArchives : setHistory
      put((prev) => ({
        items: [...new Map([...(cursor ? prev.items : []), ...items].map((t) => [t.id, t])).values()],
        cursor: page.cursor,
      }))
      setOnline(true)
      setVersion(page.version || "")
      setDiagnostic(page.diagnostic || "")
    } catch (e) {
      if (client === connection.current) {
        setOnline(false)
        setError((e as Error).message)
      }
    } finally {
      if (client === connection.current) setListing(false)
    }
  }, [])
  const open = useCallback(
    (next: Selection = {}) => {
      view.current++
      depth.current = 0
      selection.current = next
      setOfflineDraft("")
      latest.current = undefined
      setGeneration((n) => n + 1)
      setSession(undefined)
      setRows([])
      setError("")
      setSheet("")
      setFile(undefined)
      setSearch(false)
      if (compact()) {
        setDrawer(false)
        setFiles(false)
      }
      call("open", { view: view.current, ...next, fold: localStorage.fold === "true" }).catch((e) =>
        setError(e.message),
      )
    },
    [call],
  )
  useEffect(() => {
    let disposed = false,
      timer = 0,
      attempt = 0
    let active = selected?.id || ""
    function connect() {
      if (disposed) return
      clearTimeout(timer)
      let restore = depth.current
      const client = new Connection(
        (packet) => {
          if (connection.current !== client || packet.view !== view.current) return
          if (packet.event === "finished") {
            const prev = latest.current
            if (
              prev?.turn === packet.turn &&
              prev.id &&
              document.hidden &&
              localStorage[notificationKey(active, prev.id)] === "true" &&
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
          // A new thread can have an ID before its first turn has been persisted.
          // Reopen an empty workspace as new so an unsent draft stays editable.
          if (s.id && s.connected) {
            if (s.turn || packet.rows.some((row) => row.role)) selection.current.thread = s.id
            if (!selection.current.thread && s.directory) selection.current.value = s.directory
          }
          latest.current = s
          setSession(s)
          setAlert(!!s.id && localStorage[notificationKey(active, s.id)] === "true")
          if (packet.reset || packet.remove || packet.rows.length) {
            const replace = packet.reset
            setRows((prev) => {
              const next = replace ? [] : prev.slice()
              next.splice(packet.at, packet.remove, ...packet.rows)
              return next
            })
          }
          if (s.connected && restore) {
            const count = restore
            restore = 0
            const restoreHistory = async () => {
              for (
                let i = 0;
                i < count &&
                latest.current?.earlier &&
                view.current === packet.view &&
                connection.current === client;
                i++
              ) {
                await client.call("earlier", { thread: s.id })
              }
            }
            restoreHistory().catch((e) => setError(e.message))
          }
        },
        async () => {
          try {
            const { items } = await client.call("targets")
            if (connection.current !== client) return
            setTargets(items)
            const chosen = items.find((t) => t.id === active)
            if (!chosen && active) {
              view.current++
              restore = 0
              depth.current = 0
              selection.current = {}
              latest.current = undefined
              setGeneration((n) => n + 1)
              setHistory(emptyPage)
              setArchives(emptyPage)
              setRows([])
              setSession(undefined)
              setFile(undefined)
              setSheet("")
            }
            active = (chosen || items[0]).id
            setTarget(chosen || items[0])
            if (chosen) await client.call("select", { target: chosen.id })
            if (connection.current !== client) return
            setLost(false)
            setReady(true)
            setError("")
            attempt = 0
            await client.call("open", {
              view: view.current,
              ...selection.current,
              fold: localStorage.fold === "true",
            })
            if (connection.current === client) load()
          } catch (e) {
            if (connection.current === client) setError((e as Error).message)
          }
        },
        () => {
          if (disposed || connection.current !== client) return
          setReady(false)
          setLost(true)
          timer = window.setTimeout(connect, Math.min(15000, 500 * 2 ** attempt++))
        },
      )
      connection.current = client
    }
    connect()
    function resume() {
      if (document.hidden) return
      const ws = connection.current?.ws
      if (!ws || ws.readyState >= 2) {
        clearTimeout(timer)
        connect()
      } else if (
        ws.readyState === 1 &&
        latest.current?.id &&
        !latest.current.connected &&
        !latest.current.connecting
      )
        call("retry").catch((e) => setError(e.message))
    }
    function disconnected() {
      setLost(true)
      setReady(false)
      connection.current?.ws.close()
    }
    window.addEventListener("offline", disconnected)
    document.addEventListener("visibilitychange", resume)
    window.addEventListener("online", resume)
    window.addEventListener("pageshow", resume)
    return () => {
      disposed = true
      clearTimeout(timer)
      window.removeEventListener("offline", disconnected)
      connection.current?.ws.close()
      connection.current = null
      document.removeEventListener("visibilitychange", resume)
      window.removeEventListener("online", resume)
      window.removeEventListener("pageshow", resume)
    }
  }, [selected, call, load])
  useEffect(() => {
    if (!session?.connected || !session.id || !rows.some((r) => r.role) || session.archived) return
    const id = session.id
    setHistory((prev) => {
      const old = prev.items.find((t) => t.id === id)
      const first = rows.find((r) => r.role === "user")?.message
      const title =
        session.title === "New Session" && first?.kind === "text" ? first.text.split("\n")[0] : session.title
      const next = {
        id,
        title,
        directory: session.directory,
        time: old?.time || Date.now() / 1000,
        status: session.turn ? "running" : "idle",
      }
      return { ...prev, items: [next, ...prev.items.filter((t) => t.id !== id)] }
    })
  }, [
    session?.id,
    session?.connected,
    session?.title,
    session?.directory,
    session?.turn,
    rows.some((r) => r.role),
  ])
  useViewport(theme)
  useEffect(() => {
    const resize = () => {
      setPhone(mobile.matches)
      setDrawer(!mobile.matches)
      setFiles(innerWidth >= 1160)
    }
    mobile.addEventListener("change", resize)
    return () => mobile.removeEventListener("change", resize)
  }, [])
  useEffect(() => {
    function keys(event: KeyboardEvent) {
      if ((event.metaKey || event.ctrlKey) && event.key === "k") {
        event.preventDefault()
        setSheet("Search chats")
        setQ("")
      }
      if (event.key === "Escape" && !document.querySelector("dialog[open],.popup,.preview")) {
        setSearch(false)
        if (compact()) {
          setDrawer(false)
          setFiles(false)
        }
      }
    }
    window.addEventListener("keydown", keys)
    return () => window.removeEventListener("keydown", keys)
  }, [])
  function switchTo(id: string) {
    setSheet("")
    if (target?.id === id) return
    setHistory(emptyPage)
    setAlert(false)
    setArchives(emptyPage)
    setSession(undefined)
    setRows([])
    setOnline(undefined)
    view.current++
    depth.current = 0
    setOfflineDraft("")
    setFile(undefined)
    setSearch(false)
    setDiagnostic("")
    setVersion("")
    latest.current = undefined
    selection.current = {}
    setGeneration((n) => n + 1)
    const next = targets.find((t) => t.id === id)
    setTarget(next)
    setSelected(next)
    setReady(false)
    if (compact()) setDrawer(false)
  }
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
  function threadRow(t: Thread, detail = false) {
    return (
      <div key={t.id} className={"thread " + (session?.id === t.id ? "selected" : "")}>
        <button
          onClick={() => open({ thread: t.id, title: t.title, archived: t.archived })}
          title={t.title + " · " + t.directory}
        >
          {t.status === "running" && <i className="dot online" />}
          <span className="truncate">
            {t.title}
            {detail && (
              <small>
                {t.directory} · {new Date(t.time * 1000).toLocaleDateString()}
              </small>
            )}
          </span>
        </button>
        <Icon
          icon={Ellipsis}
          label={"Options for " + t.title}
          action={() => {
            setContext(t)
            setSheet("Chat options")
          }}
        />
      </div>
    )
  }
  async function manage(op: "archive" | "delete") {
    if (!context) return
    try {
      await call(op, { thread: context.id })
      if (context.id === session?.id) open()
      setSheet("")
      load()
      setArchives(emptyPage)
    } catch (e) {
      setError((e as Error).message)
      setSheet("")
    }
  }
  const projects = [...new Set(history.items.map((t) => t.directory).filter((v): v is string => !!v))]
  const pinned = projects.filter((p) => pins.includes(target?.id + p))
  function browse(name: string, query = "") {
    setQ(query)
    setSheet(name)
    if (name === "Archives") load(true)
  }
  const archive = sheet === "Archives"
  const page = archive ? archives : history
  const groups = Map.groupBy(
    page.items.filter((t) => (t.title + " " + (t.directory || "")).toLowerCase().includes(q.toLowerCase())),
    (t) => t.directory || "",
  )
  const empty = !rows.length && !session?.readOnly
  const displayTitle =
    session?.title === "New Session"
      ? history.items.find((t) => t.id === session.id)?.title || session.title
      : session?.title
  const alertButton = (
    <Icon
      icon={alert ? BellRing : Bell}
      label={alert ? "Disable turn alert" : "Notify when finished"}
      action={toggleAlert}
      active={alert}
      disabled={!session?.id || session.archived}
    />
  )
  const share = async () => {
    const text = rows
      .filter((r) => r.role === "user" || r.final)
      .map((r) => messageText(r.message))
      .join("\n\n")
    if (navigator.share) await navigator.share({ title: session?.title, text }).catch(() => {})
    else await navigator.clipboard.writeText(text)
  }
  function toggleFiles() {
    setFile(undefined)
    setFiles(file ? true : !files)
  }
  const availability = !ready ? "Connecting" : online === false ? "Offline" : online ? "Online" : "Checking…"
  const health = (
    <i className={"dot " + (!ready ? "" : online === true ? "online" : online === false ? "offline" : "")} />
  )
  const newChat = (
    <button className="new-chat" aria-label="New chat" onClick={() => open()}>
      <SquarePen size={21} />
      <span>New chat</span>
    </button>
  )
  const chatSearch = <Icon icon={Search} label="Search chats" action={() => browse("Search chats")} />
  return (
    <Actions.Provider value={actions}>
      <div className="app">
        {drawer && (
          <>
            <div className="scrim" onClick={() => setDrawer(false)} />
            <nav>
              {!phone && (
                <header>
                  <button className="brand" onClick={() => setSheet("Settings")}>
                    <img src="/icon.svg" alt="" width="25" height="25" /> Roxy <ChevronDown size={14} />
                  </button>
                  <div className="grow" />
                  {chatSearch}
                  <Icon icon={PanelLeft} label="Close sidebar" action={() => setDrawer(false)} />
                </header>
              )}
              <div className="nav-list">
                {phone ? (
                  <button onClick={() => setDrawer(false)}>
                    <House size={23} />
                    Home
                  </button>
                ) : (
                  newChat
                )}
                <button onClick={() => browse("Projects")}>
                  <FolderOpen size={18} />
                  Projects
                </button>
                {!phone && (
                  <button onClick={() => browse("All chats")}>
                    <History size={18} />
                    All chats
                  </button>
                )}
                <button onClick={() => browse("Archives")}>
                  <Archive size={18} />
                  Archives
                </button>
                {!!pinned.length && (
                  <>
                    <h4>Pinned</h4>
                    {pinned.map((p) => (
                      <button key={p} onClick={() => browse("Projects", p)}>
                        <Folder size={18} />
                        {folder(p)}
                      </button>
                    ))}
                  </>
                )}
                {phone ? (
                  <h4>
                    <button onClick={() => browse("All chats")}>Chats</button>
                  </h4>
                ) : (
                  <h4>Recent</h4>
                )}
                {history.items.map((t) => threadRow(t))}
                {history.cursor && (
                  <button disabled={listing} onClick={() => load(false, history.cursor)}>
                    Show more
                  </button>
                )}
              </div>
              {phone && (
                <div className="drawer-controls">
                  <Icon icon={X} label="Close sidebar" action={() => setDrawer(false)} />
                  {newChat}
                </div>
              )}
              <div className="profile-controls">
                {phone && chatSearch}
                <Popover
                  className="profile"
                  label="Profile and servers"
                  trigger={
                    <>
                      <span aria-hidden="true" className="avatar">
                        {phone ? (
                          <BriefcaseBusiness size={15} fill="currentColor" />
                        ) : (
                          target?.name.slice(0, 2).toUpperCase() || "R"
                        )}
                        {phone && health}
                      </span>
                      <span className="grow">
                        {target?.name || "Roxy"}
                        <small>
                          {!phone && health}
                          {availability}
                        </small>
                      </span>
                    </>
                  }
                >
                  {(close) => (
                    <>
                      <div className="menu-label">Servers</div>
                      {targets.map((t) => (
                        <button
                          key={t.id}
                          onClick={() => {
                            close()
                            switchTo(t.id)
                          }}
                        >
                          <span aria-hidden="true" className="avatar">
                            {t.name.slice(0, 2).toUpperCase()}
                          </span>
                          <span className="grow truncate">{t.name}</span>
                          {t.id === target?.id && (
                            <>
                              {phone && <small>{availability}</small>}
                              <Check size={17} />
                            </>
                          )}
                        </button>
                      ))}
                      <hr />
                      <button
                        onClick={() => {
                          close()
                          setSheet("Settings")
                        }}
                      >
                        <Settings2 size={18} />
                        Settings
                      </button>
                      <Install />
                    </>
                  )}
                </Popover>
              </div>
            </nav>
          </>
        )}
        <main inert={phone && drawer}>
          {phone ? (
            <header className="top">
              <Icon icon={Menu} label="Open sidebar" action={() => setDrawer(true)} />
              <button className="title" onClick={() => setSheet("Settings")}>
                Work
              </button>
              <div className="chat-actions">
                <Icon icon={SquarePen} label="New chat" action={() => open()} />
                <Popover className="more" label="Chat menu" trigger={<Ellipsis size={23} />}>
                  {(close) => (
                    <>
                      <div className="menu-label truncate">{displayTitle || "Roxy"}</div>
                      <button
                        onClick={() => {
                          close()
                          setSearch(!search)
                        }}
                      >
                        <Search size={18} />
                        Find in chat
                      </button>
                      {!empty && (
                        <button
                          onClick={() => {
                            close()
                            toggleFiles()
                          }}
                        >
                          <ListFilter size={18} />
                          Outputs and sources
                        </button>
                      )}
                      {!empty && (
                        <button
                          onClick={() => {
                            close()
                            share()
                          }}
                        >
                          <Upload size={18} />
                          Share chat
                        </button>
                      )}
                      <button
                        disabled={!session?.id || session.archived}
                        onClick={() => {
                          close()
                          toggleAlert()
                        }}
                      >
                        {alert ? <BellRing size={18} /> : <Bell size={18} />}
                        {alert ? "Disable turn alert" : "Notify when finished"}
                      </button>
                      <hr />
                      <button
                        onClick={() => {
                          close()
                          setSheet("Settings")
                        }}
                      >
                        <Settings2 size={18} />
                        Settings
                      </button>
                    </>
                  )}
                </Popover>
              </div>
            </header>
          ) : (
            <header className="top">
              {!drawer && <Icon icon={PanelLeft} label="Open sidebar" action={() => setDrawer(true)} />}
              <button className="title" onClick={() => setSheet("Settings")}>
                <span className="truncate">{empty ? "Roxy" : displayTitle}</span>
                <ChevronDown size={13} />
              </button>
              <div className="grow" />
              <Icon icon={Search} label="Find in chat" action={() => setSearch(!search)} />
              {alertButton}
              {!empty && <Icon icon={Upload} label="Share chat" action={share} />}
              <Icon
                icon={ListFilter}
                active={files && !file}
                label="Outputs and sources"
                action={toggleFiles}
              />
            </header>
          )}
          <div className="content">
            <div className="chat">
              {error && (
                <div className="banner">
                  {error}
                  <Icon icon={X} label="Dismiss" action={() => setError("")} />
                </div>
              )}
              {lost && (
                <div className="banner" role="status">
                  Offline · Reconnecting…
                </div>
              )}
              {empty && !search ? (
                <div className="welcome">
                  {phone && <img src="/icon.svg" alt="Roxy" width="46" height="46" />}
                  <h1>
                    {session?.issue
                      ? "Couldn’t open chat"
                      : lost
                        ? "Write a draft"
                        : session?.connecting || !session
                          ? "Connecting…"
                          : "What can I help with?"}
                  </h1>
                </div>
              ) : (
                <Transcript
                  phone={phone}
                  key={generation}
                  rows={rows}
                  earlier={!!session?.earlier}
                  loading={!!session?.loadingEarlier}
                  search={search}
                  close={() => setSearch(false)}
                />
              )}
              {!session && lost && (
                <footer className="column empty">
                  <div className="composer">
                    <textarea
                      aria-label="Offline draft"
                      placeholder="Draft a message while offline"
                      rows={4}
                      value={offlineDraft}
                      onChange={(e) => setOfflineDraft(e.target.value)}
                    />
                    <small>Kept in this window until you reconnect. Nothing will send automatically.</small>
                  </div>
                </footer>
              )}
              {session && (
                <Composer
                  phone={phone}
                  initialDraft={offlineDraft}
                  key={"draft" + generation}
                  s={session}
                  picker={picker}
                  online={ready}
                  empty={empty && !search}
                />
              )}
            </div>
            {files && !file && !empty && (
              <>
                <div className="scrim" onClick={() => setFiles(false)} />
                <Files
                  rows={rows}
                  attach={() => {
                    if (compact()) setFiles(false)
                    picker.current?.click()
                  }}
                />
              </>
            )}
          </div>
        </main>
        {file && (
          <Suspense
            fallback={
              <div className="opening" role="status">
                Opening…
              </div>
            }
          >
            <Preview key={file.path || file.title} file={file} close={closePreview} />
          </Suspense>
        )}
      </div>
      {sheet && (
        <Dialog title={sheet} close={() => setSheet("")}>
          {sheet === "Servers" ? (
            <>
              {targets.map((t) => (
                <button className="option" key={t.id} onClick={() => switchTo(t.id)}>
                  {t.name}
                  {target?.id === t.id && <Check size={18} />}
                </button>
              ))}
              <hr />
              <button className="option" onClick={() => setSheet("Settings")}>
                <Settings2 size={18} />
                Settings
              </button>
            </>
          ) : sheet === "Settings" ? (
            <>
              <div className="setting-group">
                <div className="option">
                  <BriefcaseBusiness size={19} />
                  <span className="grow">Account</span>
                  <span className="truncate">{session?.account || target?.name}</span>
                </div>
                <button className="option" onClick={() => setSheet("Servers")}>
                  <RefreshCw size={18} />
                  <span className="grow">Switch server</span>
                  <ChevronRight size={17} />
                </button>
              </div>
              <div className="setting-group">
                <label className="option">
                  <Moon size={19} />
                  <span className="grow">Appearance</span>
                  <select value={theme} onChange={(e) => setTheme(e.target.value)}>
                    {["system", "light", "dark"].map((t) => (
                      <option key={t} value={t}>
                        {t[0].toUpperCase() + t.slice(1)}
                      </option>
                    ))}
                  </select>
                </label>
                <label className="option">
                  <PanelsTopLeft size={19} />
                  <span className="grow">Fold completed turn activities</span>
                  <input
                    type="checkbox"
                    checked={fold}
                    onChange={() => {
                      localStorage.fold = String(!fold)
                      setFold(!fold)
                      if (session?.id) call("fold", { fold: !fold }).catch((e) => setError(e.message))
                    }}
                  />
                </label>
                <button className="option" disabled={!session?.id || session.archived} onClick={toggleAlert}>
                  {alert ? <BellRing size={19} /> : <Bell size={19} />}
                  <span className="grow">Notifications</span>
                  {alert ? "On" : "Off"}
                </button>
              </div>
              <div className="setting-group">
                <button
                  className="option"
                  onClick={() => {
                    setSheet("")
                    load()
                    if (session?.id) call("retry").catch((e) => setError(e.message))
                    else open()
                  }}
                >
                  <RefreshCw size={16} />
                  <span className="grow">Reconnect</span>
                </button>
              </div>
              <AppStatus />
              <br />
              <small>
                {version} {diagnostic}
              </small>
            </>
          ) : sheet === "Chat options" && context ? (
            <>
              <p>{context.title}</p>
              {!context.archived && (
                <button className="option" onClick={() => manage("archive")}>
                  <Archive size={17} />
                  Archive
                </button>
              )}
              <button className="option error" onClick={() => setSheet("Delete chat?")}>
                <Trash2 size={17} />
                Delete
              </button>
            </>
          ) : sheet === "Delete chat?" ? (
            <>
              <p>Permanently delete “{context?.title}”?</p>
              <button className="solid" onClick={() => manage("delete")}>
                Delete
              </button>
            </>
          ) : (
            <>
              <input
                autoFocus
                type="search"
                placeholder="Search chats and directories"
                value={q}
                onChange={(e) => setQ(e.target.value)}
              />
              {Array.from(groups, ([dir, items]) => (
                <div key={dir}>
                  <div className="option">
                    <strong className="grow">{dir || "Other"}</strong>
                    {dir && target && !archive && (
                      <>
                        <button
                          onClick={() => {
                            const key = target.id + dir
                            const next = pins.includes(key) ? pins.filter((p) => p !== key) : pins.concat(key)
                            localStorage.pins = JSON.stringify(next)
                            setPins(next)
                          }}
                        >
                          {pinned.includes(dir) ? "Unpin" : "Pin"}
                        </button>
                        <Icon
                          icon={SquarePen}
                          label={"New chat in " + dir}
                          action={() => open({ value: dir })}
                        />
                      </>
                    )}
                  </div>
                  {items.map((t) => threadRow(t, true))}
                </div>
              ))}
              {listing ? (
                <p>Loading…</p>
              ) : page.cursor ? (
                <button className="pill" onClick={() => load(archive, page.cursor)}>
                  Load more
                </button>
              ) : (
                !groups.size && <p>No matching chats</p>
              )}
            </>
          )}
        </Dialog>
      )}
    </Actions.Provider>
  )
}
createRoot(document.getElementById("root")!).render(needsInstallation ? <PhoneInstall /> : <App />)
