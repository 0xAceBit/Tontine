import { useState } from 'react'
import { useReadContracts } from 'wagmi'
import { genesisAbi } from './abi'
import { ViewerEntry } from './Gate'
import { TxFlow, type FlowStep } from './TxFlow'
import { useApp } from './useApp'
import { useWriter } from './writer'
import { ConnectWallet } from './wallet'
import { Btn, Card, ExternalA, Label, Loading, Notice } from './ui'
import { addressUrl } from './chains'

const DATA_JSON = 'data:application/json;base64,'
const DATA_SVG = /^data:image\/svg\+xml;base64,[A-Za-z0-9+/=]+$/

/** Reads the image out of the contract's own metadata. Only a base64 SVG data address of sensible size is accepted. */
export function imageOf(uri: unknown): string | undefined {
  if (typeof uri !== 'string' || !uri.startsWith(DATA_JSON)) return undefined
  try {
    const json = JSON.parse(atob(uri.slice(DATA_JSON.length))) as { image?: unknown }
    const image = json.image
    return typeof image === 'string' && image.length < 40_000 && DATA_SVG.test(image) ? image : undefined
  } catch {
    return undefined
  }
}

export const when = (seconds: number) => new Date(seconds * 1000).toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' })

const REASONS: Record<number, string> = {
  1: 'Minting has not opened yet.',
  2: 'The mint window has ended.',
  3: 'All 50 pieces are minted.',
  5: 'This wallet does not hold an Agent ID, so it cannot mint.',
}

