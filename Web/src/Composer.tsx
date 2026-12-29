import {
  useState,
  useRef,
  useContext,
  useEffect,
  useImperativeHandle,
  useLayoutEffect,
  useSyncExternalStore,
  type RefObject,
} from "react"
import {
  ArrowUp,
  Plus,
  Square,
  Trash2,
  X,
  ChevronsUpDown,
  LaptopMinimal,
  Folder,
  FileIcon,
  UsersRound,
} from "lucide-react"
import { folder, isRunningAgent, type Session } from "./types"
import { Dialog, Icon, Placeholder, Timer } from "./ui"
import { Working, WorkingIcon } from "./ActivityProgress"
import { Actions } from "./actions"
import { SessionDialog, SessionTools } from "./SessionSettings"
import type { Reading } from "./readingCache"
import { Draft, type Attachment } from "./drafts"

const byteLimit = 6 * 1024 * 1024
const tooLarge = "Attach up to 6 MiB in total"

async function encodeImage(file: File) {
  const img = await createImageBitmap(file)
  try {
    const scale = Math.min(1, 2000 / Math.max(img.width, img.height))
    const canvas = document.createElement("canvas")
    canvas.width = img.width * scale
    canvas.height = img.height * scale
    const ctx = canvas.getContext("2d")!
    ctx.fillStyle = "white"
    ctx.fillRect(0, 0, canvas.width, canvas.height)
    ctx.drawImage(img, 0, 0, canvas.width, canvas.height)
    for (const quality of [0.9, 0.75, 0.5]) {
      const data = canvas.toDataURL("image/jpeg", quality).split(",")[1]
      if (data && data.length <= 2796200) return data
    }
    throw Error("Image too large")
  } finally {
    img.close()
  }
}

async function prepare(file: File): Promise<Attachment> {
  const name = file.name
  if (file.type.startsWith("image/") && file.type !== "image/svg+xml") {
    // An unsupported image format can still be sent as the original file.
    const data = await encodeImage(file).catch(() => undefined)
    if (data) return { image: true, name, data, size: atob(data).length }
  }
  if (file.size > byteLimit) throw Error(tooLarge)
  return new Promise((resolve, reject) => {
    const reader = new FileReader()
    reader.onerror = () => reject(Error("Couldn’t read that file"))
    reader.onload = () => {
      const url = reader.result as string
      resolve({ image: false, name, data: url.slice(url.lastIndexOf(",") + 1), size: file.size })
    }
    reader.readAsDataURL(file)
  })
}

function DiscardDraft({ store, busy }: { store: Draft; busy: boolean }) {
  const [confirm, setConfirm] = useState(false)
  return (
    <div className="tools">
      <Icon icon={Trash2} label="Discard draft" disabled={busy} action={() => setConfirm(true)} />
      {confirm && (
        <Dialog title="Discard draft?" close={() => setConfirm(false)}>
          <p>This removes the unsent text and attachments for this chat from this window.</p>
          <button
            className="solid"
            disabled={busy}
            onClick={() => store.update({ draft: "", attachments: [] })}
          >
            Discard
          </button>
        </Dialog>
      )}
    </div>
  )
}

