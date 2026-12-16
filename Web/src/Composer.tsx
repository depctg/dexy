import { Popover } from "./Popover"
import { useState, useEffect, useRef, useContext, type RefObject } from "react"
import {
  ArrowUp,
  RotateCcw,
  Zap,
  Settings2,
  SlidersHorizontal,
  ChevronRight,
  Plus,
  Square,
  X,
  Folder,
  ShieldCheck,
  CalendarDays,
  LoaderCircle,
  Target,
  ChevronDown,
} from "lucide-react"
import { type Model, type Profile, type Session, folder } from "./types"
import { Icon, Dialog, Timer } from "./ui"
import { Actions } from "./Transcript"

const percent = (n?: number) => (n == null ? "—" : Math.round(n * 100) + "%")
const level = (value?: string) =>
  value === "xhigh" ? "Extra high" : value ? value[0].toUpperCase() + value.slice(1) : ""

function useModels(s: Session) {
  const { call } = useContext(Actions)
  const [models, setModels] = useState<Model[]>([])
  const [error, setError] = useState("")
  useEffect(() => {
    if (!s.readOnly && s.features.includes("models"))
      call("models")
        .then((r) => {
          setModels(r.items)
          if (r.error) setError(r.error)
        })
        .catch((e) => setError(e.message))
  }, [call, s.provider, s.readOnly])

  return { models, error, setError }
}

function Generation({ s, settings, phone = false }: { s: Session; settings: () => void; phone?: boolean }) {
  const { models, error, setError } = useModels(s)
  const { call } = useContext(Actions)
  const model = models.find((m) => m.id === s.model)
  const efforts = model?.efforts || []
  const [choice, setChoice] = useState<string>()
  const [busy, setBusy] = useState(false)
  const current = choice || s.effort || model?.defaultEffort
  const index = Math.max(0, efforts.indexOf(current || ""))
  const fill = (100 * index) / Math.max(1, efforts.length - 1)
  async function choose(op: "effort" | "model", value?: string) {
    if (!value || busy) return
    setBusy(true)
    setError("")
    try {
      await call(op, { value })
    } catch (e) {
      setError((e as Error).message)
    } finally {
      setBusy(false)
      setChoice(undefined)
    }
  }
  return (
    <>
      {phone ? (
        <button className="model-name" aria-label="Session settings" onClick={settings}>
          <span className="truncate">{model?.name || s.model || "Model"}</span>
          <span>{level(current)}</span>
          <ChevronRight size={17} />
        </button>
      ) : (
        <div className="effort-heading">
          <Icon
            label="Lowest effort"
            icon={Zap}
            disabled={!s.idle || busy || !efforts.length}
            action={() => choose("effort", efforts[0])}
          />
          <div className="grow">
            <strong>{level(current) || "Default"}</strong>
            <label className="select-model">
              <span className="truncate">{model?.name || s.model || "Model"}</span>
              <ChevronDown size={12} />
              <select
                aria-label="Model"
                value={s.model || ""}
                disabled={!s.idle || busy || !models.length}
                onChange={(e) => choose("model", e.target.value)}
              >
                {!model && <option value={s.model || ""}>{s.model || "Default"}</option>}
                {models.map((m) => (
                  <option key={m.id} value={m.id}>
                    {m.name}
                  </option>
                ))}
              </select>
            </label>
          </div>
          <Icon
            label="Reset reasoning effort"
            icon={RotateCcw}
            disabled={!s.idle || busy || !model?.defaultEffort}
            action={() => choose("effort", model?.defaultEffort)}
          />
        </div>
      )}
      {efforts.length > 1 && (
        <div className="effort-scale">
          <div
            className="ticks"
            style={{ background: "linear-gradient(to right, #008cff " + fill + "%, var(--track) 0)" }}
          >
            {efforts.map((v) => (
              <i key={v} />
            ))}
          </div>
          <input
            type="range"
            min={0}
            max={efforts.length - 1}
            step={1}
            value={index}
            aria-label="Reasoning effort"
            aria-valuetext={level(current)}
            disabled={!s.idle || busy}
            onChange={(e) =>
              setChoice(
                e.currentTarget.valueAsNumber >= 0 ? efforts[e.currentTarget.valueAsNumber] : undefined,
              )
            }
            onPointerUp={(e) => choose("effort", efforts[e.currentTarget.valueAsNumber])}
            onPointerCancel={() => setChoice(undefined)}
            onKeyUp={(e) => {
              if (choice) choose("effort", efforts[e.currentTarget.valueAsNumber])
            }}
            onBlur={() => {
              if (choice) choose("effort", choice)
            }}
          />
        </div>
      )}
      {error && <small className="error">{error}</small>}
      {!phone && (
        <button onClick={settings}>
          <Settings2 size={15} />
          Session settings
        </button>
      )}
    </>
  )
}

