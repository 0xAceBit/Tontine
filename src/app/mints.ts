import { useEffect, useState } from 'react'
import { isAddress, type Address } from 'viem'

/**
 * Mint tracker data. Entries are things you add yourself, plus an optional JSON feed you configure.
 * Everything is treated as untrusted text: it is cut down to a few plain fields, length-limited and
 * never rendered as markup. Nothing here can build or send a transaction.
 */
export interface Mint {
  id: string
  name: string
  website?: string
  contract?: Address
  /** Unix seconds. */
  whitelistOpens?: number
  whitelistCloses?: number
  mintStarts?: number
  note?: string
  source: 'you' | 'feed'
}

const KEY = 'tontine:mints:v1'
const MAX_TEXT = 80
const MAX_NOTE = 240

const clean = (value: unknown, max: number): string =>
  typeof value === 'string' ? value.replace(/[\u0000-\u001f\u007f<>]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, max) : ''

/** Only plain https links are kept. */
export function safeUrl(value: unknown): string | undefined {
  if (typeof value !== 'string') return undefined
  try {
    const url = new URL(value.trim())
    return url.protocol === 'https:' ? url.toString() : undefined
  } catch {
    return undefined
  }
}

/** Accepts unix seconds, unix milliseconds or an ISO date, and returns unix seconds. */
function toSeconds(value: unknown): number | undefined {
  if (typeof value === 'number' && Number.isFinite(value)) return value > 1e12 ? Math.floor(value / 1000) : Math.floor(value)
  if (typeof value === 'string' && value.trim()) {
    const t = Date.parse(value)
    if (Number.isFinite(t)) return Math.floor(t / 1000)
  }
  return undefined
}

export function sanitizeMint(raw: Record<string, unknown>, source: Mint['source'], index: number): Mint | undefined {
  const name = clean(raw.name ?? raw.title ?? raw.collection, MAX_TEXT)
  if (!name) return undefined
  const contractRaw = raw.contract ?? raw.address
  const contract = typeof contractRaw === 'string' && isAddress(contractRaw) ? (contractRaw) : undefined
  const id = typeof raw.id === 'string' && /^[\w-]{1,64}$/.test(raw.id) ? raw.id : `${source}-${index}-${name.toLowerCase().replace(/\W+/g, '-').slice(0, 40)}`
  return {
    id,
    name,
    website: safeUrl(raw.website ?? raw.url ?? raw.link),
    contract,
    whitelistOpens: toSeconds(raw.whitelistOpens ?? raw.whitelist_opens ?? raw.whitelistStart),
    whitelistCloses: toSeconds(raw.whitelistCloses ?? raw.whitelist_closes ?? raw.whitelistEnd),
    mintStarts: toSeconds(raw.mintStarts ?? raw.mint_starts ?? raw.mintStart ?? raw.mintAt),
    note: clean(raw.note ?? raw.description, MAX_NOTE) || undefined,
    source,
  }
}

export function loadMints(): Mint[] {
  try {
    const parsed: unknown = JSON.parse(localStorage.getItem(KEY) ?? '[]')
    if (!Array.isArray(parsed)) return []
    return parsed.flatMap((item, i) => {
      const m = item && typeof item === 'object' ? sanitizeMint(item as Record<string, unknown>, 'you', i) : undefined
      return m ? [m] : []
    })
  } catch {
    return []
  }
}

export function saveMints(mints: Mint[]): void {
  try {
    localStorage.setItem(KEY, JSON.stringify(mints.filter((m) => m.source === 'you').slice(0, 200)))
  } catch {
    // Storage can be unavailable in private browsing. Tracking then lasts for this visit only.
  }
}

export const feedUrl = (): string | undefined => safeUrl((import.meta.env as Record<string, string | undefined>).VITE_MINT_FEED_URL)

