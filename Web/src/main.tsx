import { Popover } from "./Popover"
import { Install, needsInstallation, PhoneInstall, useAppUpdate } from "./Install"
import { openSignIn } from "./access"
import {
  useCallback,
  useEffect,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
  useSyncExternalStore,
  lazy,
  Suspense,
} from "react"
import { createRoot } from "react-dom/client"
import {
  Archive,
  BriefcaseBusiness,
  ChevronRight,
  EyeOff,
  House,
  Info,
  Moon,
  PanelsTopLeft,
  Bell,
  BellRing,
  Check,
  Ellipsis,
  Folder,
  FolderOpen,
  GitFork,
  ListFilter,
  ListCollapse,
  Menu,
  MessageCircleQuestionMark,
  PanelLeft,
  Pencil,
  RefreshCw,
  Search,
  Settings2,
  SquarePen,
  Trash2,
  Upload,
  X,
} from "lucide-react"
import { useChat } from "./useChat"
import { useSideChat } from "./useSideChat"
import { Actions } from "./actions"
import { Transcript, useVisibleRows } from "./Transcript"
import { Files } from "./Files"
import { AgentHeader, Agents, agentEvents, useAgent } from "./Agents"
import { Composer } from "./Composer"
import { SessionDialog } from "./SessionSettings"
import { accountLabel, Dialog, Icon, SettingDetails, SettingField } from "./ui"
import { canMessage, rowText, folder, type Row, type FileRef, type Thread } from "./types"
import { useViewport } from "./viewport"
import { useSwipe } from "./useSwipe"
import "./style.css"
import "./mobile.css"

