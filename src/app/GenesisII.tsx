import { useState } from 'react'
import { useReadContracts } from 'wagmi'
import type { Address } from 'viem'
import { circleAbi, genesis2Abi, vaultAbi } from './abi'
import { addressUrl } from './chains'
import { eventsOf } from './events-abi'
import { useScan } from './events'
import { imageOf, when } from './Genesis'
import { ViewerEntry } from './Gate'
import { shortAddr } from './format'
import { TxFlow, type FlowStep } from './TxFlow'
import { useApp } from './useApp'
import { useMyCircles } from './useMine'
import { Btn, Card, ExternalA, Label, Link, Loading, Notice } from './ui'
import { ConnectWallet } from './wallet'
import { useWriter } from './writer'

/** The same sentence is stored in the contract, shown on BscScan and in every piece. This copy is only a fallback. */
const CLOSING_SENTENCE = ' It is a collectible with no promised use, price or outcome.'

const FALLBACK_DESCRIPTION =
  'Tontine Genesis II is a collection of 200 NFTs for Agent ID wallets that have used Torntine. A wallet qualifies when it has completed at least one Stack BNB purchase from a plan it owns, or is currently a member of at least one Torntine circle (opening a circle qualifies by also joining it). One NFT per wallet. Free to mint apart from network gas.'

const BASE_REASONS: Record<number, string> = {
  1: 'Minting has not opened yet.',
  2: 'The mint window has ended.',
  3: 'All 200 pieces are minted.',
  5: 'This wallet does not hold an Agent ID, so it cannot mint.',
}

const MAX_CHECKS = 12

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

