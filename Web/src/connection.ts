import type { Call, Update } from "./types"

export class Connection {
  private next = 0
  private pending = new Map<number, { resolve: (data: never) => void; reject: (error: Error) => void }>()
  readonly ws: WebSocket
  constructor(update: (value: Update) => void, ready: () => void, lost: () => void) {
    const url = new URL("/ws", location.href)
    url.protocol = location.protocol === "https:" ? "wss:" : "ws:"
    this.ws = new WebSocket(url)
    this.ws.onopen = ready
    this.ws.onmessage = ({ data }) => {
      const packet = JSON.parse(data)
      if (packet.event) return update(packet)
      const request = this.pending.get(packet.id)
      this.pending.delete(packet.id)
      if (packet.error) request?.reject(new Error(packet.error))
      else request?.resolve(packet.result as never)
    }
    this.ws.onclose = () => {
      for (const request of this.pending.values()) request.reject(new Error("Connection closed"))
      this.pending.clear()
      lost()
    }
  }
  call: Call = (op, fields) =>
    new Promise((resolve, reject) => {
      if (this.ws.readyState !== WebSocket.OPEN) return reject(new Error("Waiting for connection"))
      const id = ++this.next
      this.ws.send(JSON.stringify({ ...fields, op, id }))
      this.pending.set(id, { resolve, reject })
    })
}
