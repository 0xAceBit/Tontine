import { useState } from 'react'
import { Pause, Play } from 'lucide-react'
import { clsx } from 'clsx'
import { useReadContracts } from 'wagmi'
import { genesisAbi, genesis2Abi } from './abi'
import { NETWORKS } from './chains'
import { Reveal } from './motion'
import { Link } from './ui'

interface Announcement {
  id: string
  tag: string
  tone: 'open' | 'new'
  text: string
}

const TONE = {
  open: 'bg-emerald-400/15 text-emerald-300',
  new: 'bg-[#F2A93B]/15 text-[#F5C98A]',
} as const

/**
 * A moving strip on the landing page that tells new visitors about the two Genesis mints. The pieces-minted
 * counts are read straight from the contracts when they can be; the rest is fixed text. It needs no wallet.
 */
export function MintAnnouncement() {
  const net = NETWORKS[56]
  const [paused, setPaused] = useState(false)

  const reads = useReadContracts({
    allowFailure: true,
    query: { enabled: Boolean(net.genesis && net.genesis2), refetchInterval: 60_000, staleTime: 30_000 },
    contracts:
      net.genesis && net.genesis2
        ? [
            { abi: genesisAbi, address: net.genesis, functionName: 'totalMinted', chainId: net.chainId },
            { abi: genesis2Abi, address: net.genesis2, functionName: 'totalMinted', chainId: net.chainId },
          ]
        : [],
  })
  const first = reads.data?.[0]?.status === 'success' ? Number(reads.data[0].result) : undefined
  const second = reads.data?.[1]?.status === 'success' ? Number(reads.data[1].result) : undefined

  const firstFull = first !== undefined && first >= 50
  const secondFull = second !== undefined && second >= 200
  const unsorted: Announcement[] = [
    {
      id: 'g1',
      tag: firstFull ? 'FULL' : 'MINT OPEN',
      tone: firstFull ? 'new' : 'open',
      text: firstFull
        ? 'Tontine Genesis is fully minted: all 50 pieces have an owner.'
        : `Tontine Genesis: 50 NFTs for Agent ID wallets. Free to mint, you pay only network gas.${first !== undefined ? ` ${first} of 50 minted.` : ''}`,
    },
    {
      id: 'g2',
      tag: secondFull ? 'FULL' : 'MINT OPEN',
      tone: secondFull ? 'new' : 'open',
      text: secondFull
        ? 'Tontine Genesis II is fully minted: all 200 pieces have an owner.'
        : `Tontine Genesis II: 200 NFTs for wallets that have used Torntine, with a Stack purchase or a circle membership. Free to mint.${second !== undefined ? ` ${second} of 200 minted.` : ''}`,
    },
    {
      id: 'new',
      tag: 'NEW HERE',
      tone: 'new',
      text: 'Open the Mints page, connect or view your Agent ID wallet, and mint. One piece per wallet, first come first served.',
    },
  ]

  // Collections that are still open come first; a sold-out one moves to the end.
  const items = [...unsorted].sort((a, b) => Number(a.tag === 'FULL') - Number(b.tag === 'FULL'))

  // The same pace whatever the length of the text.
  const duration = `${Math.max(36, items.reduce((n, i) => n + i.text.length, 0) / 9)}s`

  return (
    <Reveal>
      <section aria-label="Ongoing NFT mints" className="mx-auto max-w-6xl px-5 md:px-8">
        <div className="flex items-stretch gap-3 rounded-2xl border border-white/10 bg-white/[0.04] p-2">
          <div className="flex shrink-0 items-center gap-2 rounded-xl bg-white/5 px-3 text-xs font-semibold uppercase tracking-[0.14em] text-[#F3F1EC]">
            <span className="relative flex h-2 w-2" aria-hidden="true">
              <span className="absolute inline-flex h-full w-full animate-ping rounded-full bg-emerald-400/70 motion-reduce:hidden" />
              <span className="relative inline-flex h-2 w-2 rounded-full bg-emerald-400" />
            </span>
            Ongoing mint
          </div>

          <div className="ticker-viewport min-w-0 flex-1 py-2">
            <div className={clsx('ticker-track', paused && 'ticker-paused')} style={{ animationDuration: duration }}>
              {[0, 1].map((copy) => (
                <div key={copy} className="flex shrink-0 items-center" aria-hidden={copy === 1 ? true : undefined}>
                  {items.map((item) => (
                    <Link
                      key={`${copy}-${item.id}`}
                      to="/mints"
                      tabIndex={copy === 1 ? -1 : undefined}
                      className="mr-10 inline-flex shrink-0 items-center gap-2 text-sm text-[#F3F1EC] hover:underline focus-visible:underline"
                    >
                      <span className={clsx('rounded-full px-2 py-0.5 text-[10px] font-semibold tracking-wide', TONE[item.tone])}>{item.tag}</span>
                      <span>{item.text}</span>
                    </Link>
                  ))}
                </div>
              ))}
            </div>
          </div>

          <button
            type="button"
            onClick={() => setPaused((p) => !p)}
            aria-pressed={paused}
            aria-label={paused ? 'Resume the moving announcement' : 'Pause the moving announcement'}
            className="flex shrink-0 items-center gap-1.5 rounded-xl px-3 text-xs font-medium text-[#9B9BA1] hover:bg-white/5 hover:text-[#F3F1EC]"
          >
            {paused ? <Play className="h-3.5 w-3.5" aria-hidden="true" /> : <Pause className="h-3.5 w-3.5" aria-hidden="true" />}
            <span className="hidden sm:inline">{paused ? 'Play' : 'Pause'}</span>
          </button>
        </div>
      </section>
    </Reveal>
  )
}
