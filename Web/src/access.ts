const signInPage = "/sign-in.html"

// WebSocket hides the HTTP upgrade response. Cloudflare Access returns 401
// for an expired AJAX session, or a login redirect for a new one.
export async function needsSignIn(signal: AbortSignal) {
  try {
    const response = await fetch(signInPage, {
      credentials: "same-origin",
      headers: { "X-Requested-With": "XMLHttpRequest" },
      redirect: "manual",
      cache: "no-store",
      signal: AbortSignal.any([signal, AbortSignal.timeout(5000)]),
    })
    return response.status === 401 || response.type === "opaqueredirect"
  } catch {
    // Network failures follow the normal WebSocket retry schedule.
    return false
  }
}

export function openSignIn() {
  // Keep user activation and let the gateway choose its identity provider.
  window.open(signInPage, "_blank", "popup,noopener")
}