// An older window can outlive its lazy preview bundle during a deployment.
function PreviewUnavailable({ close }: { close: () => void }) {
  return (
    <Dialog title="Preview unavailable" close={close}>
      Roxy couldn’t load the file viewer. Try again after the app updates or reloads.
    </Dialog>
  )
}
const Preview = lazy(() => import("./Preview").catch(() => ({ default: PreviewUnavailable })))
function RenameChat({
  thread,
  rename,
  close,
  ready,
}: {
  thread: Thread
  rename: (thread: Thread, name: string) => Promise<void>
  close: () => void
  ready: boolean
}) {
  const [name, setName] = useState(thread.title)
  const [saving, setSaving] = useState(false)
  const [error, setError] = useState("")
  const value = name.trim()
  const disabled = saving || !ready || !value || value === thread.title
  return (
    <form
      onSubmit={async (e) => {
        e.preventDefault()
        if (disabled) return
        const form = e.currentTarget
        setSaving(true)
        setError("")
        try {
          await rename(thread, value)
          if (form.isConnected) close()
        } catch (e) {
          setError((e as Error).message)
          setSaving(false)
        }
      }}
    >
      <div className="buttons">
        <input
          autoFocus
          aria-label="Chat name"
          className="grow"
          value={name}
          onChange={(e) => setName(e.target.value)}
          onFocus={(e) => e.target.select()}
          disabled={saving}
        />
        <button className="solid" disabled={disabled}>
          {saving ? "Saving…" : "Save"}
        </button>
      </div>
      {error && (
        <p className="error" role="alert">
          {error}
        </p>
      )}
    </form>
  )
}
function App() {
  const {
    targets,
    target,
    hideOtherServers,
    missingServer,
    toggleOtherServers,
    switchTo,
    home,
    available,
    unavailable,
    reloadForUpdate,
    reconnect,
    ready,
    online,
    lost,
    error: mainError,
    setError: setMainError,
    version,
    diagnostic,
    session: mainSession,
    selectedThread,
    selectedTitle,
    rows: mainRows,
    reading: progress,
    generation,
    composer,
    initialDraft,
    creating,
    createChat,
    open,
    call: mainCall,
    alert,
    toggleAlert,
    history,
    archives,
    listing,
    load,
    refreshProjects,
    canRename,
    rename,
    manage,
  } = useChat()
  const { updateReady, appStatus } = useAppUpdate(ready)
  const picker = useRef<HTMLInputElement>(null)
  // Keep the originating view fixed even when the parent reconnects in the background.
  const [btw, setBtw] = useState<{ target: string; thread: string; forkSource: string }>()
  const [btwError, setBtwError] = useState("")
  const side = useSideChat("btw", btw?.target, btw?.thread, btw?.forkSource)
  const failure = side.error || side.state?.issue
  const session = btw ? side.state : mainSession
  const edit = useSyncExternalStore(initialDraft.subscribe, initialDraft.readEdit)
  // Hide the replaced tail only in this view. History and bookmarks remain
  // intact until the server confirms the edit.
  const cut =
    !btw && edit && !edit.reverted && (edit.revision === session?.editRevision || initialDraft.read().busy)
      ? mainRows.findIndex((row) => row.id === edit.key)
      : -1
  const rows = btw ? side.rows || [] : cut >= 0 ? mainRows.slice(0, cut) : mainRows
  const call = btw ? side.call : mainCall
  const error = btw ? btwError : mainError
  const setError = btw ? setBtwError : setMainError
  const waitingForSession = !btw && !lost && !missingServer && (!session ? !mainError : !!session.connecting)
  const opening = waitingForSession || (!btw && !!progress?.restoring)
  const connected = btw ? !!session?.id && !failure : ready && !opening
  const [copyText, setCopyText] = useState<string>()
  const [drawerOverride, setDrawer] = useState<boolean>()
  const [filesOverride, setFiles] = useState<boolean>()
  const [search, setSearch] = useState(false),
    [q, setQ] = useState("")
  const [sheet, setSheet] = useState(""),
    [context, setContext] = useState<Thread>(),
    [preview, setPreview] = useState<{ file: FileRef; owner: string; selection: number }>()
  const [foldActions, setFoldActions] = useState(localStorage.foldActions !== "false")
  const [fold, setFold] = useState(localStorage.fold === "true")
  const [theme, setTheme] = useState(localStorage.theme || "system")
  const layout = useViewport(theme)
  const phone = layout === "compact"
  const [agentID, selectAgent] = useState<string>()
  const agent = session?.agents?.find((a) => a.id === agentID)
  const child = useAgent(target?.id, agent?.hasThread ? agent.id : undefined)
  const usingChild = !!agent && !!child.rows?.length
  const displayed = useVisibleRows(
    usingChild ? child.rows! : agent ? agentEvents(rows, agent.id) : rows,
    foldActions,
  )
  const reading = agent ? child.state : session
  // A reconnect can remove the selected child. Never render its file against another conversation's Actions.
  const previewOwner = JSON.stringify([target?.id, generation, session?.id, agent?.id, usingChild])
  const file = preview?.owner === previewOwner ? preview.file : undefined
  useLayoutEffect(() => {
    if (preview && !file) setPreview(undefined)
  }, [preview, file])
  const drawer = drawerOverride ?? (!phone && (!file || layout === "wide"))
  const files = filesOverride ?? layout === "wide"
  const navList = useRef<HTMLDivElement>(null)
  function goHome() {
    switchTo()
    navList.current?.scrollTo(0, 0)
    if (phone) closeSidebar()
  }
  const openSidebar = () => setDrawer(true)
  const closeSidebar = () => setDrawer(false)
  useLayoutEffect(() => {
    setDrawer(undefined)
    setFiles(undefined)
  }, [phone])
  const [pins, setPins] = useState<string[]>(() => JSON.parse(localStorage.pins || "[]"))

  function showChat() {
    setBtw(undefined)
    setBtwError("")
    selectAgent(undefined)
    setCopyText(undefined)
    setSheet("")
    setPreview(undefined)
    setSearch(false)
    if (phone) {
      closeSidebar()
      setFiles(false)
    }
  }
  useLayoutEffect(showChat, [generation])
  const closePreview = useCallback(() => {
    setPreview(undefined)
    if (phone) setFiles(false)
  }, [phone])
  const copy = useCallback(async (text: string) => {
    try {
      await navigator.clipboard.writeText(text)
      return true
    } catch {
      // Clipboard access may be denied, or unavailable on an HTTP LAN.
      setCopyText(text)
      return false
    }
  }, [])
  const share = useCallback(
    async (text: string, title?: string) => {
      if (navigator.share) {
        try {
          await navigator.share({ title, text })
          return
        } catch (e) {
          if (e instanceof DOMException && e.name === "AbortError") return
        }
      }
      await copy(text)
    },
    [copy],
  )
  const revision =
    !btw &&
    !agent &&
    !creating &&
    !edit &&
    connected &&
    session?.connected &&
    session.idle &&
    !session.readOnly &&
    !session.archived &&
    !session.pending &&
    session.editRevision
  // Unlike a blocking request, a question attached to a reply sends a chat message.
  const view = usingChild || btw ? 0 : generation
  const canFollowUp =
    !!session && !session.archived && !session.pending && !creating && (!!btw || !edit) && canMessage(session)
  const actions = useMemo(
    () => ({
      call: usingChild ? child.call : call,
      edit: revision
        ? (row: Row) => {
            setSearch(false)
            initialDraft.beginEdit(row, revision)
          }
        : undefined,
      copy,
      share,
      // Each selection needs fresh content and script approval, even at the same path.
      preview: (file: FileRef) =>
        setPreview((previous) => ({ file, owner: previewOwner, selection: (previous?.selection ?? 0) + 1 })),
      error: setError,
      view,
      canFollowUp,
      locked: !!agent || !connected || !session?.connected || session.readOnly,
    }),
    [
      call,
      child.call,
      view,
      canFollowUp,
      usingChild,
      revision,
      initialDraft,
      !!agent,
      copy,
      share,
      previewOwner,
      setError,
      connected,
      session?.connected,
      session?.readOnly,
    ],
  )
  useEffect(() => {
    function keys(event: KeyboardEvent) {
      if ((event.metaKey || event.ctrlKey) && event.key === "k") {
        event.preventDefault()
        setSheet("Search chats")
        setProjectServer(undefined)
        setQ("")
      }
      if (event.key === "Escape" && !document.querySelector("dialog[open],.popup,.preview")) {
        setSearch(false)
        if (phone) {
          closeSidebar()
          setFiles(false)
        }
      }
    }
    window.addEventListener("keydown", keys)
    return () => window.removeEventListener("keydown", keys)
  }, [phone])
  function onTarget(t: Thread) {
    return !t.source || t.source.id === target?.id
  }
  function selectThread(t: Thread) {
    if (
      onTarget(t) &&
      ((opening && selectedThread === t.id) ||
        (mainSession?.id === t.id && mainSession.connected && mainSession.archived === !!t.archived))
    )
      showChat()
    else open({ thread: t.id, title: t.title, archived: t.archived }, t.source)
  }
  function threadRow(t: Thread, detail = false) {
    return (
      <div
        key={JSON.stringify([t.source?.id, t.id])}
        className={
          "nav-row thread " + (onTarget(t) && (session?.id ?? selectedThread) === t.id ? "selected" : "")
        }
      >
        <button
          onClick={() => selectThread(t)}
          title={[t.title, t.source?.name, t.directory].filter(Boolean).join(" · ")}
        >
          {t.status === "running" && <i className="dot online" />}
          <span className="truncate">
            {t.title}
            {(detail || t.source) && (
              <small>
                {[
                  t.source?.name,
                  detail && t.directory,
                  detail && new Date(t.time * 1000).toLocaleDateString(),
                ]
                  .filter(Boolean)
                  .join(" · ")}
              </small>
            )}
          </span>
        </button>
        <Icon
          icon={Ellipsis}
          label={"Options for " + t.title + (t.source ? " on " + t.source.name : "")}
          action={() => {
            setContext(t)
            setSheet("Chat options")
          }}
        />
      </div>
    )
  }
  const projectKey = useCallback(
    (t: Thread) => (t.source?.id ?? target?.id ?? "") + (t.directory || ""),
    [target?.id],
  )
  const pinned = useMemo(() => {
    const projects = new Map(history.items.map((t) => [projectKey(t), t]))
    return [...projects].filter(([key, t]) => t.directory && pins.includes(key))
  }, [history.items, projectKey, pins])
  const [projectServer, setProjectServer] = useState<string>()
  function browse(name: string, query = "", server?: string) {
    setProjectServer(server)
    setQ(query)
    setSheet(name)
    if (name === "Archives") load(true)
    // A directory change from another Codex client may have no list event.
    if (name === "Projects") refreshProjects()
  }
  const archive = sheet === "Archives"
  const page = archive ? archives : history
  const groups = useMemo(() => {
    const query = q.toLowerCase()
    return Map.groupBy(
      page.items.filter(
        (t) =>
          (!projectServer || projectServer === t.source?.id) &&
          (!query || [t.title, t.directory, t.source?.name].join(" ").toLowerCase().includes(query)),
      ),
      projectKey,
    )
  }, [page.items, q, projectKey, projectServer])
  const empty =
    cut < 0 &&
    !(selectedThread && opening) &&
    !session?.readOnly &&
    !session?.earlier &&
    !session?.turn &&
    rows.every(({ message, role }) => !role && message.kind === "unsupported")
  const displayTitle = btw
    ? "BTW"
    : session?.title === "New Session"
      ? history.items.find((t) => onTarget(t) && t.id === session.id)?.title || session.title
      : (session?.title ?? selectedTitle)
  const chatTitle = empty && !btw ? undefined : displayTitle
  useEffect(() => {
    document.title = chatTitle ? `Roxy - ${chatTitle}` : "Roxy"
  }, [chatTitle])
  const canCreate =
    !edit && !btw && !!target && !!session?.id && !session.archived && !actions.locked && !creating
  const canFork = canCreate && !empty && session.features.includes("fork")
  const forkSource = canFork && session?.forkSource
  function openBtw() {
    if (!forkSource || !session?.id || !target) return
    setPreview(undefined)
    setSearch(false)
    setBtwError("")
    setBtw({ target: target.id, thread: session.id, forkSource })
  }
  function welcome() {
    if (btw) return failure ? "BTW unavailable" : session?.connected ? "Ask a side question" : "Opening BTW…"
    if (missingServer) return "Server unavailable"
    if (session?.issue) return "Couldn’t open chat"
    if (lost) return "Write a draft"
    return "What can I help with?"
  }
  function shareChat() {
    const text = displayed
      .filter((r) => r.role === "user" || r.final)
      .map((r) => rowText(r))
      .join("\n\n")
    return share(text, agent?.name || session?.title)
  }
  function toggleFiles() {
    setPreview(undefined)
    setFiles(!!file || !files)
  }
  const filesOpen = files && !file && !empty
  const swipe = useSwipe(
    phone && !file && !sheet && {
      left: drawer ? closeSidebar : empty ? undefined : () => setFiles(true),
      right: filesOpen ? () => setFiles(false) : openSidebar,
    },
  )
  const extraActions = [
    { icon: MessageCircleQuestionMark, label: "BTW", action: openBtw, disabled: !forkSource },
    { icon: ListFilter, label: "Outputs and sources", action: toggleFiles, active: filesOpen, hidden: empty },
    {
      icon: alert ? BellRing : Bell,
      label: alert ? "Disable turn alert" : "Notify when finished",
      action: toggleAlert,
      disabled: opening || !session?.id || session.archived,
      hidden: !!agent || !!btw,
    },
    { icon: Upload, label: "Share chat", action: shareChat, disabled: opening, hidden: empty },
    {
      icon: Settings2,
      label: "Session settings",
      action: () => setSheet("Session settings"),
      disabled: !session || !connected || !!agent,
    },
  ].filter(({ hidden }) => !hidden)
  const functionButtons = (
    <div className="chat-actions" role="group" aria-label="Chat actions">
      <Icon
        icon={SquarePen}
        label="New chat with current settings"
        action={() => createChat("fresh")}
        disabled={!canCreate || session.pending || !session.features.includes("fresh")}
      />
      <Icon icon={GitFork} label="Fork" action={() => createChat("fork")} disabled={!canFork} />
      <Icon icon={Search} label="Find in chat" action={() => setSearch(!search)} active={search} />
      <div className="inline-actions">
        {extraActions.map((tool) => (
          <Icon key={tool.label} {...tool} />
        ))}
      </div>
      <Popover className="more" label="Chat menu" trigger={<Ellipsis size={23} />}>
        {(close) => (
          <>
            <div className="menu-label truncate">{displayTitle || "Roxy"}</div>
            {extraActions.map(({ icon: Glyph, label, disabled, active, action }) => (
              <button
                key={label}
                disabled={disabled}
                aria-pressed={active}
                onClick={() => {
                  close()
                  action()
                }}
              >
                <Glyph size={18} />
                {label}
                {active && <Check size={16} />}
              </button>
            ))}
          </>
        )}
      </Popover>
    </div>
  )
  const connecting =
    missingServer ? "Server unavailable" : lost === "sign-in" ? "Sign in required" : "Connecting"
  const availability = !ready ? connecting : online === false ? "Offline" : online ? "Online" : "Checking…"
  const health = (
    <i className={"dot " + (!ready ? "" : online === true ? "online" : online === false ? "offline" : "")} />
  )
  function settingsButton(close?: () => void) {
    return (
      <button
        className="option"
        onClick={() => {
          close?.()
          setSheet("Settings")
        }}
      >
        <Settings2 size={18} /> Settings
      </button>
    )
  }
  const homeStatus =
    missingServer ? "Server unavailable" : available.length + " of " + targets.length + " online"
  function serverOptions(close?: () => void, creating = false) {
    return (
      <>
        {!creating && (
          <button
            className="option"
            onClick={() => {
              close?.()
              setSheet("")
              goHome()
            }}
          >
            <span aria-hidden="true" className="avatar">
              <House size={16} />
            </span>
            <span className="grow truncate">Home</span>
            {home && (
              <>
                <small>{homeStatus}</small>
                <Check size={17} />
              </>
            )}
          </button>
        )}
        {targets.map((t) => {
          const active = available.some((a) => a.id === t.id)
          const failed = unavailable.some((a) => a.id === t.id)
          return (
            <button
              className="option"
              key={t.id}
              disabled={creating && !active}
              onClick={() => {
                close?.()
                setSheet("")
                if (creating) open({}, t)
                else switchTo(t)
              }}
            >
              <span aria-hidden="true" className="avatar">
                {t.name.slice(0, 2).toUpperCase()}
              </span>
              <span className="grow truncate">{t.name}</span>
              {home && !active && <small>{failed ? "Offline" : "Checking…"}</small>}
              {!home && t.id === target?.id && (
                <>
                  {phone && close && <small>{availability}</small>}
                  <Check size={17} />
                </>
              )}
            </button>
          )
        })}
      </>
    )
  }
  const newChat = (
    <button
      className="new-chat"
      aria-label="New chat"
      disabled={missingServer}
      onClick={() => (home ? setSheet("New chat on") : open())}
    >
      <SquarePen size={21} />
      <span className="truncate">New chat</span>
    </button>
  )
  const chatSearch = <Icon icon={Search} label="Search chats" action={() => browse("Search chats")} />
  return (
    <Actions.Provider value={actions}>
      <div className="app" {...swipe}>
        {(phone || drawer) && (
          <>
            {drawer && <div className="scrim" onClick={closeSidebar} />}
            <nav hidden={!drawer} inert={!drawer}>
              {!phone && (
                <header>
                  <button className="brand" aria-label="Roxy Home" onClick={goHome}>
                    <img src="/icon.svg" alt="" width="25" height="25" /> Roxy
                  </button>
                  <div className="grow" />
                  {chatSearch}
                  <Icon icon={PanelLeft} label="Close sidebar" action={closeSidebar} />
                </header>
              )}
              <div ref={navList} className="nav-list" data-home={home || undefined}>
                {phone ? (
                  <button onClick={goHome}>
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
                <button onClick={() => browse("Archives")}>
                  <Archive size={18} />
                  Archives
                </button>
                {!!pinned.length && (
                  <>
                    <h4>Pinned</h4>
                    {pinned.map(([key, { directory, source }]) => {
                      const project = (
                        <button key={key} onClick={() => browse("Projects", directory, source?.id)}>
                          <Folder size={18} />
                          <span className="truncate">
                            {source && source.name + " · "}
                            {folder(directory)}
                          </span>
                        </button>
                      )
                      return phone ? (
                        project
                      ) : (
                        <div key={key} className="nav-row">
                          {project}
                          <Icon
                            icon={SquarePen}
                            label={"New chat in " + directory + (source ? " on " + source.name : "")}
                            action={() => open({ value: directory }, source)}
                          />
                        </div>
                      )
                    })}
                  </>
                )}
                <h4>{phone ? "Chats" : "Recent"}</h4>
                {history.items.map((t) => threadRow(t))}
                {history.cursor && (
                  <button disabled={listing} onClick={() => load(false, history.cursor)}>
                    Show more
                  </button>
                )}
              </div>
              <div className="nav-actions">
                {phone && (
                  <div className="drawer-controls">
                    <Icon icon={X} label="Close sidebar" action={closeSidebar} />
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
                          {home ? (
                            <House size={16} />
                          ) : phone ? (
                            <BriefcaseBusiness size={15} fill="currentColor" />
                          ) : (
                            target?.name.slice(0, 2).toUpperCase() || "R"
                          )}
                          {phone && !home && health}
                        </span>
                        <span className="grow">
                          {home ? "Home" : target?.name || "Roxy"}
                          <small>
                            {!phone && !home && health}
                            {home ? homeStatus : availability}
                          </small>
                        </span>
                      </>
                    }
                  >
                    {(close) => (
                      <>
                        <div className="menu-label">Servers</div>
                        {serverOptions(close)}
                        <hr />
                        {settingsButton(close)}
                        <Install />
                      </>
                    )}
                  </Popover>
                </div>
              </div>
            </nav>
          </>
        )}
        <main inert={phone && drawer}>
          <header className="top" inert={phone && filesOpen}>
            <div className="chat-toolbar">
              {(phone || !drawer) && (
                <Icon icon={phone ? Menu : PanelLeft} label="Open sidebar" action={openSidebar} />
              )}
              {functionButtons}
            </div>
            <div className={empty && !home ? "title" : "title titled"}>
              <span className="truncate">
                {home && target ? target.name + (chatTitle ? " · " + chatTitle : "") : chatTitle || "Roxy"}
              </span>
            </div>
          </header>
          <div className="content">
            <div
              className="chat"
              inert={(phone && filesOpen) || creating === "fresh"}
              data-observing={agent ? true : undefined}
            >
              {btw && (
                <div className="banner" role="status">
                  <span>Temporary chat</span>
                  <button onClick={showChat}>← Original chat</button>
                </div>
              )}
              {agent && (
                <AgentHeader
                  agent={agent}
                  child={child}
                  back={() => {
                    setPreview(undefined)
                    selectAgent(undefined)
                  }}
                />
              )}
              {error && (
                <div className="banner">
                  {error}
                  <Icon icon={X} label="Dismiss" action={() => setError("")} />
                </div>
              )}
              {btw && failure && (
                <div className="banner" role="alert">
                  {failure}
                </div>
              )}
              {!btw && lost && (
                <div className="banner" role="status">
                  {lost === "sign-in" ? (
                    <>
                      <span className="grow">Sign in to reconnect</span>
                      <button onClick={reconnect}>Retry</button>
                      <button className="solid" onClick={openSignIn}>
                        Sign in
                      </button>
                    </>
                  ) : (
                    "Offline · Reconnecting…"
                  )}
                </div>
              )}
              {empty && !search ? (
                <div className="welcome">
                  {phone && <img src="/icon.svg" alt="Roxy" width="46" height="46" />}
                  <h1>{welcome()}</h1>
                  {missingServer && !error && <p>Turn off Hide other servers in Settings to switch servers.</p>}
                </div>
              ) : (
                <Transcript
                  foldActions={foldActions}
                  actionSession={usingChild ? child.state : session}
                  view={view}
                  phone={phone}
                  key={agent?.id || (btw ? "btw" : cut >= 0 ? "edit-" + generation : generation)}
                  rows={displayed}
                  progress={btw || agent || cut >= 0 ? undefined : progress}
                  earlier={!opening && !!reading?.earlier}
                  loading={!opening && !!reading?.loadingEarlier}
                  search={search}
                  close={() => setSearch(false)}
                />
              )}
              <Composer
                ref={composer}
                hidden={!!btw}
                initialDraft={initialDraft}
                phone={phone}
                key={"draft" + generation}
                s={mainSession}
                reading={progress}
                picker={picker}
                connecting={waitingForSession || creating === "fresh"}
                online={ready}
                offline={!!lost}
                update={
                  updateReady &&
                  !creating &&
                  !btw &&
                  !agent &&
                  !file &&
                  !sheet &&
                  !search &&
                  !copyText &&
                  !(phone && (drawer || files))
                    ? reloadForUpdate
                    : undefined
                }
                empty={empty && !search}
              />
              {btw && (
                <Composer
                  autoFocus
                  phone={phone}
                  s={failure ? undefined : session}
                  picker={picker}
                  online={connected}
                  offline={!!failure}
                  empty={empty && !search}
                />
              )}
            </div>
            {filesOpen && (
              <>
                <div className="scrim" onClick={() => setFiles(false)} />
                <div className="chat-side">
                  <Files
                    rows={opening ? [] : displayed}
                    close={() => setFiles(false)}
                    attach={
                      agent || opening
                        ? undefined
                        : () => {
                            if (phone) setFiles(false)
                            picker.current?.click()
                          }
                    }
                  />
                  {session && (
                    <Agents
                      session={session}
                      selected={agent?.id}
                      select={(id) => {
                        selectAgent(id)
                        if (phone) setFiles(false)
                      }}
                    />
                  )}
                </div>
              </>
            )}
          </div>
        </main>
        {file && (
          <Suspense
            fallback={
              <aside className="preview" aria-label="File preview">
                <header>
                  <span className="grow truncate">{file.title}</span>
                  <Icon icon={X} label="Close" action={closePreview} />
                </header>
                <div className="preview-body" role="status">
                  Opening…
                </div>
              </aside>
            }
          >
            <Preview key={preview?.selection} file={file} close={closePreview} />
          </Suspense>
        )}
      </div>
      {copyText !== undefined && (
        <Dialog title="Copy text" close={() => setCopyText(undefined)}>
          <p>Copy the selected text using your device’s Copy command.</p>
          <textarea
            aria-label="Text to copy"
            rows={8}
            readOnly
            value={copyText}
            onFocus={(event) => event.currentTarget.select()}
            ref={(el) => {
              el?.select()
            }}
          />
        </Dialog>
      )}
      {sheet === "Session settings" ? (
        session && <SessionDialog s={session} section="overview" setSection={() => setSheet("")} />
      ) : sheet ? (
        <Dialog
          className={
            ["Settings", "App information", "Servers", "New chat on"].includes(sheet)
              ? "grouped-sheet"
              : undefined
          }
          title={sheet}
          actions={
            sheet === "Settings" && (
              <Icon icon={Info} label="App information" action={() => setSheet("App information")} />
            )
          }
          close={() => setSheet("")}
        >
          {sheet === "New chat on" ? (
            <div className="setting-group">{serverOptions(undefined, true)}</div>
          ) : sheet === "Servers" ? (
            <>
              <div className="setting-group">{serverOptions()}</div>
              <div className="setting-group">{settingsButton()}</div>
            </>
          ) : sheet === "App information" ? (
            <>
              <SettingDetails
                items={{
                  Server: target && `${target.name} · ${availability}`,
                  Version: version,
                  Account: accountLabel(session),
                  Provider: session?.provider,
                }}
              />
              {diagnostic && <p>{diagnostic}</p>}
              <div className="setting-group">{settingsButton()}</div>
            </>
          ) : sheet === "Settings" ? (
            <>
              <div className="setting-group">
                <button className="option" onClick={() => setSheet("App information")}>
                  <BriefcaseBusiness size={19} />
                  <span className="grow">
                    Account<small>{accountLabel(session)}</small>
                  </span>
                  <ChevronRight size={17} />
                </button>
                <button className="option" onClick={() => setSheet("Servers")}>
                  <RefreshCw size={18} />
                  <span className="grow">Switch server</span>
                  <ChevronRight size={17} />
                </button>
                <label className="option">
                  <EyeOff size={20} />
                  <span className="grow">
                    Hide other servers
                    <small>
                      {target
                        ? `Only connect to ${target.name}`
                        : missingServer
                          ? "Server unavailable"
                          : "Waiting for a server"}
                    </small>
                  </span>
                  <input
                    type="checkbox"
                    role="switch"
                    aria-label="Hide other servers"
                    disabled={!target && !hideOtherServers}
                    checked={hideOtherServers}
                    onChange={toggleOtherServers}
                  />
                </label>
              </div>
              <div className="setting-group">
                <SettingField icon={Moon} label="Appearance">
                  <select value={theme} onChange={(e) => setTheme(e.target.value)}>
                    {["system", "light", "dark"].map((t) => (
                      <option key={t} value={t}>
                        {t[0].toUpperCase() + t.slice(1)}
                      </option>
                    ))}
                  </select>
                </SettingField>
                <SettingField icon={ListCollapse} label="Fold actions between messages">
                  <input
                    type="checkbox"
                    role="switch"
                    checked={foldActions}
                    onChange={() => {
                      localStorage.foldActions = String(!foldActions)
                      setFoldActions(!foldActions)
                    }}
                  />
                </SettingField>
                <SettingField icon={PanelsTopLeft} label="Fold completed turn activities">
                  <input
                    type="checkbox"
                    role="switch"
                    checked={fold}
                    onChange={() => {
                      localStorage.fold = String(!fold)
                      setFold(!fold)
                      if (session?.id) call("fold", { fold: !fold }).catch((e) => setError(e.message))
                    }}
                  />
                </SettingField>
                <button
                  className="option"
                  disabled={!!btw || !session?.id || session.archived}
                  onClick={toggleAlert}
                >
                  {alert ? <BellRing size={19} /> : <Bell size={19} />}
                  <span className="grow">
                    Notifications<small>When this chat finishes a turn</small>
                  </span>
                  <span>{alert ? "On" : "Off"}</span>
                </button>
              </div>
              <div className="setting-group">
                <button
                  className="option"
                  disabled={!!btw}
                  onClick={() => {
                    setSheet("")
                    reconnect()
                  }}
                >
                  <RefreshCw size={16} />
                  <span className="grow">
                    Reconnect
                    <small>
                      {target && target.name + " · "}
                      {availability}
                    </small>
                  </span>
                </button>
              </div>
              {appStatus}
            </>
          ) : sheet === "Chat options" && context ? (
            <>
              <p>
                {context.source && context.source.name + " · "}
                {context.title}
              </p>
              {!context.archived && (context.canRename ?? canRename) && (
                <button className="option" disabled={!ready} onClick={() => setSheet("Rename chat")}>
                  <Pencil size={17} />
                  Rename
                </button>
              )}
              {!context.archived && (
                <button
                  className="option"
                  onClick={() => {
                    manage("archive", context)
                    setSheet("")
                  }}
                >
                  <Archive size={17} />
                  Archive
                </button>
              )}
              <button className="option error" onClick={() => setSheet("Delete chat?")}>
                <Trash2 size={17} />
                Delete
              </button>
            </>
          ) : sheet === "Rename chat" && context ? (
            <RenameChat thread={context} rename={rename} close={() => setSheet("")} ready={ready} />
          ) : sheet === "Delete chat?" ? (
            <>
              <p>
                Permanently delete “{context?.title}”{context?.source && " on " + context.source.name}?
              </p>
              <button
                className="solid"
                onClick={() => {
                  if (context) manage("delete", context)
                  setSheet("")
                }}
              >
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
                onChange={(e) => {
                  setQ(e.target.value)
                  setProjectServer(undefined)
                }}
              />
              {Array.from(groups, ([key, items]) => {
                const { directory: dir, source } = items[0]
                return (
                  <div key={key}>
                    <div className="option">
                      <strong className="grow">
                        {source && source.name + " · "}
                        {dir || "Other"}
                      </strong>
                      {dir && target && !archive && (
                        <>
                          <button
                            onClick={() => {
                              const next = pins.includes(key)
                                ? pins.filter((p) => p !== key)
                                : pins.concat(key)
                              localStorage.pins = JSON.stringify(next)
                              setPins(next)
                            }}
                          >
                            {pins.includes(key) ? "Unpin" : "Pin"}
                          </button>
                          <Icon
                            icon={SquarePen}
                            label={"New chat in " + dir}
                            action={() => open({ value: dir }, source)}
                          />
                        </>
                      )}
                    </div>
                    {items.map((t) => threadRow(t, true))}
                  </div>
                )
              })}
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
      ) : null}
    </Actions.Provider>
  )
}
createRoot(document.getElementById("root")!).render(needsInstallation ? <PhoneInstall /> : <App />)
