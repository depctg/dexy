import { Minimize2 } from "lucide-react"
import { ActivityTime, Working } from "./ActivityProgress"
import type { Message } from "./types"

export function Compression({ m, compact }: { m: Extract<Message, { kind: "detail" }>; compact?: boolean }) {
  const running = m.status === "running"
  const label = running
    ? "Compressing context"
    : m.status === "completed"
      ? "Compressed context"
      : m.title + " " + m.status
  if (compact) return label
  return (
    <div className="activity-event">
      {running ? (
        <Working>{label}</Working>
      ) : (
        <>
          <Minimize2 size={16} />
          {label}
        </>
      )}
      <ActivityTime running={running} start={m.start} elapsed={m.duration} />
    </div>
  )
}
