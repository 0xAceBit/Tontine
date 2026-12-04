import { useState } from 'react'
import { useReadContracts } from 'wagmi'
import type { Address } from 'viem'
import { toolzAbi, vaultAbi } from './abi'
import { addressUrl } from './chains'
import { eventsOf } from './events-abi'
import { useScan } from './events'
import { when } from './Genesis'
import { ViewerEntry } from './Gate'
import { shortAddr } from './format'
import { TxFlow, type FlowStep } from './TxFlow'
import { useApp } from './useApp'
import { useMyCircles } from './useMine'
import { Btn, Card, ExternalA, Label, Link, Loading, Notice } from './ui'
import { ConnectWallet } from './wallet'
import { useWriter } from './writer'

const FALLBACK_DESCRIPTION =
  'Toolz is a collection of 66 NFTs for wallets that are using Torntine. To mint, a wallet must currently be a member of a Torntine circle (opening a circle qualifies by also joining it) or currently own a Stack plan. One NFT per wallet, free to mint apart from network gas.'

/** The contract text ends with a promise-free closing; the card shows the eligibility part only. */
const CLOSING_FROM = ' Holders are intended to get access'

const BASE_REASONS: Record<number, string> = {
  1: 'Minting has not opened yet.',
  2: 'The mint window has ended.',
  3: 'All 66 pieces are minted.',
}

const MAX_CHECKS = 12
const DATA_JSON = 'data:application/json;base64,'
const DATA_IMAGE = /^data:image\/(webp|png|jpeg);base64,[A-Za-z0-9+/=]+$/

/** Reads the picture out of a Toolz metadata URI. Only an inline raster picture is accepted. */
function toolzImageOf(uri: unknown): string | undefined {
  if (typeof uri !== 'string' || !uri.startsWith(DATA_JSON)) return undefined
  try {
    const json = JSON.parse(atob(uri.slice(DATA_JSON.length))) as { image?: unknown }
    const image = json.image
    return typeof image === 'string' && image.length < 80_000 && DATA_IMAGE.test(image) ? image : undefined
  } catch {
    return undefined
  }
}

function Tick({ ok, children }: { ok: boolean | undefined; children: React.ReactNode }) {
  return (
    <li className="flex items-start gap-2 text-sm">
      <span className={ok ? 'mt-0.5 text-emerald-400' : 'mt-0.5 text-[#9B9BA1]'} aria-hidden>
        {ok ? '\u2713' : '\u25cb'}
      </span>
      <span className={ok ? 'text-[#F3F1EC]' : 'text-[#9B9BA1]'}>{children}</span>
    </li>
  )
}

