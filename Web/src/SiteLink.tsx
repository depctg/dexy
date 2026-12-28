import type { WebAction } from "./types"

export function siteURL(text?: string) {
  if (!text || !/^https:\/\/\S+$/i.test(text)) return
  try {
    const url = new URL(text)
    if (!url.username && !url.password) return url
  } catch {
    // Leave malformed destinations as plain text.
  }
}

export function SiteLink({ site, actions }: { site: string; actions: WebAction[] }) {
  for (const action of actions) {
    // Older snapshots include page URLs in the summary but no search result paths.
    const url = siteURL(
      action.siteURLs
        ? action.siteURLs[site]
        : action.sites.includes(site)
          ? action.summary?.split("\n", 1)[0]
          : undefined,
    )
    if (url?.hostname === site)
      return (
        <a href={url.href} target="_blank" rel="noopener noreferrer">
          {site}
        </a>
      )
  }
  return <>{site}</>
}