/** Tontine Genesis II: 200 pieces, one per Agent ID wallet that has used Torntine. Gas only. */
export function GenesisIICard() {
  const app = useApp()
  const net = app.net
  const genesis = net?.genesis2
  const me = app.address
  const write = useWriter()
  const [flow, setFlow] = useState<{ steps: FlowStep[] } | undefined>()

  const core = useReadContracts({
    allowFailure: true,
    query: { enabled: Boolean(genesis), refetchInterval: 15_000 },
    contracts: genesis && net
      ? [
          { abi: genesis2Abi, address: genesis, functionName: 'totalMinted', chainId: net.chainId },
          { abi: genesis2Abi, address: genesis, functionName: 'MAX_SUPPLY', chainId: net.chainId },
          { abi: genesis2Abi, address: genesis, functionName: 'START_TIME', chainId: net.chainId },
          { abi: genesis2Abi, address: genesis, functionName: 'END_TIME', chainId: net.chainId },
          { abi: genesis2Abi, address: genesis, functionName: 'description', chainId: net.chainId },
        ]
      : [],
  })
  const mine = useReadContracts({
    allowFailure: true,
    query: { enabled: Boolean(genesis && me), refetchInterval: 15_000 },
    contracts: genesis && net && me
      ? [
          { abi: genesis2Abi, address: genesis, functionName: 'canMintBase', args: [me], chainId: net.chainId },
          { abi: genesis2Abi, address: genesis, functionName: 'mintedId', args: [me], chainId: net.chainId },
        ]
      : [],
  })

  // Find a proof: a circle this wallet is a member of, or a plan it owns with at least one purchase.
  const history = useMyCircles(net, me)
  const circleCandidates = history.circles.slice(0, MAX_CHECKS)
  const circleProofs = useReadContracts({
    allowFailure: true,
    query: { enabled: Boolean(genesis && me && circleCandidates.length > 0) },
    contracts: genesis && net && me ? circleCandidates.map((c) => ({ abi: genesis2Abi, address: genesis, functionName: 'checkCircleProof' as const, args: [me, c] as const, chainId: net.chainId })) : [],
  })
  const circleIndex = circleProofs.data?.findIndex((r) => r.status === 'success' && r.result[0]) ?? -1
  const proofCircle: Address | undefined = circleIndex >= 0 ? circleCandidates[circleIndex] : undefined

  const plans = useScan(net, ['g2-plans', me], net?.vault && me ? { address: net.vault, events: eventsOf(vaultAbi, ['PlanCreated']), args: { owner: me } } : undefined)
  const planCandidates = (plans.data?.logs ?? []).map((l) => l.args.planId as bigint).reverse().slice(0, MAX_CHECKS)
  const planProofs = useReadContracts({
    allowFailure: true,
    query: { enabled: Boolean(genesis && me && planCandidates.length > 0) },
    contracts: genesis && net && me ? planCandidates.map((p) => ({ abi: genesis2Abi, address: genesis, functionName: 'checkPlanProof' as const, args: [me, p] as const, chainId: net.chainId })) : [],
  })
  const planIndex = planProofs.data?.findIndex((r) => r.status === 'success' && r.result[0]) ?? -1
  const proofPlan: bigint | undefined = planIndex >= 0 ? planCandidates[planIndex] : undefined

  const minted = core.data?.[0]?.status === 'success' ? Number(core.data[0].result) : undefined
  const max = core.data?.[1]?.status === 'success' ? Number(core.data[1].result) : 200
  const start = core.data?.[2]?.status === 'success' ? Number(core.data[2].result) : undefined
  const end = core.data?.[3]?.status === 'success' ? Number(core.data[3].result) : 0
  const onChainText = core.data?.[4]?.status === 'success' && typeof core.data[4].result === 'string' ? core.data[4].result : FALLBACK_DESCRIPTION
  // The card shows the eligibility text without the closing disclaimer sentence; the contract's own text is unchanged.
  const description = onChainText.replace(CLOSING_SENTENCE, '')
  const base = mine.data?.[0]?.status === 'success' ? mine.data[0].result : undefined
  const myId = mine.data?.[1]?.status === 'success' ? Number(mine.data[1].result) : 0

  const showId = myId > 0 ? myId : minted !== undefined && minted < max ? minted + 1 : undefined
  const art = useReadContracts({
    allowFailure: true,
    query: { enabled: Boolean(genesis && showId), staleTime: 60_000 },
    contracts: genesis && net && showId ? [{ abi: genesis2Abi, address: genesis, functionName: myId > 0 ? 'tokenURI' : 'previewURI', args: [BigInt(showId)], chainId: net.chainId }] : [],
  })
  const image = imageOf(art.data?.[0]?.status === 'success' ? art.data[0].result : undefined)

  if (!net || !genesis) {
    return (
      <Card className="space-y-2">
        <Label>Tontine Genesis II</Label>
        <h2 className="font-display text-xl font-semibold text-[#F3F1EC]">200 pieces for wallets that have used Torntine</h2>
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
    if (!genesis || !net) return
    const nextId = minted !== undefined ? minted + 1 : undefined
    const usingCircle = Boolean(proofCircle)
    const step: FlowStep = {
      title: 'Mint your Tontine Genesis II piece',
      lines: [
        { label: 'Funds that move', value: 'None. You pay only the network fee.', kind: 'info' },
        { label: 'Price', value: 'Free. Torntine sets no price.', kind: 'info' },
        { label: 'Why you qualify', value: usingCircle && proofCircle ? `You are a member of circle ${shortAddr(proofCircle)}` : `Your Stack plan #${String(proofPlan)} has a completed purchase`, kind: 'info' },
        { label: 'You receive', value: `One Tontine Genesis II NFT${nextId ? `, next in line is #${nextId} of ${max}` : ''}. Your number is fixed when the transaction confirms.`, kind: 'in' },
        { label: 'Limit', value: 'One piece per wallet. First come first served.', kind: 'info' },
        { label: 'After minting', value: 'The NFT is yours and can be transferred. No promised use, price or outcome.', kind: 'info' },
      ],
      run: () =>
        usingCircle && proofCircle
          ? write({ abi: genesis2Abi, address: genesis, functionName: 'mintWithCircle', args: [proofCircle], chainId: net.chainId })
          : write({ abi: genesis2Abi, address: genesis, functionName: 'mintWithPlan', args: [proofPlan ?? 0n], chainId: net.chainId }),
    }
    setFlow({ steps: [step] })
  }

  return (
    <Card className="space-y-4">
      <div>
        <Label>Tontine Genesis II</Label>
        <h2 className="mt-1 font-display text-2xl font-semibold tracking-[-0.02em] text-[#F3F1EC]">200 pieces for wallets that have used Torntine</h2>
        <p className="mt-1 text-sm text-[#9B9BA1] text-pretty">{description}</p>
      </div>

      <div className="grid grid-cols-[132px_1fr] items-center gap-4">
        <div className="aspect-square overflow-hidden rounded-2xl bg-black/40">
          {image ? <img src={image} alt={showId ? `Tontine Genesis II piece ${showId}` : 'Tontine Genesis II piece'} className="h-full w-full" /> : <div className="grid h-full place-items-center text-xs text-[#9B9BA1]">{core.isLoading ? 'Loading' : 'No piece'}</div>}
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
        <Notice title="You have your piece">This wallet minted piece #{myId || '?'}. It is yours to keep or transfer.</Notice>
      ) : (
        <div className="space-y-3">
          <ul className="space-y-1.5" aria-label="How to qualify">
            <Tick ok={base ? baseReason !== 5 : undefined}>Holds an Agent ID</Tick>
            <Tick ok={proofPlan !== undefined}>
              Completed a Stack BNB purchase from a plan you own{proofPlan === undefined ? <> (<Link to="/stack" className="underline">go to Stack</Link>)</> : ''}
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
          ) : baseReason !== undefined && baseReason !== 0 && baseReason !== 5 ? (
            <Notice title="Not available right now">{BASE_REASONS[baseReason] ?? 'Not available right now.'}</Notice>
          ) : !proving ? (
            <Notice title="Not yet">You need either a completed Stack purchase or a membership in a circle. One is enough. Eligibility is checked when you mint.</Notice>
          ) : null}
        </div>
      )}

      <p className="text-xs text-[#9B9BA1] text-pretty">
        A piece carries no promised use, price or outcome and may be worth nothing. Check the contract before you mint:{' '}
        <ExternalA href={addressUrl(net, genesis)}>view on BscScan</ExternalA>.
      </p>

      {flow ? (
        <TxFlow
          net={net}
          title="Mint a Tontine Genesis II piece"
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
