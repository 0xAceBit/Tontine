import { useSyncExternalStore } from 'react'
import { useAccount } from 'wagmi'
import { isAddress, zeroAddress, type Address } from 'viem'

/**
 * "View with an address" mode, for wallets that cannot connect to a website, such as a Binance Agentic Wallet.
 * The address is public data and is used only to read. Nothing here can sign, log in or hold a session:
 * it lives in this tab's session storage and disappears when the tab closes.
 */
export interface ViewerState {
  address?: Address
  chainId: 56 | 97
}

const KEY = 'tontine:viewer'

function read(): ViewerState {
  try {
    const raw = typeof sessionStorage === 'undefined' ? null : sessionStorage.getItem(KEY)
    if (raw) {
      const v = JSON.parse(raw) as { address?: string; chainId?: number }
      if (v.address && isAddress(v.address, { strict: false }) && (v.chainId === 56 || v.chainId === 97)) {
        return { address: v.address, chainId: v.chainId }
      }
    }
  } catch {
    /* ignore unreadable storage */
  }
  return { chainId: 56 }
}

let state: ViewerState = read()
const listeners = new Set<() => void>()

function emit(next: ViewerState) {
  state = next
  try {
    if (next.address) sessionStorage.setItem(KEY, JSON.stringify(next))
    else sessionStorage.removeItem(KEY)
  } catch {
    /* storage can be unavailable */
  }
  listeners.forEach((l) => l())
}

/** Returns an error message when the text is not a usable address, otherwise undefined. Names are not accepted. */
export function checkViewerAddress(text: string): string | undefined {
  const t = text.trim()
  if (!t) return 'Paste your wallet address.'
  if (!isAddress(t, { strict: false })) return 'That is not a wallet address. It starts with 0x and has 42 characters. Names are not searched.'
  if (t.toLowerCase() === zeroAddress) return 'That address cannot be used.'
  return undefined
}

export function setViewer(address: string, chainId: 56 | 97) {
  emit({ address: address.trim() as Address, chainId })
}

export function clearViewer() {
  emit({ chainId: state.chainId })
}

function subscribe(l: () => void) {
  listeners.add(l)
  return () => listeners.delete(l)
}

export function useViewer(): ViewerState {
  return useSyncExternalStore(subscribe, () => state, () => state)
}

/** True when no wallet is connected and a viewing address is set. Transactions are then handed to the user's own agent. */
export function useIsViewerMode(): boolean {
  const { isConnected } = useAccount()
  const viewer = useViewer()
  return !isConnected && Boolean(viewer.address)
}
