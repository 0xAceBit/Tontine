import { useEffect, useRef, useState } from 'react'
import { useConnect, useConnectors } from 'wagmi'
import type { Connector } from 'wagmi'
import { Btn, Notice } from './ui'

/**
 * Wallet detection that keeps working when a wallet injects itself late (common in in-app browsers).
 * It re-checks every half second for a few seconds, listens for wallets that announce themselves
 * (EIP-6963, handled by wagmi), and returns only the connectors that really have a provider.
 */
export function useAvailableConnectors(): { connectors: Connector[]; settled: boolean } {
  const all = useConnectors()
  const [uids, setUids] = useState<string[]>([])
  const [settled, setSettled] = useState(false)
  const allRef = useRef(all)

  useEffect(() => {
    allRef.current = all
    const run = { alive: true, ticks: 0 }
    const check = async () => {
      const found: string[] = []
      for (const c of allRef.current) {
        try {
          if (await c.getProvider()) found.push(c.uid)
        } catch {
          /* provider not ready */
        }
      }
      if (!run.alive) return
      setUids((prev) => (prev.length === found.length && prev.every((u, i) => u === found[i]) ? prev : found))
      run.ticks += 1
      if (run.ticks >= 8) setSettled(true)
    }
    void check()
    const timer = setInterval(() => {
      if (run.ticks >= 8) {
        clearInterval(timer)
        return
      }
      void check()
    }, 500)
    return () => {
      run.alive = false
      clearInterval(timer)
    }
  }, [all])

  let list = all.filter((c) => uids.includes(c.uid))
  // The generic "injected" entry duplicates a named wallet when one is announced, so hide it then.
  if (list.some((c) => c.id !== 'injected')) list = list.filter((c) => c.id !== 'injected')
  return { connectors: list, settled }
}

/** One button that connects; offers a short list when more than one wallet is installed. */
export function ConnectWallet({ compact = false }: { compact?: boolean }) {
  const { connectors, settled } = useAvailableConnectors()
  const { connect, isPending, error, variables } = useConnect()
  const [open, setOpen] = useState(false)

  const label = compact ? 'Connect' : 'Connect wallet'
  const size = compact ? '!min-h-[40px] !w-auto !px-4 !text-sm' : ''

  if (connectors.length === 0) {
    if (!settled) {
      return (
        <Btn disabled className={size}>
          {compact ? 'Looking…' : 'Looking for your wallet…'}
        </Btn>
      )
    }
    return compact ? (
      <span className="text-xs text-[#9B9BA1]">No wallet found</span>
    ) : (
      <Notice title="No wallet found">
        Open this page inside Binance Wallet (its built-in browser) or in a browser with a wallet extension, then reload the page.
      </Notice>
    )
  }

  const pick = (connector: Connector) => {
    setOpen(false)
    connect({ connector })
  }

  return (
    <div className="space-y-2">
      <Btn
        busy={isPending}
        className={size}
        onClick={() => {
          if (connectors.length === 1) pick(connectors[0])
          else setOpen((o) => !o)
        }}
      >
        {label}
      </Btn>
      {open && connectors.length > 1 ? (
        <ul className="space-y-1 rounded-2xl border border-white/10 bg-[#141416] p-2">
          {connectors.map((c) => (
            <li key={c.uid}>
              <button
                type="button"
                onClick={() => pick(c)}
                className="flex min-h-[44px] w-full items-center gap-3 rounded-xl px-3 text-left text-sm font-semibold text-[#F3F1EC] hover:bg-white/5"
              >
                {c.icon ? <img src={c.icon} alt="" className="h-6 w-6 rounded" /> : null}
                {c.name}
              </button>
            </li>
          ))}
        </ul>
      ) : null}
      {error && variables ? <p className="text-sm text-red-300">{error.message.split('\n')[0]}</p> : null}
    </div>
  )
}