/** Loads the optional feed. Accepts a bare array or an object with `items` or `projects`. */
export function useMintFeed() {
  const url = feedUrl()
  const [state, setState] = useState<{ items: Mint[]; loading: boolean; error?: string; fetchedAt?: number }>({ items: [], loading: Boolean(url) })
  useEffect(() => {
    if (!url) return
    const controller = new AbortController()
    const timer = window.setTimeout(() => controller.abort(), 15_000)
    fetch(url, { signal: controller.signal, credentials: 'omit', referrerPolicy: 'no-referrer' })
      .then(async (res) => {
        if (!res.ok) throw new Error(`The feed answered with status ${res.status}.`)
        const body: unknown = await res.json()
        const list = Array.isArray(body) ? body : body && typeof body === 'object' ? ((body as Record<string, unknown>).items ?? (body as Record<string, unknown>).projects) : undefined
        if (!Array.isArray(list)) throw new Error('The feed is not in a format Torntine understands.')
        const items = list.slice(0, 100).flatMap((it, i) => (it && typeof it === 'object' ? [sanitizeMint(it as Record<string, unknown>, 'feed', i)] : [])).filter((m): m is Mint => Boolean(m))
        setState({ items, loading: false, fetchedAt: Math.floor(Date.now() / 1000) })
      })
      .catch((e: unknown) => setState({ items: [], loading: false, error: e instanceof Error ? e.message : 'Could not load the feed.' }))
      .finally(() => window.clearTimeout(timer))
    return () => {
      controller.abort()
      window.clearTimeout(timer)
    }
  }, [url])
  return { ...state, url }
}

export type MintPhase = 'upcoming' | 'whitelist' | 'between' | 'live' | 'ended' | 'unscheduled'

/** The next moment that matters for this mint, in unix seconds, or undefined when nothing is ahead. */
export function nextEvent(m: Mint, now: number): { at: number; label: string } | undefined {
  const events = [
    { at: m.whitelistOpens, label: 'Whitelist opens' },
    { at: m.whitelistCloses, label: 'Whitelist closes' },
    { at: m.mintStarts, label: 'Mint starts' },
  ].filter((e): e is { at: number; label: string } => typeof e.at === 'number' && e.at > now)
  return events.sort((a, b) => a.at - b.at)[0]
}

export function phaseOf(m: Mint, now: number): MintPhase {
  const { whitelistOpens: wo, whitelistCloses: wc, mintStarts: ms } = m
  if (wo === undefined && wc === undefined && ms === undefined) return 'unscheduled'
  if (ms !== undefined && now >= ms) return 'live'
  if (wo !== undefined && now >= wo && (wc === undefined || now < wc)) return 'whitelist'
  if (wc !== undefined && now >= wc) return ms !== undefined ? 'between' : 'ended'
  return 'upcoming'
}

const icsStamp = (s: number) => new Date(s * 1000).toISOString().replace(/[-:]/g, '').replace(/\.\d{3}/, '')
const icsText = (v: string) => v.replace(/[\\;,]/g, (c) => `\\${c}`).replace(/\n/g, ' ')

/** A calendar file with one event per scheduled moment. Times are stored in UTC. */
export function buildIcs(m: Mint): string {
  const events: Array<{ at: number; end: number; title: string }> = []
  if (m.whitelistOpens !== undefined) events.push({ at: m.whitelistOpens, end: m.whitelistCloses ?? m.whitelistOpens + 3600, title: `${m.name}: whitelist` })
  if (m.mintStarts !== undefined) events.push({ at: m.mintStarts, end: m.mintStarts + 3600, title: `${m.name}: mint starts` })
  const lines = ['BEGIN:VCALENDAR', 'VERSION:2.0', 'PRODID:-//Torntine//Mint tracker//EN', 'CALSCALE:GREGORIAN']
  events.forEach((e, i) => {
    lines.push(
      'BEGIN:VEVENT',
      `UID:${m.id}-${i}@tontine`,
      `DTSTAMP:${icsStamp(Math.floor(Date.now() / 1000))}`,
      `DTSTART:${icsStamp(e.at)}`,
      `DTEND:${icsStamp(e.end)}`,
      `SUMMARY:${icsText(e.title)}`,
      `DESCRIPTION:${icsText(`Third-party mint. Verify the project and contract yourself. ${m.website ?? ''}`)}`,
      'BEGIN:VALARM',
      'TRIGGER:-PT15M',
      'ACTION:DISPLAY',
      'DESCRIPTION:Starting in 15 minutes',
      'END:VALARM',
      'END:VEVENT',
    )
  })
  lines.push('END:VCALENDAR')
  return lines.join('\r\n')
}
