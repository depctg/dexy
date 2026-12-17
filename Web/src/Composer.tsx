import { useState, useRef, useContext, useEffect, type RefObject } from "react"
import { ArrowUp, Plus, Square, X, LoaderCircle, ChevronsUpDown, LaptopMinimal, Folder } from "lucide-react"
import { folder, type Session } from "./types"
import { Icon, Timer } from "./ui"
import { Actions } from "./actions"
import { SessionDialog, SessionTools } from "./SessionSettings"

async function encode(file: File) {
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

export function Composer({
  phone,
  s,
  picker,
  empty,
  online,
  offline,
  update,
}: {
  update?: () => void
  phone: boolean
  offline: boolean
  s?: Session
  picker: RefObject<HTMLInputElement | null>
  empty: boolean
  online: boolean
}) {
  const { call, error } = useContext(Actions)
  const [section, setSection] = useState("")
  const [draft, setDraft] = useState(""),
    [images, setImages] = useState<string[]>([])
  const [busy, setBusy] = useState(false),
    [show, setShow] = useState(true)
  const input = useRef<HTMLTextAreaElement>(null)
  const commands =
    s && show && draft.startsWith("/") && !/\s/.test(draft) && !images.length
      ? s.commands.filter((c) => c.name.startsWith(draft.toLowerCase()) && (!s.turn || c.name === "/stop"))
      : []
  const hasDraft = !!draft.trim() || images.length > 0
  useEffect(() => {
    if (update && s?.connected && !s.turn && !s.pending && !busy && !section && !draft && !images.length)
      update()
  }, [update, s, busy, section, draft, images])
  const stop = !!s?.turn && !hasDraft
  const enabled =
    online &&
    s?.connected &&
    !s.pending &&
    !busy &&
    (stop ? s.canStop : hasDraft && (s.idle || (!!s.turn && s.features.includes("steer"))))
  async function attach(files: File[]) {
    if (!files.length || busy || !s?.features.includes("attachments")) return
    if (images.length + files.length > 3) return error("Attach up to three images")
    setBusy(true)
    try {
      const results = await Promise.all(files.map(encode))
      setImages((prev) => prev.concat(results))
    } catch {
      error("Couldn’t prepare that image")
    } finally {
      setBusy(false)
    }
  }
  async function submit() {
    if (!enabled || !s) return
    setBusy(true)
    try {
      if (stop) await call("stop", { key: s.turn })
      else {
        if (phone) input.current?.blur()
        const result = await call("send", { value: draft, images })
        if (result.section) setSection(result.section)
        if (result.section || result.accepted) {
          setDraft((v) => (v === draft ? "" : v))
          setImages([])
        }
      }
    } catch (e) {
      error((e as Error).message)
    } finally {
      setBusy(false)
    }
  }
  const workspace = s && (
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
  )
  return (
    <footer
      className={"column " + (empty ? "empty" : "")}
      onMouseDown={(event) => {
        // Dismissing the keyboard on press can move a control before the tap completes.
        const button = (event.target as Element).closest("button")
        if (phone && button && document.activeElement === input.current) event.preventDefault()
      }}
    >
      {(s?.turn || s?.pending) && (
        <div className="work">
          <LoaderCircle className="spin" size={15} />
          <span>{s.turn ? "Working" : "Starting"}</span> <Timer start={s.start} />
        </div>
      )}
      {s?.issue && (
        <div className="issue">
          {s.issue} {s.readOnly && "Following saved history."}{" "}
          <button onClick={() => call("retry").catch((e) => error(e.message))}>Retry</button>
        </div>
      )}
      {s?.refreshFailed && <small>Couldn’t refresh saved messages. Retrying…</small>}
      {s?.notice && <div className="issue">{s.notice}</div>}
      {phone && !s?.readOnly && workspace}
      {s?.readOnly ? (
        <button className="pill" onClick={() => setSection("overview")}>
          {s.archived ? "Archived" : "Read only"} · Session details
        </button>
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
                    setDraft(c.name + (c.argument === "none" ? "" : " "))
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
          {images.length > 0 && (
            <div className="attachments">
              {images.map((v, i) => (
                <div key={i}>
                  <img alt="Attachment" src={"data:image/jpeg;base64," + v} />
                  <Icon
                    label="Remove image"
                    icon={X}
                    action={() => setImages(images.filter((_, j) => j !== i))}
                  />
                </div>
              ))}
            </div>
          )}
          <textarea
            ref={input}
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
              setDraft(e.target.value)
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
              accept="image/*"
              multiple
              ref={picker}
              onChange={(e) => {
                attach([...(e.target.files || [])])
                e.target.value = ""
              }}
            />
            <Icon
              label="Add photos"
              icon={Plus}
              disabled={busy || images.length >= 3 || !s?.features.includes("attachments")}
              action={() => picker.current?.click()}
            />
            {!phone && workspace}
            {s && <SessionTools s={s} phone={phone} setSection={setSection} />}
            <button
              className="submit icon"
              disabled={!enabled}
              aria-label={stop ? "Stop" : s?.turn ? "Send follow-up" : "Send"}
              onClick={submit}
            >
              {busy || s?.pending ? (
                <LoaderCircle className="spin" size={19} />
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
