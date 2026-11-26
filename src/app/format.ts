import { formatUnits, parseUnits } from 'viem'

export function fmtAmount(value: bigint | undefined, decimals: number, maxFraction = 4): string {
  if (value === undefined) return '\u2014'
  const [whole, frac = ''] = formatUnits(value, decimals).split('.')
  const trimmed = frac.slice(0, maxFraction).replace(/0+$/, '')
  return `${Number(whole).toLocaleString('en-US')}${trimmed ? `.${trimmed}` : ''}`
}

/** Parses a user-typed decimal. Returns undefined for blank, malformed or zero input. */
export function parseAmount(input: string, decimals: number): bigint | undefined {
  const text = input.trim()
  if (!/^\d*\.?\d*$/.test(text) || text === '' || text === '.') return undefined
  try {
    const value = parseUnits(text, decimals)
    return value > 0n ? value : undefined
  } catch {
    return undefined
  }
}

export function shortAddr(address: string): string {
  return `${address.slice(0, 6)}\u2026${address.slice(-4)}`
}

export function fmtDuration(seconds: number): string {
  const days = seconds / 86400
  if (days >= 1) return `${Number.isInteger(days) ? days : days.toFixed(1)} day${days === 1 ? '' : 's'}`
  const hours = Math.max(1, Math.round(seconds / 3600))
  return `${hours} hour${hours === 1 ? '' : 's'}`
}

export function fmtDate(ts: number | bigint): string {
  return new Date(Number(ts) * 1000).toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' })
}

export function fmtCountdown(seconds: number): string {
  if (seconds <= 0) return 'now'
  const d = Math.floor(seconds / 86400)
  const h = Math.floor((seconds % 86400) / 3600)
  const m = Math.floor((seconds % 3600) / 60)
  if (d > 0) return `${d}d ${h}h`
  if (h > 0) return `${h}h ${m}m`
  return `${Math.max(1, m)}m`
}

export const fmtPercent = (bps: number) => `${(bps / 100).toFixed(bps % 100 === 0 ? 0 : 1)}%`

/** Random 32-byte invite code created in the browser. */
export function randomCode(): `0x${string}` {
  const bytes = new Uint8Array(32)
  crypto.getRandomValues(bytes)
  return `0x${Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('')}`
}

export const isCode = (value: string): value is `0x${string}` => /^0x[0-9a-fA-F]{64}$/.test(value)