export function Composer({
  ref,
  initialDraft,
  reading,
  autoFocus,
  hidden,
  phone,
  s,
  picker,
  empty,
  online,
  connecting,
  offline,
  update,
}: {
  ref?: RefObject<Draft | null>
  initialDraft?: Draft
  reading?: Reading
  autoFocus?: boolean
  hidden?: boolean
  update?: () => void
  phone: boolean
  offline: boolean
  s?: Session
  picker: RefObject<HTMLInputElement | null>
  empty: boolean
  online: boolean
  connecting?: boolean
}) {
  const { call, error } = useContext(Actions)
  const [section, setSection] = useState("")
  const [store] = useState(() => initialDraft ?? new Draft())
  const { draft, attachments, busy } = useSyncExternalStore(store.subscribe, store.read)
  const [show, setShow] = useState(true)
  useImperativeHandle(ref, () => store, [store])
  const input = useRef<HTMLTextAreaElement>(null)
  const edit = store.readEdit()
  const stale = edit && !busy && !edit.reverted && s?.connected && s.editRevision !== edit.revision
  useLayoutEffect(() => {
    if (edit && !hidden) input.current?.focus()
  }, [edit, hidden])
  const commands =
    !edit && s && show && draft.startsWith("/") && !/\s/.test(draft) && !attachments.length
      ? s.commands.filter((c) => c.name.startsWith(draft.toLowerCase()) && (!s.turn || c.name === "/stop"))
      : []
  const hasDraft = !!draft.trim() || attachments.length > 0
  useEffect(() => {
    if (
      update &&
      !edit &&
      s?.connected &&
      !s.turn &&
      !s.pending &&
      !busy &&
      !section &&
      !draft &&
      !attachments.length
    )
      update()
  }, [update, edit, s, busy, section, draft, attachments])
  const stop = !edit && !!s?.turn && !hasDraft
  const enabled =
    online &&
    !connecting &&
    s?.connected &&
    !s.pending &&
    (!edit || (!stale && s.idle && !s.turn && !s.readOnly && !s.loadingEarlier)) &&
    !busy &&
    (stop ? s.canStop : hasDraft && (s.idle || (!!s.turn && s.features.includes("steer"))))
  async function attach(files: File[]) {
    if (!files.length || busy || !s?.features.includes("attachments")) return
    if (attachments.length + files.length > 3) return error("Attach up to three files")
    store.update({ busy: true })
    try {
      const next = attachments.concat(await Promise.all(files.map(prepare)))
      if (next.reduce((size, file) => size + file.size, 0) > byteLimit) return error(tooLarge)
      store.update({ attachments: next })
    } catch (e) {
      error((e as Error).message)
    } finally {
      store.update({ busy: false })
    }
  }
  async function submit() {
    if (!enabled || !s || store.read().busy) return
    store.update({ busy: true })
    try {
      if (stop) await call("stop", { key: s.turn })
      else {
        if (phone) input.current?.blur()
        const images = attachments.filter((f) => f.image).map((f) => f.data)
        const files = attachments.filter((f) => !f.image && !f.path).map(({ name, data }) => ({ name, data }))
        if (files.length && !s.features.includes("files")) return error("This server only supports images")
        if (edit && !edit.reverted) {
          const result = await call("edit", {
            key: edit.key,
            revision: edit.revision,
            value: draft,
            images,
            files,
            keys: attachments.flatMap((file) => (file.path ? [file.path] : [])),
          })
          if (result.accepted) store.finishEdit()
          else if (result.rolledBack) store.retryAfterRevert()
          return
        }
        const result = await call(edit ? "retryEdit" : "send", { value: draft, images, files })
        if (result.section) setSection(result.section)
        if (result.section || result.accepted) {
          if (edit) return store.finishEdit()
          const current = store.read().draft
          store.update({ draft: current === draft ? "" : current, attachments: [] })
        }
      }
    } catch (e) {
      error((e as Error).message)
    } finally {
      store.update({ busy: false })
    }
  }
  const workspace = s && !connecting ? (
    <button
      className="workspace"
      onClick={() => setSection("workspace")}
      title={s.directory}
      aria-label={"Working directory · " + (s.directory || "Default")}
    >
      {phone ? <LaptopMinimal size={19} /> : <Folder size={15} />}
      <span className="truncate">{s.directory ? folder(s.directory) : "Default environment"}</span>
      {phone && <ChevronsUpDown size={14} />}
    </button>
  ) : (
    connecting && <Placeholder className="workspace" />
  )
  const agentCount = s?.agents?.filter(isRunningAgent).length ?? 0
  const work = connecting || s?.turn || s?.pending ? (
    <div className="work" role={connecting ? "status" : undefined}>
      <Working>{connecting ? "Connecting…" : s?.turn ? "Working" : "Starting"}</Working>
      {!connecting && <Timer start={s?.start} />}
      {!connecting && agentCount > 0 && (
        <div
          className="agent-count"
          role="img"
          aria-label={agentCount + (agentCount === 1 ? " active subagent" : " active subagents")}
        >
          <UsersRound size={15} />
          {agentCount}
        </div>
      )}
    </div>
  ) : (
    !phone && empty && s && !s.readOnly && <Placeholder className="work" />
  )
  if (hidden) return null
  // The read-only footer can include a wrapped notice or just a single
  // button. Restore its space without caching the notice or any permissions.
  if (connecting && reading?.readOnlyHeight)
    return (
      <footer className="column" style={{ height: reading.readOnlyHeight }}>
        <div className="pill pending-read-only" role="status">
          <Working>Connecting…</Working>
        </div>
      </footer>
    )
  return (
    <footer
      ref={(node) => {
        if (reading && s?.readOnly && !connecting)
          reading.measureReadOnly = node ? () => node.getBoundingClientRect().height : undefined
      }}
      data-read-only={s?.readOnly || undefined}
      className={"column " + (empty ? "empty" : "")}
      onMouseDown={(event) => {
        // Dismissing the keyboard on press can move a control before the tap completes.
        const button = (event.target as Element).closest("button")
        if (phone && button && document.activeElement === input.current) event.preventDefault()
      }}
    >
      {s?.issue && (
        <div className="issue">
          {s.issue} {s.readOnly && "Following saved history."}{" "}
          <button onClick={() => call("retry").catch((e) => error(e.message))}>Retry</button>
        </div>
      )}
      {s?.refreshFailed && <small>Couldn’t refresh saved messages. Retrying…</small>}
      {s?.notice && <div className="issue">{s.notice}</div>}
      {edit && (
        <div className="issue" role="status">
          <span>
            {edit.reverted
              ? "Later messages were removed. Send again to retry the replacement."
              : stale
                ? "Chat changed. Copy your edit, then cancel and try again."
                : "Sending replaces this message and everything after it. File changes remain."}
          </span>
          <button disabled={busy} aria-label="Cancel edit" onClick={() => store.finishEdit()}>
            Cancel
          </button>
        </div>
      )}
      {phone && !s?.readOnly ? (
        <div className="composer-meta">
          {workspace}
          {work}
        </div>
      ) : (
        work
      )}
      {s?.readOnly ? (
        <>
          <button className="pill" onClick={() => setSection("overview")}>
            {s.archived ? "Archived" : "Read only"} · Session details
          </button>
          {(draft || attachments.length > 0) && (
            <div className="composer" data-draft>
              {attachments.length > 0 && (
                <div className="attachments">
                  {attachments.map((file, i) => (
                    <div className="attached-file" key={i} title={file.name}>
                      <FileIcon size={18} />
                      <span className="truncate">{file.name}</span>
                    </div>
                  ))}
                </div>
              )}
              {draft && <textarea className="message" aria-label="Unsent draft" readOnly value={draft} />}
              {!edit && <DiscardDraft store={store} busy={busy} />}
            </div>
          )}
        </>
      ) : (
        <div
          className="composer"
          data-draft={hasDraft || undefined}
          onDragOver={(e) => e.preventDefault()}
          onDrop={(e) => {
            e.preventDefault()
            attach([...e.dataTransfer.files])
          }}
        >
          {commands.length > 0 && (
            <div className="suggestions">
              {commands.map((c) => (
                <button
                  key={c.name}
                  onClick={() => {
                    store.update({ draft: c.name + (c.argument === "none" ? "" : " ") })
                    setShow(false)
                    input.current?.focus()
                  }}
                >
                  <strong>{c.name}</strong>
                  {c.detail}
                </button>
              ))}
            </div>
          )}
          {attachments.length > 0 && (
            <div className="attachments">
              {attachments.map((file, i) => (
                <div key={i}>
                  {file.image ? (
                    <img alt="Attachment" src={"data:image/jpeg;base64," + file.data} />
                  ) : (
                    <div className="attached-file" title={file.name}>
                      <FileIcon size={18} />
                      <span className="truncate">{file.name}</span>
                    </div>
                  )}
                  <Icon
                    label={file.image ? "Remove image" : "Remove " + file.name}
                    icon={X}
                    disabled={busy}
                    action={() => store.update({ attachments: attachments.filter((_, j) => j !== i) })}
                  />
                </div>
              ))}
            </div>
          )}
          <textarea
            ref={input}
            readOnly={!!edit && busy}
            autoFocus={autoFocus}
            rows={1}
            className="message"
            aria-label={offline && !s ? "Offline draft" : "Message"}
            placeholder={
              offline
                ? "Draft a message while offline"
                : s?.turn
                  ? "Add a follow-up"
                  : phone
                    ? "Ask Roxy"
                    : "Ask anything"
            }
            value={draft}
            onChange={(e) => {
              setShow(true)
              store.update({ draft: e.target.value })
            }}
            onPaste={(e) => {
              if (e.clipboardData.files.length) {
                e.preventDefault()
                attach([...e.clipboardData.files])
              }
            }}
            onKeyDown={(e) => {
              if (e.key === "Escape") setShow(false)
              if (
                e.key === "Enter" &&
                !e.nativeEvent.isComposing &&
                !e.shiftKey &&
                (!matchMedia("(pointer:coarse)").matches || e.metaKey || e.ctrlKey)
              ) {
                e.preventDefault()
                if (!stop) submit()
              }
            }}
          />
          <div className="tools">
            <input
              hidden
              type="file"
              multiple
              ref={picker}
              onChange={(e) => {
                attach([...(e.target.files || [])])
                e.target.value = ""
              }}
            />
            <Icon
              label="Add files"
              icon={Plus}
              disabled={busy || attachments.length >= 3 || !s?.features.includes("attachments")}
              action={() => picker.current?.click()}
            />
            {!phone && workspace}
            {s && !connecting ? (
              <SessionTools s={s} phone={phone} setSection={setSection} />
            ) : (
              connecting && <Placeholder className="status-controls" />
            )}
            <button
              className="submit icon"
              disabled={!enabled}
              aria-label={stop ? "Stop" : !edit && s?.turn ? "Send follow-up" : "Send"}
              onClick={submit}
            >
              {busy || s?.pending ? (
                <WorkingIcon size={19} />
              ) : stop ? (
                <Square size={15} fill="currentColor" />
              ) : (
                <ArrowUp size={22} />
              )}
            </button>
          </div>
        </div>
      )}
      {s && section && <SessionDialog s={s} section={section} setSection={setSection} />}
    </footer>
  )
}
