import { Popover } from "./Popover"
import { useState, useEffect, useContext, type CSSProperties } from "react"
import {
  Brain,
  Check,
  ClipboardList,
  Cpu,
  Folder,
  RotateCcw,
  Zap,
  Settings2,
  ChevronRight,
  ShieldCheck,
  Shield,
  ShieldAlert,
  LockKeyhole,
  Target,
  ChevronDown,
} from "lucide-react"
import { folder, type Model, type Profile, type Session } from "./types"
import { accountLabel, Icon, Dialog, Placeholder, SettingDetails, SettingField } from "./ui"
import { Actions } from "./actions"

const percent = (n?: number) => (n == null ? "—" : Math.round(n * 100) + "%")
const level = (value?: string) =>
  value === "xhigh" ? "Extra high" : value ? value[0].toUpperCase() + value.slice(1) : ""

function weeklyReset(s: Session) {
  if (!s.weeklyReset) return
  return new Date(s.weeklyReset * 1000).toLocaleString(undefined, { dateStyle: "medium", timeStyle: "short" })
}

function WeeklyUsage({ s }: { s: Session }) {
  const used = percent(s.weekly)
  const reset = weeklyReset(s)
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
          <span>{used}</span>
        </>
      }
    >
      {() => (
        <>
          <strong>Weekly limit</strong>
          <p>{s.weekly == null ? "Usage unavailable" : used + " used"}</p>
          {reset && <p>Resets {reset}</p>}
          <small>Context used · {percent(s.context)}</small>
        </>
      )}
    </Popover>
  )
}

