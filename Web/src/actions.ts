import { createContext } from "react"
import type { Call, FileRef, Row } from "./types"

export const Actions = createContext<{
  call: Call
  copy: (text: string) => Promise<boolean>
  share: (text: string, title?: string) => Promise<void>
  preview: (file: FileRef) => void
  locked: boolean
  view: number
  canFollowUp: boolean
  edit?: (row: Row) => void
  error: (message: string) => void
}>(null!)
