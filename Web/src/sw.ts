/// <reference lib="webworker" />
import { cleanupOutdatedCaches, precacheAndRoute } from "workbox-precaching"

declare const self: ServiceWorkerGlobalScope & {
  __WB_MANIFEST: Array<{ url: string; revision: string | null }>
}
// Vite supplies only public build artifacts. Sessions and resource bytes stay off disk.
precacheAndRoute(self.__WB_MANIFEST)
cleanupOutdatedCaches()
// Workbox finishes precaching before activation. Each window decides when it can reload.
self.skipWaiting()
self.addEventListener("activate", (event) => {
  event.waitUntil(Promise.all([caches.delete("dexy-shell-1"), self.clients.claim()]))
})
self.addEventListener("notificationclick", (event) => {
  event.notification.close()
  event.waitUntil(
    self.clients.matchAll({ type: "window" }).then((all) => all[0]?.focus() || self.clients.openWindow("/")),
  )
})