/** Toolz: 66 pieces, one per wallet that is using Torntine. Gas only. No Agent ID needed. */
export function ToolzCard() {
  const app = useApp()
  const net = app.net
  const toolz = net?.toolz
  const me = app.address
  const write = useWriter()
  const [flow, setFlow] = useState<{ steps: FlowStep[] } | undefined>()

  const core = useReadContracts({
    allowFailure: true,
    query: { enabled: Boolean(toolz), refetchInterval: 15_000 },
    contracts: toolz && net
      ? [
          { abi: toolzAbi, address: toolz, functionName: 'totalMinted', chainId: net.chainId },
          { abi: toolzAbi, address: toolz, functionName: 'MAX_SUPPLY', chainId: net.chainId },
          { abi: toolzAbi, address: toolz, functionName: 'START_TIME', chainId: net.chainId },
          { abi: toolzAbi, address: toolz, functionName: 'END_TIME', chainId: net.chainId },
          { abi: toolzAbi, address: toolz, functionName: 'description', chainId: net.chainId },
        ]
      : [],
  })
  const mine = useReadContracts({
    allowFailure: true,
    query: { enabled: Boolean(toolz && me), refetchInterval: 15_000 },
    contracts: toolz && net && me
      ? [
          { abi: toolzAbi, address: toolz, functionName: 'canMintBase', args: [me], chainId: net.chainId },
          { abi: toolzAbi, address: toolz, functionName: 'mintedId', args: [me], chainId: net.chainId },
          { abi: toolzAbi, address: toolz, functionName: 'hasAccess', args: [me], chainId: net.chainId },
        ]
      : [],
  })

  // Find a proof: a circle this wallet is a member of, or any Stack plan it owns.
  const history = useMyCircles(net, me)
  const circleCandidates = history.circles.slice(0, MAX_CHECKS)
  const circleProofs = useReadContracts({
    allowFailure: true,
    query: { enabled: Boolean(toolz && me && circleCandidates.length > 0) },
    contracts: toolz && net && me ? circleCandidates.map((c) => ({ abi: toolzAbi, address: toolz, functionName: 'checkCircleProof' as const, args: [me, c] as const, chainId: net.chainId })) : [],
  })
  const circleIndex = circleProofs.data?.findIndex((r) => r.status === 'success' && r.result[0]) ?? -1
  const proofCircle: Address | undefined = circleIndex >= 0 ? circleCandidates[circleIndex] : undefined

  const plans = useScan(net, ['toolz-plans', me], net?.vault && me ? { address: net.vault, events: eventsOf(vaultAbi, ['PlanCreated']), args: { owner: me } } : undefined)
  const planCandidates = (plans.data?.logs ?? []).map((l) => l.args.planId as bigint).reverse().slice(0, MAX_CHECKS)
  const planProofs = useReadContracts({
    allowFailure: true,
    query: { enabled: Boolean(toolz && me && planCandidates.length > 0) },
    contracts: toolz && net && me ? planCandidates.map((p) => ({ abi: toolzAbi, address: toolz, functionName: 'checkPlanProof' as const, args: [me, p] as const, chainId: net.chainId })) : [],
  })
  const planIndex = planProofs.data?.findIndex((r) => r.status === 'success' && r.result[0]) ?? -1
  const proofPlan: bigint | undefined = planIndex >= 0 ? planCandidates[planIndex] : undefined

  const minted = core.data?.[0]?.status === 'success' ? Number(core.data[0].result) : undefined
  const max = core.data?.[1]?.status === 'success' ? Number(core.data[1].result) : 66
  const start = core.data?.[2]?.status === 'success' ? Number(core.data[2].result) : undefined
  const end = core.data?.[3]?.status === 'success' ? Number(core.data[3].result) : 0
  const onChainText = core.data?.[4]?.status === 'success' && typeof core.data[4].result === 'string' ? core.data[4].result : FALLBACK_DESCRIPTION
  const cut = onChainText.indexOf(CLOSING_FROM)
  const description = cut > 0 ? onChainText.slice(0, cut) : onChainText
  const base = mine.data?.[0]?.status === 'success' ? mine.data[0].result : undefined
  const myId = mine.data?.[1]?.status === 'success' ? Number(mine.data[1].result) : 0
  const holds = mine.data?.[2]?.status === 'success' ? Boolean(mine.data[2].result) : undefined

  const showId = myId > 0 ? myId : minted !== undefined && minted < max ? minted + 1 : undefined
  const art = useReadContracts({
    allowFailure: true,
    query: { enabled: Boolean(toolz && showId), staleTime: 60_000 },
    contracts: toolz && net && showId ? [{ abi: toolzAbi, address: toolz, functionName: myId > 0 ? 'tokenURI' : 'previewURI', args: [BigInt(showId)], chainId: net.chainId }] : [],
  })
  const image = toolzImageOf(art.data?.[0]?.status === 'success' ? art.data[0].result : undefined)

  if (!net || !toolz) {
    return (
      <Card className="space-y-2">
        <Label>Toolz</Label>
        <h2 className="font-display text-xl font-semibold text-[#F3F1EC]">66 pieces for wallets that are using Torntine</h2>
        <p className="text-sm text-[#9B9BA1] text-pretty">{FALLBACK_DESCRIPTION}</p>
        <p className="text-sm text-[#9B9BA1]">The mint opens here once the collection is live.</p>
      </Card>
    )
  }

  const baseOk = Boolean(base?.[0])
  const baseReason = base ? base[1] : undefined
  const proving = history.isLoading || plans.isLoading || circleProofs.isLoading || planProofs.isLoading
  const canMintNow = Boolean(me && baseOk && (proofCircle || proofPlan !== undefined))

  function review() {
    if (!toolz || !net) return
    const nextId = minted !== undefined ? minted + 1 : undefined
    const usingCircle = Boolean(proofCircle)
    const step: FlowStep = {
      title: 'Mint your Toolz piece',
      lines: [
        { label: 'Funds that move', value: 'None. You pay only the network fee.', kind: 'info' },
        { label: 'Price', value: 'Free. Torntine sets no price.', kind: 'info' },
        { label: 'Why you qualify', value: usingCircle && proofCircle ? `You are a member of circle ${shortAddr(proofCircle)}` : `You own Stack plan #${String(proofPlan)}`, kind: 'info' },
        { label: 'You receive', value: `One Toolz NFT${nextId ? `, next in line is #${nextId} of ${max}` : ''}. Your number is fixed when the transaction confirms.`, kind: 'in' },
        { label: 'Limit', value: 'One piece per wallet. First come first served.', kind: 'info' },
        { label: 'After minting', value: 'The NFT is yours and can be transferred. Planned access to premium features and AI tools follows whoever holds it, and is not guaranteed.', kind: 'info' },
      ],
      run: () =>
        usingCircle && proofCircle
          ? write({ abi: toolzAbi, address: toolz, functionName: 'mintWithCircle', args: [proofCircle], chainId: net.chainId })
          : write({ abi: toolzAbi, address: toolz, functionName: 'mintWithPlan', args: [proofPlan ?? 0n], chainId: net.chainId }),
    }
    setFlow({ steps: [step] })
  }

  return (
    <Card className="space-y-4">
      <div>
        <Label>Toolz</Label>
        <h2 className="mt-1 font-display text-2xl font-semibold tracking-[-0.02em] text-[#F3F1EC]">66 pieces for wallets that are using Torntine</h2>
        <p className="mt-1 text-sm text-[#9B9BA1] text-pretty">{description}</p>
        <p className="mt-1 text-sm text-[#9B9BA1] text-pretty">Holders are intended to get access to premium features and AI tools as they are added. Planned, not guaranteed.</p>
      </div>

      <div className="grid grid-cols-[132px_1fr] items-center gap-4">
        <div className="aspect-square overflow-hidden rounded-2xl bg-black/40">
          {image ? <img src={image} alt={showId ? `Toolz piece ${showId}` : 'Toolz piece'} className="h-full w-full" /> : <div className="grid h-full place-items-center text-xs text-[#9B9BA1]">{core.isLoading ? 'Loading' : 'No piece'}</div>}
        </div>
        <div className="space-y-2 text-sm">
          <p className="font-semibold tabular-nums text-[#F3F1EC]">{minted === undefined ? '...' : `${minted} of ${max} minted`}</p>
          <div className="h-2 overflow-hidden rounded-full bg-white/10" role="progressbar" aria-valuenow={minted ?? 0} aria-valuemin={0} aria-valuemax={max}>
            <div className="h-full rounded-full bg-[#F2A93B]" style={{ width: `${minted ? Math.min(100, (minted / max) * 100) : 0}%` }} />
          </div>
          <p className="text-xs text-[#9B9BA1]">{myId > 0 ? `Your piece: #${myId}` : showId ? `Next piece: #${showId}` : 'Sold out'}</p>
          <p className="text-xs text-[#9B9BA1]">
            {start ? `Opens ${when(start)}` : ''}
            {end ? ` \u00b7 closes ${when(end)}` : ''}
          </p>
        </div>
      </div>

      {core.isLoading ? <Loading label="Checking the mint" /> : null}

      {!me ? (
        <div className="space-y-3">
          <p className="text-sm text-[#9B9BA1]">Connect a wallet, or view with your Agentic Wallet address, to check whether you qualify.</p>
          <ConnectWallet />
          <ViewerEntry />
        </div>
      ) : myId > 0 || baseReason === 4 ? (
        <Notice title="You have your piece">
          This wallet minted piece #{myId || '?'}. It is yours to keep or transfer.{' '}
          {holds === false ? 'This wallet no longer holds it, so planned access is not linked to this wallet.' : ''}
        </Notice>
      ) : (
        <div className="space-y-3">
          <ul className="space-y-1.5" aria-label="How to qualify">
            <Tick ok={proofPlan !== undefined}>
              Owns a Stack plan{proofPlan === undefined ? <> (<Link to="/stack" className="underline">go to Stack</Link>)</> : ''}
            </Tick>
            <Tick ok={Boolean(proofCircle)}>
              A current member of a Torntine circle{!proofCircle ? <> (<Link to="/create" className="underline">create</Link> or <Link to="/join" className="underline">join</Link> one)</> : ''}
            </Tick>
          </ul>
          {proving ? <Loading label="Looking for your proof" /> : null}
          {canMintNow ? (
            <div className="space-y-2">
              <Btn onClick={review}>Mint for free</Btn>
              {app.mode === 'viewer' ? <p className="text-xs text-[#9B9BA1]">You are viewing with an address, so this hands the mint to your own agent and you approve it in the Binance App.</p> : null}
            </div>
          ) : baseReason !== undefined && baseReason !== 0 ? (
            <Notice title="Not available right now">{BASE_REASONS[baseReason] ?? 'Not available right now.'}</Notice>
          ) : !proving ? (
            <Notice title="Not yet">You need either a Stack plan or a membership in a circle. One is enough. Eligibility is checked when you mint.</Notice>
          ) : null}
        </div>
      )}

      <p className="text-xs text-[#9B9BA1] text-pretty">
        A piece promises no price or outcome and may be worth nothing. Planned features are not guaranteed, and access follows whoever holds the piece. Check the contract before you mint:{' '}
        <ExternalA href={addressUrl(net, toolz)}>view on BscScan</ExternalA>.
      </p>

      {flow ? (
        <TxFlow
          net={net}
          title="Mint a Toolz piece"
          steps={flow.steps}
          onFinished={() => {
            void core.refetch()
            void mine.refetch()
          }}
          onClose={() => {
            setFlow(undefined)
            void core.refetch()
            void mine.refetch()
            void art.refetch()
          }}
        />
      ) : null}
    </Card>
  )
}
