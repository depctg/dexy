import { useEffect, useRef, useState, type ReactNode, type ComponentType } from "react"
import { X } from "lucide-react"
import { useSwipe } from "./useSwipe"
import { duration, type Session } from "./types"

// Use the same flex, grid and container rules as the pending content.
export function Placeholder({ className }: { className: string }) {
  return <div className={className + " placeholder"} aria-hidden="true" />
}

export function Icon({
  icon: Glyph,
  label,
  action,
  disabled = false,
  active,
  className = "",
}: {
  icon: ComponentType<{ size: number }>
  label: string
  action: () => void
  disabled?: boolean
  active?: boolean
  className?: string
}) {
  return (
    <button
      type="button"
      className={"icon " + className + (active ? " active" : "")}
      disabled={disabled}
      onClick={action}
      aria-label={label}
      aria-pressed={active}
      title={label}
    >
      <Glyph size={19} />
    </button>
  )
}

export function Dialog({
  title,
  children,
  close,
  className,
  actions,
}: {
  title: string
  children: ReactNode
  actions?: ReactNode
  close: () => void
  className?: string
}) {
  const ref = useRef<HTMLDialogElement>(null)
  const swipe = useSwipe(className === "choice-sheet" && { down: close })
  useEffect(() => {
    const el = ref.current!
    el.showModal()
    return () => el.close()
  }, [])
  return (
    <dialog aria-label={title} ref={ref} onCancel={close} closedby="any" className={className}>
      <section tabIndex={-1}>
        <header {...swipe}>
          <strong>{title}</strong>
          <div className="sheet-actions">
            <Icon icon={X} label="Close" action={close} />
            {actions}
          </div>
        </header>
        <div className="sheet">{children}</div>
      </section>
    </dialog>
  )
}

export const accountLabel = (s?: Session) => s?.account || "No account"

export function SettingField({
  icon: Glyph,
  label,
  children,
}: {
  icon: ComponentType<{ size: number }>
  label: string
  children: ReactNode
}) {
  return (
    <label className="option">
      <Glyph size={20} />
      <span className="grow">{label}</span>
      {children}
    </label>
  )
}

export function SettingDetails({ items }: { items: Record<string, string | undefined> }) {
  return (
    <dl className="setting-group">
      {Object.entries(items).map(([label, value]) => (
        <div className="option" key={label}>
          <dt>{label}</dt>
          <dd>{value || "—"}</dd>
        </div>
      ))}
    </dl>
  )
}

export function Timer({ start, minimum = 0 }: { start?: number; minimum?: number }) {
  const [now, setNow] = useState(Date.now)
  useEffect(() => {
    if (!start) return
    const id = setInterval(() => setNow(Date.now()), 1000)
    return () => clearInterval(id)
  }, [start])
  return start ? duration(Math.max(minimum, now / 1000 - start)) : null
}
