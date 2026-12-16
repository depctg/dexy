import { useEffect, useRef, useState, type ReactNode, type ComponentType } from "react"
import { X } from "lucide-react"
import { duration } from "./types"

export function Icon({
  icon: Glyph,
  label,
  action,
  disabled = false,
  active = false,
}: {
  icon: ComponentType<{ size: number }>
  label: string
  action: () => void
  disabled?: boolean
  active?: boolean
}) {
  return (
    <button
      type="button"
      className={"icon " + (active ? "active" : "")}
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
}: {
  title: string
  children: ReactNode
  close: () => void
}) {
  const ref = useRef<HTMLDialogElement>(null)
  useEffect(() => {
    const el = ref.current!
    el.showModal()
    el.focus({ preventScroll: true })
    return () => el.close()
  }, [])
  return (
    <dialog
      aria-label={title}
      ref={ref}
      onCancel={close}
      onClick={(e) => {
        if (e.target === ref.current) close()
      }}
    >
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
    const id = setInterval(() => setNow(Date.now()), 1000)
    return () => clearInterval(id)
  }, [])
  return start ? duration(now / 1000 - start) : null
}
