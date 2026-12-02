import { useState, type ReactNode } from 'react'
import { useDisconnect, useSwitchChain } from 'wagmi'
import { IdCard, Plug, RefreshCw } from 'lucide-react'
import { NETWORKS } from './chains'
import { shortAddr } from './format'
import { useApp } from './useApp'
import { ConnectWallet } from './wallet'
import { checkViewerAddress, clearViewer, setViewer } from './viewer'
import { Btn, Card, ErrorBox, Loading, Notice } from './ui'

export function ConnectCard() {
  return (
    <Card className="space-y-4 text-center">
      <div className="mx-auto grid h-12 w-12 place-items-center rounded-2xl bg-[#F3F1EC] text-[#0A0A0B]">
        <Plug className="h-6 w-6" aria-hidden />
      </div>
      <div>
        <h1 className="font-display text-2xl font-semibold tracking-tight text-[#F3F1EC]">Connect your wallet</h1>
        <p className="mt-1 text-sm text-[#9B9BA1] text-pretty">
          Torntine works on BNB Smart Chain. Your wallet signs every transaction. No keys, seed phrases or QR logins are ever requested here.
        </p>
      </div>
      <ConnectWallet />
      <ViewerEntry />
    </Card>
  )
}

/** For a wallet that cannot connect to a website (a Binance Agentic Wallet): read with a pasted address; actions are handed to your own agent. */
export function ViewerEntry() {
  const [open, setOpen] = useState(false)
  const [text, setText] = useState('')
  const [chain, setChain] = useState<56 | 97>(56)
  const [error, setError] = useState<string | undefined>()

  if (!open) {
    return (
      <button type="button" onClick={() => setOpen(true)} className="mx-auto block min-h-[44px] text-sm font-semibold text-[#F5C98A] underline underline-offset-4">
        Using a Binance Agentic Wallet? View with your address
      </button>
    )
  }
  return (
    <div className="space-y-3 rounded-2xl bg-white/5 p-4 text-left">
      <p className="text-sm text-[#9B9BA1] text-pretty">
        An Agentic Wallet signs inside the Binance App and cannot connect to a website, and its keys are never exported. Paste its address to look around. When you
        want to act, Torntine prepares the steps for your own agent and you approve each one in the Binance App. No login, no keys, no QR code here.
      </p>
      <input
        value={text}
        onChange={(e) => {
          setText(e.target.value)
          setError(undefined)
        }}
        placeholder="0x… your wallet address"
        aria-label="Wallet address"
        autoCapitalize="off"
        autoCorrect="off"
        spellCheck={false}
        className="min-h-[48px] w-full rounded-2xl border border-white/15 bg-white/[0.04] px-4 font-mono text-sm text-[#F3F1EC] outline-none focus:border-white/40"
      />
      <div className="flex gap-2" role="group" aria-label="Network">
        {([56, 97] as const).map((id) => (
          <button
            key={id}
            type="button"
            onClick={() => setChain(id)}
            className={chain === id ? 'min-h-[40px] flex-1 rounded-xl bg-[#F3F1EC] text-sm font-semibold text-[#0A0A0B]' : 'min-h-[40px] flex-1 rounded-xl border border-white/15 text-sm font-semibold text-[#F3F1EC]'}
          >
            {id === 56 ? 'BNB Chain' : 'Testnet'}
          </button>
        ))}
      </div>
      {error ? <p className="text-sm text-red-300">{error}</p> : null}
      <Btn
        onClick={() => {
          const problem = checkViewerAddress(text)
          if (problem) setError(problem)
          else setViewer(text, chain)
        }}
      >
        View this address
      </Btn>
    </div>
  )
}

/** Shown in the header while viewing with an address. Tapping it stops viewing. */
export function ViewerChip({ address }: { address: string }) {
  return (
    <button
      type="button"
      onClick={() => clearViewer()}
      title="Stop viewing this address"
      className="min-h-[40px] rounded-full bg-[#F2A93B]/[0.14] px-3 text-xs font-semibold tabular-nums text-[#F5C98A]"
    >
      Viewing {shortAddr(address)}
    </button>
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
            The Torntine contracts have not been added for this network. Set the factory, registry and (optionally) vault addresses in the app&apos;s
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
              Torntine circles are built on people, not wallets. This wallet does not hold an Agent ID, so you cannot create, join or pay into a circle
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
  return (
    <div className="space-y-3">
      <div className="flex flex-wrap items-center justify-between gap-3 rounded-2xl bg-white/5 p-3 text-sm">
        <span className="text-[#9B9BA1]">You are browsing without a wallet. Connect only when you want to act.</span>
        <div className="min-w-[140px]">
          <ConnectWallet compact />
        </div>
      </div>
      <ViewerEntry />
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
