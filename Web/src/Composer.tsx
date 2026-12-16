import { Popover } from "./Popover"
import { useState, useEffect, useRef, useContext, type RefObject } from "react"
import {
  ArrowUp,
  RotateCcw,
  Zap,
  Settings2,
  ChevronsUpDown,
  LaptopMinimal,
  ChevronRight,
  Plus,
  Square,
  X,
  Folder,
  ShieldCheck,
  Shield,
  ShieldAlert,
  LockKeyhole,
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

function WeeklyUsage({ s }: { s: Session }) {
  const used = percent(s.weekly)
  return (
    <Popover
      className="weekly"
      label={s.weekly == null ? "Weekly usage unavailable" : "Weekly usage " + used}
      trigger={
        <>
          <svg
            width="17"
            height="17"
            viewBox="0 0 20 20"
            fill="none"
            stroke="currentColor"
            aria-hidden="true"
          >
            <circle cx="10" cy="10" r="8" opacity=".25" />
            <circle
              cx="10"
              cy="10"
              r="8"
              transform="rotate(-90 10 10)"
              pathLength="100"
              strokeDasharray={Math.min(100, Math.max(0, (s.weekly ?? 0) * 100)) + " 100"}
            />
          </svg>
          {used}
        </>
      }
    >
      {() => (
        <>
          <strong>Weekly limit</strong>
          <p>{s.weekly == null ? "Usage unavailable" : used + " used"}</p>
          <small>Context used · {percent(s.context)}</small>
        </>
      )}
    </Popover>
  )
}

function Protection({ s, settings }: { s: Session; settings: () => void }) {
  const mode = s.mode || s.profile || "Permissions"
  const Badge =
    mode === "Full Access"
      ? ShieldAlert
      : mode === "Read Only"
        ? LockKeyhole
        : mode === "Workspace Write"
          ? ShieldCheck
          : Shield
  const title = [s.profile, s.mode, s.approval].filter(Boolean).join(" · ") || mode
  return (
    <button
      className={"protection" + (Badge === ShieldAlert ? " danger" : "")}
      onClick={settings}
      aria-label={"Permissions · " + title}
      title={title}
    >
      <Badge size={20} />
      <span className="truncate">{s.plan ? "Plan" : mode === "Workspace Write" ? "Workspace" : mode}</span>
    </button>
  )
}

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
          <span className="effort" key={current}>
            {level(current)}
          </span>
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

function SessionTools({
  s,
  phone,
  setSection,
}: {
  s: Session
  phone: boolean
  setSection: (value: string) => void
}) {
  const model = (
    <>
      <span className="truncate">{s.model || "Model"}</span>
      <span className="effort" key={s.effort}>
        {level(s.effort) || "Default"}
      </span>
    </>
  )
  const directory = (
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
    <>
      {directory}
      {s.goal && !phone && <Icon icon={Target} label="Goal" action={() => setSection("goal")} />}
      <div className="status-controls">
        {phone ? (
          <button
            className="model-status"
            aria-label="Model and reasoning"
            onClick={() => setSection("picker")}
          >
            {model}
          </button>
        ) : (
          <Popover className="model-status" label="Model and reasoning" trigger={model}>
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
        )}
        <WeeklyUsage s={s} />
        <Protection s={s} settings={() => setSection("permissions")} />
      </div>
    </>
  )
}

export function Composer({
  phone,
  s,
  picker,
  empty,
  online,
  offline,
}: {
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
  return (
    <footer className={"column " + (empty ? "empty" : "")}>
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
      {s?.readOnly ? (
        <button className="pill" onClick={() => setSection("overview")}>
          {s.archived ? "Archived" : "Read only"} · Session details
        </button>
      ) : (
        <div
          className="composer"
          data-draft={hasDraft || undefined}
          onMouseDown={(event) => {
            // Dismissing the keyboard on press can move a control before the tap completes.
            const button = (event.target as Element).closest("button")
            if (phone && button && document.activeElement === input.current) event.preventDefault()
          }}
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
      {s &&
        (section === "picker" ? (
          <Dialog className="model-picker" title="Model and reasoning" close={() => setSection("")}>
            <Generation s={s} phone settings={() => setSection("generation")} />
          </Dialog>
        ) : (
          section && <Controls s={s} section={section} close={() => setSection("")} />
        ))}
    </footer>
  )
}