/** Torntine's own free collection: 50 pieces, one per Agent ID wallet. Gas only. */
export function GenesisCard() {
  const app = useApp()
  const net = app.net
  const genesis = net?.genesis
  const me = app.address
  const write = useWriter()
  const [flow, setFlow] = useState<{ steps: FlowStep[] } | undefined>()

  const core = useReadContracts({
    allowFailure: true,
    query: { enabled: Boolean(genesis), refetchInterval: 15_000 },
    contracts: genesis && net
      ? [
          { abi: genesisAbi, address: genesis, functionName: 'totalMinted', chainId: net.chainId },
          { abi: genesisAbi, address: genesis, functionName: 'MAX_SUPPLY', chainId: net.chainId },
          { abi: genesisAbi, address: genesis, functionName: 'START_TIME', chainId: net.chainId },
          { abi: genesisAbi, address: genesis, functionName: 'END_TIME', chainId: net.chainId },
        ]
      : [],
  })
  const mine = useReadContracts({
    allowFailure: true,
    query: { enabled: Boolean(genesis && me), refetchInterval: 15_000 },
    contracts: genesis && net && me
      ? [
          { abi: genesisAbi, address: genesis, functionName: 'canMint', args: [me], chainId: net.chainId },
          { abi: genesisAbi, address: genesis, functionName: 'mintedId', args: [me], chainId: net.chainId },
        ]
      : [],
  })

  const minted = core.data?.[0]?.status === 'success' ? Number(core.data[0].result) : undefined
  const max = core.data?.[1]?.status === 'success' ? Number(core.data[1].result) : 50
  const start = core.data?.[2]?.status === 'success' ? Number(core.data[2].result) : undefined
  const end = core.data?.[3]?.status === 'success' ? Number(core.data[3].result) : 0
  const can = mine.data?.[0]?.status === 'success' ? (mine.data[0].result) : undefined
  const myId = mine.data?.[1]?.status === 'success' ? Number(mine.data[1].result) : 0

  const showId = myId > 0 ? myId : minted !== undefined && minted < max ? minted + 1 : undefined
  const art = useReadContracts({
    allowFailure: true,
    query: { enabled: Boolean(genesis && showId), staleTime: 60_000 },
    contracts: genesis && net && showId ? [{ abi: genesisAbi, address: genesis, functionName: myId > 0 ? 'tokenURI' : 'previewURI', args: [BigInt(showId)], chainId: net.chainId }] : [],
  })
  const image = imageOf(art.data?.[0]?.status === 'success' ? art.data[0].result : undefined)

  if (!net || !genesis) {
    return (
      <Card className="space-y-2">
        <Label>Tontine Genesis</Label>
        <h2 className="font-display text-xl font-semibold text-[#F3F1EC]">50 pieces for early Agent ID holders</h2>
        <p className="text-sm text-[#9B9BA1] text-pretty">
          A free collection for wallets that hold an Agent ID. One piece per wallet, you pay only network gas. The mint opens here once the collection is live.
        </p>
      </Card>
    )
  }

  const reason = can ? can[1] : undefined
  const canMintNow = Boolean(me && can?.[0])

  function review() {
    if (!genesis || !net) return
    const nextId = minted !== undefined ? minted + 1 : undefined
    setFlow({
      steps: [
        {
          title: 'Mint your Tontine Genesis piece',
          lines: [
            { label: 'Funds that move', value: 'None. You pay only the network fee.', kind: 'info' },
            { label: 'Price', value: 'Free. Torntine sets no price.', kind: 'info' },
            { label: 'You receive', value: `One Tontine Genesis NFT${nextId ? `, next in line is #${nextId} of ${max}` : ''}. Your number is fixed when the transaction confirms.`, kind: 'in' },
            { label: 'Limit', value: 'One piece per wallet. First come first served.', kind: 'info' },
            { label: 'After minting', value: 'The NFT is yours and can be transferred. No promised use, price or outcome.', kind: 'info' },
          ],
          run: () => write({ abi: genesisAbi, address: genesis, functionName: 'mint', chainId: net.chainId }),
        },
      ],
    })
  }

  return (
    <Card className="space-y-4">
      <div>
        <Label>Tontine Genesis</Label>
        <h2 className="mt-1 font-display text-2xl font-semibold tracking-[-0.02em] text-[#F3F1EC]">50 pieces for early Agent ID holders</h2>
        <p className="mt-1 text-sm text-[#9B9BA1] text-pretty">
          Free to mint, you pay only network gas. One piece per wallet, while pieces last. The art lives inside the contract. Tradable, with no price set by Torntine.
        </p>
      </div>

      <div className="grid grid-cols-[132px_1fr] items-center gap-4">
        <div className="aspect-square overflow-hidden rounded-2xl bg-black/40">
          {image ? <img src={image} alt={showId ? `Tontine Genesis piece ${showId}` : 'Tontine Genesis piece'} className="h-full w-full" /> : <div className="grid h-full place-items-center text-xs text-[#9B9BA1]">{core.isLoading ? 'Loading' : 'No piece'}</div>}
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
          <p className="text-sm text-[#9B9BA1]">Connect a wallet, or view with your Agentic Wallet address, to check whether you can mint.</p>
          <ConnectWallet />
          <ViewerEntry />
        </div>
      ) : reason === 4 || myId > 0 ? (
        <Notice title="You have your piece">
          This wallet minted piece #{myId || '?'}. It is yours to keep or transfer.
        </Notice>
      ) : canMintNow ? (
        <div className="space-y-2">
          <Btn onClick={review}>Mint for free</Btn>
          {app.mode === 'viewer' ? <p className="text-xs text-[#9B9BA1]">You are viewing with an address, so this hands the mint to your own agent and you approve it in the Binance App.</p> : null}
        </div>
      ) : (
        <Notice title="Not available for this wallet">{reason !== undefined ? (REASONS[reason] ?? 'Not available right now.') : 'Could not check this wallet. Try again in a moment.'}</Notice>
      )}

      <p className="text-xs text-[#9B9BA1] text-pretty">
        A piece carries no promised use, price or outcome and may be worth nothing. Check the contract before you mint:{' '}
        <ExternalA href={addressUrl(net, genesis)}>view on BscScan</ExternalA>.
      </p>

      {flow ? (
        <TxFlow
          net={net}
          title="Mint a Tontine Genesis piece"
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
