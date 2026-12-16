import { useEffect, useRef, useState, type ReactNode, type ComponentType } from "react"
import { X } from "lucide-react"
import { duration } from "./types"

export function Icon({
  icon: Glyph,
  label,
  action,
  disabled = false,
  active = false,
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
}: {
  title: string
  children: ReactNode
  close: () => void
  className?: string
}) {
  const ref = useRef<HTMLDialogElement>(null)
  useEffect(() => {
    const el = ref.current!
    el.showModal()
    return () => el.close()
  }, [])
  return (
    <dialog aria-label={title} ref={ref} onCancel={close} closedby="any" className={className}>
      <section>
        <header>
          <strong>{title}</strong>
          <Icon icon={X} label="Close" action={close} />
        </header>
        <div className="sheet">{children}</div>
      </section>
    </dialog>
  )
}

export function Timer({ start }: { start?: number }) {
  const [now, setNow] = useState(Date.now)
  useEffect(() => {
    if (!start) return
    const id = setInterval(() => setNow(Date.now()), 1000)
    return () => clearInterval(id)
  }, [start])
  return start ? duration(now / 1000 - start) : null
}
