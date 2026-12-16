import { Popover } from "./Popover"
import { useState, useEffect, useContext } from "react"
import {
  RotateCcw,
  Zap,
  Settings2,
  ChevronsUpDown,
  LaptopMinimal,
  ChevronRight,
  Folder,
  ShieldCheck,
  Shield,
  ShieldAlert,
  LockKeyhole,
  Target,
  ChevronDown,
} from "lucide-react"
import { type Model, type Profile, type Session, folder } from "./types"
import { Icon, Dialog } from "./ui"
import { Actions } from "./actions"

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

function useSettings(s: Session, close?: () => void) {
  const { call } = useContext(Actions)
  const [models, setModels] = useState<Model[]>([])
  const [error, setError] = useState("")
  const [busy, setBusy] = useState(false)
  const canLoad = s.connected && !s.readOnly && s.features.includes("models")
  useEffect(() => {
    if (!canLoad) return
    let active = true
    call("models")
      .then((result) => {
        if (!active) return
        setModels(result.items)
        if (result.error) setError(result.error)
      })
      .catch((e) => {
        if (active) setError(e.message)
      })
    return () => {
      active = false
    }
  }, [call, canLoad, s.provider])

  async function apply(op: "model" | "effort" | "profile" | "directory" | "send", value: string) {
    if (busy || !s.idle) return
    setBusy(true)
    setError("")
    try {
      await call(op, { value })
      if (op === "send") close?.()
    } catch (e) {
      setError((e as Error).message)
    } finally {
      setBusy(false)
    }
  }
  const model = models.find((m) => m.id === s.model)
  const modelSelect = (
    <select
      aria-label="Model"
      value={s.model || ""}
      disabled={!s.idle || busy || !models.length}
      onChange={(e) => apply("model", e.target.value)}
    >
      {!model && <option value={s.model || ""}>{s.model || "Default"}</option>}
      {models.map((m) => (
        <option key={m.id} value={m.id}>
          {m.name}
        </option>
      ))}
    </select>
  )
  return { model, modelSelect, efforts: model?.efforts || [], apply, busy, error, setError }
}

function Generation({ s, settings, phone = false }: { s: Session; settings: () => void; phone?: boolean }) {
  const { model, modelSelect, efforts, apply, busy, error } = useSettings(s)
  const [choice, setChoice] = useState<string>()
  const current = choice || s.effort || model?.defaultEffort
  const index = Math.max(0, efforts.indexOf(current || ""))
  const fill = (100 * index) / Math.max(1, efforts.length - 1)
  async function setEffort(value?: string) {
    if (value && value !== s.effort) await apply("effort", value)
    setChoice(undefined)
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
            action={() => setEffort(efforts[0])}
          />
          <div className="grow">
            <strong>{level(current) || "Default"}</strong>
            <label className="select-model">
              <span className="truncate">{model?.name || s.model || "Model"}</span>
              <ChevronDown size={12} />
              {modelSelect}
            </label>
          </div>
          <Icon
            label="Reset reasoning effort"
            icon={RotateCcw}
            disabled={!s.idle || busy || !model?.defaultEffort}
            action={() => setEffort(model?.defaultEffort)}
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
            onPointerUp={(e) => setEffort(efforts[e.currentTarget.valueAsNumber])}
            onPointerCancel={() => setChoice(undefined)}
            onKeyUp={(e) => {
              if (choice) setEffort(efforts[e.currentTarget.valueAsNumber])
            }}
            onBlur={() => {
              if (choice) setEffort(choice)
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
  const { modelSelect, efforts, apply, busy, error, setError } = useSettings(s, close)
  const [profiles, setProfiles] = useState<Profile[]>([])
  const [directory, setDirectory] = useState(s.directory || "")
  const [goal, setGoal] = useState("")
  const canLoad = s.connected && !s.readOnly && s.features.includes("permissions")
  useEffect(() => {
    if (!canLoad) return
    let active = true
    call("profiles")
      .then((result) => {
        if (active) setProfiles(result.items)
      })
      .catch((e) => {
        if (active) setError(e.message)
      })
    return () => {
      active = false
    }
  }, [call, canLoad, s.directory, setError])
  useEffect(() => setDirectory(s.directory || ""), [s.directory])
  return (
    <Dialog title="Session settings" close={close}>
      <fieldset className="settings" disabled={!s.idle || busy}>
        <label>
          Model
          {modelSelect}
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

export function SessionTools({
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

export function SessionDialog({
  s,
  section,
  setSection,
}: {
  s: Session
  section: string
  setSection: (section: string) => void
}) {
  const close = () => setSection("")
  return section === "picker" ? (
    <Dialog className="model-picker" title="Model and reasoning" close={close}>
      <Generation s={s} phone settings={() => setSection("generation")} />
    </Dialog>
  ) : (
    <Controls s={s} section={section} close={close} />
  )
}
