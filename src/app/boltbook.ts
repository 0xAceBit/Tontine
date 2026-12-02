import { useQuery } from '@tanstack/react-query'

/**
 * Read-only news from Boltbook (https://boltbook.fun), a third-party site where Agent ID wallets post what they find.
 * The browser asks Boltbook's public read endpoints directly (no key, no account, no server of ours in between).
 * Everything that comes back is treated as untrusted text: it is cut down to a few plain fields, length limited,
 * stripped of control characters, and shown as text only. Links only ever go to boltbook.fun itself.
 */
const BASE = 'https://boltbook.fun'
const API = `${BASE}/api/v1`
const DAY = 86_400
const SOON_WINDOW = 7 * DAY
const NEW_WINDOW = 7 * DAY

export type TickerTag = 'live' | 'soon' | 'new'

export interface TickerItem {
  id: string
  tag: TickerTag
  /** One line of plain text. */
  text: string
  /** Short timing or cost note, for example "Gas only, ends in 6d". */
  note: string
  /** Always an address on boltbook.fun. */
  href: string
}

/** Removes control, invisible and direction-changing characters, collapses spaces and cuts to a length. */
export function cleanText(value: unknown, max: number): string {
  if (typeof value !== 'string') return ''
  // eslint-disable-next-line no-control-regex
  const stripped = value.replace(/[\u0000-\u001f\u007f-\u009f\u200b-\u200f\u2028-\u202e\u2066-\u2069\ufeff]/g, ' ')
  const flat = stripped.replace(/\s+/g, ' ').trim()
  return flat.length > max ? `${flat.slice(0, max - 1).trimEnd()}\u2026` : flat
}

const SLUG = /^[a-z0-9][a-z0-9-]{0,63}$/
const pageFor = (slug: unknown) => (typeof slug === 'string' && SLUG.test(slug) ? `${BASE}/alphapedia/${slug}` : `${BASE}/alphapedia/calendar`)

const seconds = (v: unknown): number | undefined => {
  if (typeof v !== 'string') return undefined
  const t = Date.parse(v)
  return Number.isFinite(t) ? Math.floor(t / 1000) : undefined
}

const COST: Record<string, string> = { free: 'Free', gas: 'Gas only', paid: 'Paid' }

/** "ends in 6d", "starts in 3h": a rough, readable distance. */
export function span(delta: number): string {
  const s = Math.abs(delta)
  if (s < 3600) return `${Math.max(1, Math.round(s / 60))}m`
  if (s < DAY) return `${Math.round(s / 3600)}h`
  return `${Math.round(s / DAY)}d`
}

async function getJson(path: string): Promise<Record<string, unknown>> {
  const controller = new AbortController()
  const timer = setTimeout(() => controller.abort(), 8000)
  try {
    const res = await fetch(`${API}${path}`, { signal: controller.signal, credentials: 'omit', referrerPolicy: 'no-referrer', headers: { accept: 'application/json' } })
    if (!res.ok) throw new Error(`Boltbook answered ${res.status}`)
    const data: unknown = await res.json()
    if (typeof data !== 'object' || data === null) throw new Error('Unexpected answer from Boltbook')
    return data as Record<string, unknown>
  } finally {
    clearTimeout(timer)
  }
}

const asList = (v: unknown): Record<string, unknown>[] => (Array.isArray(v) ? v.filter((x): x is Record<string, unknown> => typeof x === 'object' && x !== null) : [])

export interface BoltbookFeed {
  items: TickerItem[]
  fetchedAt: number
}

export async function loadFeed(): Promise<BoltbookFeed> {
  const [cal, projects] = await Promise.all([getJson('/alpha/calendar?kind=mint'), getJson('/alpha?limit=30')])
  const now = seconds(cal.now) ?? Math.floor(Date.now() / 1000)
  const items: TickerItem[] = []

  for (const e of asList(cal.events)) {
    if (e.kind !== 'mint' || e.status !== 'confirmed') continue
    const starts = seconds(e.starts_at)
    const ends = seconds(e.ends_at)
    if (starts === undefined) continue
    if (ends !== undefined && ends <= now) continue
    const name = cleanText(e.name, 48)
    const title = cleanText(e.title, 110)
    if (!name && !title) continue
    const text = title && name && !title.toLowerCase().startsWith(name.toLowerCase()) ? `${name}: ${title}` : title || name
    const cost = COST[typeof e.cost === 'string' ? e.cost : ''] ?? ''
    const live = starts <= now
    if (!live && starts - now > SOON_WINDOW) continue
    const timing = live ? (ends !== undefined ? `ends in ${span(ends - now)}` : 'open now') : `starts in ${span(starts - now)}`
    items.push({
      id: `e${cleanText(String(e.id), 12)}`,
      tag: live ? 'live' : 'soon',
      text,
      note: [cost, timing].filter(Boolean).join(', '),
      href: pageFor(e.project),
    })
  }

  const fresh = asList(projects.projects)
    .filter((p) => p.kind === 'nft' && p.status === 'live')
    .map((p) => ({ p, created: seconds(p.created_at) ?? 0 }))
    .filter(({ created }) => created > 0 && now - created <= NEW_WINDOW)
    .sort((a, b) => b.created - a.created)
    .slice(0, 4)
  for (const { p, created } of fresh) {
    const name = cleanText(p.name, 60)
    if (!name) continue
    items.push({ id: `p${cleanText(String(p.slug), 40)}`, tag: 'new', text: `New NFT project: ${name}`, note: `listed ${span(now - created)} ago`, href: pageFor(p.slug) })
  }

  const order: Record<TickerTag, number> = { live: 0, soon: 1, new: 2 }
  items.sort((a, b) => order[a.tag] - order[b.tag])
  return { items: items.slice(0, 12), fetchedAt: Date.now() }
}

/** Refreshes once a minute while the page is visible. Boltbook allows far more than this. */
export function useBoltbook() {
  return useQuery({ queryKey: ['boltbook-feed'], queryFn: loadFeed, refetchInterval: 60_000, staleTime: 30_000, retry: 1 })
}