function Protection({ s, settings }: { s: Session; settings: () => void }) {
  const mode = s.mode || s.profile || "Permissions"
  const Badge = permissionModes.find((m) => m.id === s.profile || m.mode === s.mode)?.icon ?? Shield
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

function useSettings(s: Session, close?: () => void, quick = false) {
  const { call } = useContext(Actions)
  const [models, setModels] = useState<Model[]>()
  const [error, setError] = useState("")
  const [busy, setBusy] = useState(false)
  const canLoad = !quick && s.connected && !s.readOnly && s.features.includes("models")
  useEffect(() => {
    if (!canLoad) return
    let active = true
    call("models")
      .then((result) => {
        if (!active) return
        setModels(result.items ?? [])
        if (result.error) setError(result.error)
      })
      .catch((e) => {
        if (active) {
          setModels([])
          setError(e.message)
        }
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
      if (quick || op === "send") close?.()
    } catch (e) {
      setError((e as Error).message)
    } finally {
      setBusy(false)
    }
  }
  const model = models?.find((m) => m.id === s.model)
  const modelSelect = (
    <select
      aria-label="Model"
      value={s.model || ""}
      disabled={!s.idle || busy || !models?.length}
      onChange={(e) => apply("model", e.target.value)}
    >
      {!model && <option value={s.model || ""}>{s.model || "Default"}</option>}
      {models?.map((m) => (
        <option key={m.id} value={m.id}>
          {m.name}
        </option>
      ))}
    </select>
  )
  return {
    model,
    modelSelect,
    loadingModels: canLoad && !models,
    efforts: model?.efforts || [],
    apply,
    busy,
    error,
    setError,
  }
}

function Generation({ s, settings, phone = false }: { s: Session; settings: () => void; phone?: boolean }) {
  const { model, modelSelect, loadingModels, efforts, apply, busy, error } = useSettings(s)
  const [choice, setChoice] = useState<string>()
  const current = choice || s.effort || model?.defaultEffort
  const index = Math.max(0, efforts.indexOf(current || ""))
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
      {loadingModels && <Placeholder className="effort-scale" />}
      {efforts.length > 1 && (
        <div className="effort-scale" style={{ "--progress": index / (efforts.length - 1) } as CSSProperties}>
          <div className="ticks" aria-hidden="true">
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

const permissionModes = [
  {
    id: ":read-only",
    mode: "Read Only",
    icon: LockKeyhole,
    description: "Read files without making changes.",
  },
  {
    id: ":workspace",
    mode: "Workspace Write",
    icon: ShieldCheck,
    description: "Allow changes in the current workspace.",
  },
  {
    id: ":danger-full-access",
    mode: "Full Access",
    icon: ShieldAlert,
    description: "Unrestricted computer access. Higher risk.",
  },
]

function PermissionChoices({
  s,
  profiles,
  select,
}: {
  s: Session
  profiles: Profile[]
  select: (id: string) => void
}) {
  const current = s.profile ?? permissionModes.find((m) => m.mode === s.mode)?.id
  return (
    <div className="setting-group">
      {profiles.map((profile) => {
        const mode = permissionModes.find((m) => m.id === profile.id)
        const Badge = mode?.icon ?? Shield
        const selected = current === profile.id
        const description = profile.description || mode?.description
        return (
          <button
            key={profile.id}
            className={"option" + (Badge === ShieldAlert ? " risk" : "")}
            disabled={!profile.allowed}
            aria-pressed={selected}
            onClick={() => select(profile.id)}
          >
            <Badge size={21} />
            <span className="grow">
              {mode?.mode || profile.id}
              {description && <small>{description}</small>}
              {!profile.allowed && <small>Unavailable on this server</small>}
            </span>
            {selected && <Check size={20} />}
          </button>
        )
      })}
    </div>
  )
}

function Controls({ s, close, section }: { s: Session; close: () => void; section: string }) {
  const { call } = useContext(Actions)
  const quick = section === "workspace" || section === "permissions"
  const { modelSelect, efforts, apply, busy, error, setError } = useSettings(s, close, quick)
  const [profiles, setProfiles] = useState<Profile[]>([])
  const [directory, setDirectory] = useState(s.directory || "")
  const [goal, setGoal] = useState("")
  const canLoad = section !== "workspace" && s.connected && !s.readOnly && s.features.includes("permissions")
  useEffect(() => {
    if (!canLoad) return
    let active = true
    call("profiles")
      .then((result) => {
        if (!active) return
        setProfiles(result.items)
        if (quick && !result.items.length) setError("This server has no permission profiles.")
      })
      .catch((e) => {
        if (active) setError(e.message)
      })
    return () => {
      active = false
    }
  }, [call, canLoad, quick, s.directory, setError])
  useEffect(() => setDirectory(s.directory || ""), [s.directory])
  const description = profiles.find((p) => p.id === s.profile)?.description
  const workspace = (
    <form
      className="option"
      onSubmit={(e) => {
        e.preventDefault()
        apply("directory", directory)
      }}
    >
      <Folder />
      <label className="grow">
        {quick && s.directory ? folder(s.directory) : "Working directory"}
        <input
          aria-label="Working directory"
          autoCapitalize="none"
          autoCorrect="off"
          spellCheck={false}
          value={directory}
          onChange={(e) => setDirectory(e.target.value)}
        />
      </label>
      <button disabled={!directory.trim() || directory === s.directory || !s.features.includes("directory")}>
        Apply
      </button>
    </form>
  )
  if (quick) {
    const permissions = section === "permissions"
    return (
      <Dialog title={permissions ? "Permissions" : "Workspace"} className="choice-sheet" close={close}>
        <div className="choice-intro">
          <strong>{permissions ? "How should Codex approve actions?" : "Where should Codex work?"}</strong>
          <details>
            <summary>Learn more</summary>
            {permissions ? (
              <p>
                Choose which files and tools Codex can use.{" "}
                {s.approval && <>Approval policy · {s.approval}</>}
              </p>
            ) : (
              <p>
                Enter a directory on the connected server. It becomes the working directory for the next turn.
              </p>
            )}
          </details>
        </div>
        <fieldset className="settings" disabled={!s.idle || busy}>
          {permissions ? (
            profiles.length ? (
              <PermissionChoices s={s} profiles={profiles} select={(id) => apply("profile", id)} />
            ) : (
              !error && <p>{canLoad ? "Loading permissions…" : "Permissions unavailable."}</p>
            )
          ) : (
            <div className="setting-group">{workspace}</div>
          )}
        </fieldset>
        {error && (
          <p role="alert" className="error">
            {error}
          </p>
        )}
      </Dialog>
    )
  }
  const reset = weeklyReset(s)
  return (
    <Dialog title="Session settings" className="grouped-sheet" close={close}>
      <fieldset className="settings" disabled={!s.idle || busy}>
        <div className="setting-group">
          <SettingField icon={Cpu} label="Model">
            {modelSelect}
          </SettingField>
          <SettingField icon={Brain} label="Reasoning effort">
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
          </SettingField>
          {s.commands.some((c) => c.name === "/plan") && (
            <SettingField icon={ClipboardList} label="Plan mode">
              <input type="checkbox" role="switch" checked={s.plan} onChange={() => apply("send", "/plan")} />
            </SettingField>
          )}
        </div>
        <div className="setting-group">
          <SettingField icon={Shield} label="Permissions">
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
                  {permissionModes.find((mode) => mode.id === p.id)?.mode || p.id}
                </option>
              ))}
            </select>
          </SettingField>
          {description && <small>{description}</small>}
          {workspace}
        </div>
        {s.commands.some((c) => c.name === "/goal") && (
          <div className="setting-group">
            <form
              className="option"
              onSubmit={(e) => {
                e.preventDefault()
                apply("send", "/goal " + goal)
              }}
            >
              <Target />
              <label className="grow">
                Goal
                <input
                  autoFocus={section === "goal"}
                  value={goal}
                  placeholder="Set a new objective"
                  onChange={(e) => setGoal(e.target.value)}
                />
              </label>
              <button disabled={!goal.trim()}>Set</button>
            </form>
            {s.goal && (
              <>
                <div className="option">
                  <Target />
                  <span className="grow">
                    {s.goal.state}
                    <small>{s.goal.text}</small>
                  </span>
                </div>
                <div className="buttons">
                  {["Pause", "Resume", "Clear"].map((op) => (
                    <button key={op} onClick={() => apply("send", "/goal " + op.toLowerCase())}>
                      {op}
                    </button>
                  ))}
                </div>
              </>
            )}
          </div>
        )}
      </fieldset>
      {error && (
        <p role="alert" className="error">
          {error}
        </p>
      )}
      <SettingDetails
        items={{
          "Approval policy": s.approval,
          Account: accountLabel(s),
          Provider: s.provider,
          "Context used": percent(s.context),
          "Weekly usage": percent(s.weekly),
          ...(reset && { "Weekly reset": reset }),
        }}
      />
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
  return (
    <>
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
