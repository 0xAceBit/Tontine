import type { Address } from 'viem'

const SAVED = 'tontine:circles'
const key = (chainId: number, circle: string) => `tontine:invite:${chainId}:${circle.toLowerCase()}`

/** The creator's invite code stays on this device only. The chain stores just its hash. */
export function saveInvite(chainId: number, circle: Address, code: string): void {
  try {
    localStorage.setItem(key(chainId, circle), code)
  } catch {
    // storage unavailable
  }
}

export function loadInvite(chainId: number, circle: string): string | undefined {
  try {
    return localStorage.getItem(key(chainId, circle)) ?? undefined
  } catch {
    return undefined
  }
}

/** Circles this browser has opened. Convenience only: it is not a directory and holds no names. */
export function rememberCircle(chainId: number, circle: string): void {
  try {
    const all = JSON.parse(localStorage.getItem(SAVED) ?? '{}') as Record<string, string[]>
    const list = new Set((all[String(chainId)] ?? []).map((a) => a.toLowerCase()))
    list.add(circle.toLowerCase())
    all[String(chainId)] = [...list]
    localStorage.setItem(SAVED, JSON.stringify(all))
  } catch {
    // storage unavailable
  }
}

export function rememberedCircles(chainId: number): Address[] {
  try {
    const all = JSON.parse(localStorage.getItem(SAVED) ?? '{}') as Record<string, string[]>
    return (all[String(chainId)] ?? []) as Address[]
  } catch {
    return []
  }
}
