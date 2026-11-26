import type { ReactNode } from 'react'
import { useConnect, useConnectors, useDisconnect, useSwitchChain } from 'wagmi'
import { IdCard, Plug, RefreshCw } from 'lucide-react'
import { NETWORKS } from './chains'
import { shortAddr } from './format'
import { useApp } from './useApp'
import { Btn, Card, ErrorBox, Loading, Notice } from './ui'

export function ConnectCard() {
  const connectors = useConnectors()
  const { connect, isPending, error } = useConnect()
  const hasWallet = typeof window !== 'undefined' && Boolean((window as { ethereum?: unknown }).ethereum)
  const connector = connectors[0]
  return (
    <Card className="space-y-4 text-center">
      <div className="mx-auto grid h-12 w-12 place-items-center rounded-2xl bg-[#F3F1EC] text-[#0A0A0B]">
        <Plug className="h-6 w-6" aria-hidden />
      </div>
      <div>
        <h1 className="font-display text-2xl font-semibold tracking-tight text-[#F3F1EC]">Connect your wallet</h1>
        <p className="mt-1 text-sm text-[#9B9BA1] text-pretty">
          Tontine works on BNB Smart Chain. Your wallet signs every transaction. No keys, seed phrases or QR logins are ever requested here.
        </p>
      </div>
      {hasWallet && connector ? (
        <Btn busy={isPending} onClick={() => connect({ connector })}>
          Connect wallet
        </Btn>
      ) : (
        <Notice title="No wallet found">Open this page inside Binance Wallet or another browser wallet, then reload.</Notice>
      )}
      {error ? <p className="text-sm text-red-300">{error.message}</p> : null}
    </Card>
  )
}

export function WalletChip({ address }: { address: string }) {
  const { disconnect } = useDisconnect()
  return (
    <button
      type="button"
      onClick={() => disconnect()}
      title="Disconnect"
      className="min-h-[40px] rounded-full bg-white/[0.05] px-3 text-xs font-semibold tabular-nums text-[#F3F1EC] shadow-sm"
    >
      {shortAddr(address)}
    </button>
  )
}

function SwitchNetwork() {
  const { switchChain, isPending, error } = useSwitchChain()
  return (
    <Card className="space-y-3">
      <h1 className="font-display text-xl font-semibold text-[#F3F1EC]">Switch to BNB Smart Chain</h1>
      <p className="text-sm text-[#9B9BA1]">This app only runs on BNB Smart Chain (56) and its testnet (97).</p>
      {Object.values(NETWORKS).map((n) => (
        <Btn key={n.chainId} variant={n.testnet ? 'ghost' : 'primary'} busy={isPending} onClick={() => switchChain({ chainId: n.chainId })}>
          {n.name} ({n.chainId})
        </Btn>
      ))}
      {error ? <p className="text-sm text-red-300">{error.message}</p> : null}
    </Card>
  )
}

function GateBlock({ app }: { app: ReturnType<typeof useApp> }) {
  switch (app.gate) {
    case 'disconnected':
      return <ConnectCard />
    case 'wrong-network':
      return <SwitchNetwork />
    case 'not-configured':
      return (
        <Card className="space-y-3">
          <h1 className="font-display text-xl font-semibold text-[#F3F1EC]">Not set up on {app.net?.name} yet</h1>
          <p className="text-sm text-[#9B9BA1] text-pretty">
            The Tontine contracts have not been added for this network. Set the factory, registry and (optionally) vault addresses in the app&apos;s
            environment, then reload. Contract addresses are never guessed.
          </p>
          <SwitchNetwork />
        </Card>
      )
    case 'checking':
      return <Loading label="Checking your Agent ID" />
    case 'error':
      return <ErrorBox message="Could not read your Agent ID. Check your connection." onRetry={app.retry} />
    case 'no-agent':
      return (
        <Card className="space-y-4 text-center">
          <div className="mx-auto grid h-12 w-12 place-items-center rounded-2xl bg-[#F2A93B]/[0.14] text-[#F5C98A]">
            <IdCard className="h-6 w-6" aria-hidden />
          </div>
          <div>
            <h1 className="font-display text-2xl font-semibold tracking-tight text-[#F3F1EC]">Claim your Agent ID in Binance Wallet</h1>
            <p className="mt-2 text-sm text-[#9B9BA1] text-pretty">
              Tontine circles are built on people, not wallets. This wallet does not hold an Agent ID, so you cannot create, join or pay into a circle
              yet. Claim your Agent ID in Binance Wallet, then come back and check again.
            </p>
          </div>
          <Btn variant="ghost" onClick={app.retry}>
            <RefreshCw className="h-4 w-4" aria-hidden /> Check again
          </Btn>
        </Card>
      )
    default:
      return null
  }
}

/** Slim "browsing without a wallet" banner shown above pages that can be read first. */
function BrowseBanner() {
  const connectors = useConnectors()
  const { connect, isPending } = useConnect()
  const connector = connectors[0]
  const hasWallet = typeof window !== 'undefined' && Boolean((window as { ethereum?: unknown }).ethereum)
  return (
    <div className="flex flex-wrap items-center justify-between gap-3 rounded-2xl bg-white/5 p-3 text-sm">
      <span className="text-[#9B9BA1]">You are browsing without a wallet. Connect only when you want to act.</span>
      {hasWallet && connector ? (
        <Btn variant="ghost" busy={isPending} onClick={() => connect({ connector })} className="!min-h-[40px] !px-4">
          Connect wallet
        </Btn>
      ) : (
        <span className="text-xs text-[#9B9BA1]">Open in a wallet browser to connect.</span>
      )}
    </div>
  )
}

/** Strict gate: shows a screen instead of the page until a wallet with an Agent ID is ready. For personal pages. */
export function Gate({ children }: { children: ReactNode }) {
  const app = useApp()
  const block = GateBlock({ app })
  return block ? block : <>{children}</>
}

/** Soft gate: the page always shows; a notice explains what is needed before you can act. */
export function SoftGate({ children }: { children: ReactNode }) {
  const app = useApp()
  const block = app.gate === 'disconnected' ? <BrowseBanner /> : GateBlock({ app })
  return (
    <div className="space-y-6">
      {block}
      {children}
    </div>
  )
}