function Controls({ s, close, section }: { s: Session; close: () => void; section: string }) {
  const { call } = useContext(Actions)
  const { models, error, setError } = useModels(s)
  const [profiles, setProfiles] = useState<Profile[]>([])
  const [directory, setDirectory] = useState(s.directory || "")
  const [goal, setGoal] = useState("")
  const [busy, setBusy] = useState(false)
  useEffect(() => {
    if (!s.readOnly && s.features.includes("permissions"))
      call("profiles")
        .then((r) => setProfiles(r.items))
        .catch((e) => setError(e.message))
    setDirectory(s.directory || "")
  }, [call, s.directory, s.readOnly])
  async function apply(op: "model" | "effort" | "profile" | "directory" | "send", value: string) {
    setBusy(true)
    setError("")
    try {
      await call(op, { value })
      if (op === "send") close()
    } catch (e) {
      setError((e as Error).message)
    } finally {
      setBusy(false)
    }
  }
  const efforts = models.find((m) => m.id === s.model)?.efforts || []
  return (
    <Dialog title="Session settings" close={close}>
      <fieldset className="settings" disabled={!s.idle || busy}>
        <label>
          Model
          <select
            disabled={!models.length}
            value={s.model || ""}
            onChange={(e) => apply("model", e.target.value)}
          >
            {!models.some((m) => m.id === s.model) && (
              <option value={s.model || ""}>{s.model || "Default"}</option>
            )}
            {models.map((m) => (
              <option key={m.id} value={m.id}>
                {m.name}
              </option>
            ))}
          </select>
        </label>
        <label>
          Reasoning effort
          <select
            disabled={!efforts.length}
            value={s.effort || ""}
            onChange={(e) => apply("effort", e.target.value)}
          >
            {!efforts.includes(s.effort || "") && (
              <option value={s.effort || ""}>{level(s.effort) || "Default"}</option>
            )}
            {efforts.map((v) => (
              <option value={v} key={v}>
                {level(v)}
              </option>
            ))}
          </select>
        </label>
        <label>
          Permissions
          <select
            disabled={!profiles.length}
            value={s.profile || ""}
            onChange={(e) => apply("profile", e.target.value)}
          >
            {!profiles.some((p) => p.id === s.profile) && (
              <option value={s.profile || ""}>{s.profile || s.mode || "Default"}</option>
            )}
            {profiles.map((p) => (
              <option key={p.id} disabled={!p.allowed} value={p.id}>
                {p.id}
              </option>
            ))}
          </select>
        </label>
        <small>{profiles.find((p) => p.id === s.profile)?.description}</small>
        <form
          onSubmit={(e) => {
            e.preventDefault()
            apply("directory", directory)
          }}
        >
          <label>
            Working directory
            <input
              autoFocus={section === "workspace"}
              value={directory}
              onChange={(e) => setDirectory(e.target.value)}
            />
          </label>
          <button className="pill" disabled={directory === s.directory || !s.features.includes("directory")}>
            Apply
          </button>
        </form>
        {s.commands.some((c) => c.name === "/plan") && (
          <label>
            Plan mode
            <input type="checkbox" checked={s.plan} onChange={() => apply("send", "/plan")} />
          </label>
        )}
        {s.commands.some((c) => c.name === "/goal") && (
          <>
            <form
              onSubmit={(e) => {
                e.preventDefault()
                apply("send", "/goal " + goal)
              }}
            >
              <label>
                Goal
                <input
                  autoFocus={section === "goal"}
                  value={goal}
                  placeholder="Set a new objective"
                  onChange={(e) => setGoal(e.target.value)}
                />
              </label>
              <button className="pill" disabled={!goal.trim()}>
                Set
              </button>
            </form>
            {s.goal && (
              <>
                <p>
                  {s.goal.state} · {s.goal.text}
                </p>
                <div className="buttons">
                  {["Pause", "Resume", "Clear"].map((op) => (
                    <button key={op} onClick={() => apply("send", "/goal " + op.toLowerCase())}>
                      {op}
                    </button>
                  ))}
                </div>
              </>
            )}
          </>
        )}
      </fieldset>
      {error && <p className="error">{error}</p>}
      <dl>
        {Object.entries({
          "Approval policy": s.approval,
          Account: s.account,
          Provider: s.provider,
          "Context used": percent(s.context),
          "Weekly usage": percent(s.weekly),
        }).map(([key, v]) => (
          <div key={key}>
            <dt>{key}</dt>
            <dd>{v || "—"}</dd>
          </div>
        ))}
      </dl>
    </Dialog>
  )
}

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
  initialDraft,
}: {
  phone: boolean
  initialDraft: string
  s: Session
  picker: RefObject<HTMLInputElement | null>
  empty: boolean
  online: boolean
}) {
  const { call, error } = useContext(Actions)
  const [section, setSection] = useState("")
  const [draft, setDraft] = useState(initialDraft),
    [images, setImages] = useState<string[]>([])
  const [busy, setBusy] = useState(false),
    [show, setShow] = useState(true)
  const input = useRef<HTMLTextAreaElement>(null)
  const commands =
    show && draft.startsWith("/") && !/\s/.test(draft) && !images.length
      ? s.commands.filter((c) => c.name.startsWith(draft.toLowerCase()) && (!s.turn || c.name === "/stop"))
      : []
  const hasDraft = !!draft.trim() || images.length > 0
  const stop = !!s.turn && !hasDraft
  const enabled =
    online &&
    s.connected &&
    !s.pending &&
    !busy &&
    (stop ? s.canStop : hasDraft && (s.idle || (!!s.turn && s.features.includes("steer"))))
  async function attach(files: File[]) {
    if (!files.length || busy) return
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
    if (!enabled) return
    setBusy(true)
    try {
      if (stop) await call("stop", { key: s.turn })
      else {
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
  useEffect(() => {
    const el = input.current
    if (!el) return
    const resize = () => {
      el.style.height = "auto"
      el.style.height = el.scrollHeight + "px"
    }
    resize()
    window.addEventListener("resize", resize)
    return () => window.removeEventListener("resize", resize)
  }, [draft, s.readOnly, phone])
  return (
    <footer className={"column " + (empty ? "empty" : "")}>
      {(s.turn || s.pending) && (
        <div className="work">
          <LoaderCircle className="spin" size={15} />
          {s.turn ? "Working" : "Starting"} <Timer start={s.start} />
        </div>
      )}
      {s.issue && (
        <div className="issue">
          {s.issue} {s.readOnly && "Following saved history."}{" "}
          <button onClick={() => call("retry").catch((e) => error(e.message))}>Retry</button>
        </div>
      )}
      {s.refreshFailed && <small>Couldn’t refresh saved messages. Retrying…</small>}
      {s.notice && <div className="issue">{s.notice}</div>}
      {s.readOnly ? (
        <button className="pill" onClick={() => setSection("overview")}>
          {s.archived ? "Archived" : "Read only"} · Session details
        </button>
      ) : (
        <div
          className="composer"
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
            aria-label="Message"
            placeholder={s.turn ? "Add a follow-up" : phone ? "Message" : "Ask anything"}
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
              disabled={busy || images.length >= 3 || !s.features.includes("attachments")}
              action={() => picker.current?.click()}
            />
            {phone ? (
              <Icon
                icon={SlidersHorizontal}
                label="Model and reasoning"
                action={() => setSection("picker")}
              />
            ) : (
              <>
                <button className="workspace" onClick={() => setSection("workspace")} title={s.directory}>
                  <Folder size={15} />
                  <span className="truncate">{folder(s.directory)}</span>
                </button>
                <button
                  className="workspace"
                  onClick={() => setSection("workspace")}
                  title={s.profile || s.mode || "Permissions"}
                >
                  <ShieldCheck size={16} />
                  {s.plan ? "Plan" : ""}
                </button>
                {s.goal && <Icon icon={Target} label="Goal" action={() => setSection("goal")} />}
                <Popover
                  className="model-status"
                  label="Model and reasoning"
                  trigger={
                    <>
                      {s.context != null && <small title="Context usage">◔ {percent(s.context)}</small>}
                      {s.weekly != null && (
                        <small title="Weekly usage">
                          <CalendarDays size={13} /> {percent(s.weekly)}
                        </small>
                      )}
                      <span className="truncate">{s.model || "Model"}</span>
                      <span>{level(s.effort)}</span>
                    </>
                  }
                >
                  {(close) => (
                    <Generation
                      s={s}
                      settings={() => {
                        close()
                        setSection("generation")
                      }}
                    />
                  )}
                </Popover>
              </>
            )}
            {(!phone || hasDraft || stop || busy || s.pending) && (
              <button
                className="submit icon"
                disabled={!enabled}
                aria-label={stop ? "Stop" : s.turn ? "Send follow-up" : "Send"}
                onClick={submit}
              >
                {busy || s.pending ? (
                  <LoaderCircle className="spin" size={19} />
                ) : stop ? (
                  <Square size={15} fill="currentColor" />
                ) : (
                  <ArrowUp size={22} />
                )}
              </button>
            )}
          </div>
        </div>
      )}
      {section === "picker" ? (
        <Dialog title="Model and reasoning" close={() => setSection("")}>
          <Generation s={s} phone settings={() => setSection("generation")} />
        </Dialog>
      ) : (
        section && <Controls s={s} section={section} close={() => setSection("")} />
      )}
    </footer>
  )
}
