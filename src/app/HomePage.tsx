import { useMemo } from 'react'
import { useReadContracts } from 'wagmi'
import type { Address } from 'viem'
import { ArrowRight, CirclePlus, Layers, Link2 } from 'lucide-react'
import { circleAbi } from './abi'
import { Activity } from './Activity'
import { useScan } from './events'
import { eventsOf } from './events-abi'
import { shortAddr } from './format'
import { useApp } from './useApp'
import { useMyCircles } from './useMine'
import { Card, Empty, ErrorBox, Label, Link, Loading, Skeleton } from './ui'

const FEED_EVENTS = eventsOf(circleAbi, ['Joined', 'Left', 'Contributed', 'DefaultCovered', 'Claimed', 'BondWithdrawn', 'ShortfallRepaid', 'TopUpClaimed'])

function phase(started: boolean, finalized: boolean, joined: number, count: number, round: number): string {
  if (finalized) return 'Finished'
  if (!started) return `Waiting for members (${joined} of ${count})`
  return `Round ${Math.min(round + 1, count)} of ${count}`
}

export function HomePage() {
  const app = useApp()
  const net = app.net
  const me = app.address as Address
  const mine = useMyCircles(net, me)

  const states = useReadContracts({
    allowFailure: true,
    contracts: mine.circles.map((c) => ({ abi: circleAbi, address: c, functionName: 'state' as const, chainId: net?.chainId })),
    query: { enabled: mine.circles.length > 0, refetchInterval: 20_000 },
  })

  const feed = useScan(
    net,
    ['home-feed', me, mine.circles.join(',')],
    net && mine.circles.length > 0 ? { address: mine.circles, events: FEED_EVENTS } : undefined,
  )
  const myRows = useMemo(
    () => (feed.data?.logs ?? []).filter((l) => typeof l.args.member === 'string' && l.args.member.toLowerCase() === me.toLowerCase()),
    [feed.data, me],
  )

  return (
    <div className="space-y-6">
      <div>
        <Label>Welcome back</Label>
        <h1 className="font-display text-3xl font-semibold tracking-[-0.03em] text-balance">Your circles</h1>
        <p className="mt-1 text-sm text-[#9B9BA1] text-pretty">Savings circles tied to your Agent ID. Every payment is a transaction you sign yourself.</p>
      </div>

      <div className="grid grid-cols-3 gap-3">
        <Link to="/create" className="flex flex-col items-center gap-2 rounded-2xl bg-[#F3F1EC] px-2 py-4 text-center text-xs font-semibold text-[#0A0A0B]">
          <CirclePlus className="h-5 w-5" aria-hidden /> Create
        </Link>
        <Link to="/join" className="flex flex-col items-center gap-2 rounded-2xl bg-white/[0.05] px-2 py-4 text-center text-xs font-semibold">
          <Link2 className="h-5 w-5" aria-hidden /> Join with link
        </Link>
        <Link to="/stack" className="flex flex-col items-center gap-2 rounded-2xl bg-white/[0.05] px-2 py-4 text-center text-xs font-semibold">
          <Layers className="h-5 w-5" aria-hidden /> Stack BNB
        </Link>
      </div>

      <section className="space-y-3" aria-label="My circles">
        <h2 className="font-display text-lg font-semibold">My circles</h2>
        {mine.isLoading ? (
          <div className="space-y-2">
            <Skeleton className="h-16" />
            <Skeleton className="h-16" />
          </div>
        ) : mine.error ? (
          <ErrorBox message="Could not read your circles from the network." onRetry={mine.refetch} />
        ) : mine.circles.length === 0 ? (
          <Empty
            title="No circles yet"
            action={
              <Link to="/create" className="inline-flex rounded-full bg-[#F3F1EC] px-4 py-2 text-sm font-semibold text-[#0A0A0B]">
                Create a circle
              </Link>
            }
          >
            Create one and share the invite link, or join with a link you were sent. There is no public list to browse.
          </Empty>
        ) : (
          <ul className="space-y-2">
            {mine.circles.map((c, i) => {
              const st = states.data?.[i]
              const s = st?.status === 'success' ? (st.result as { started: boolean; finalized: boolean; joined: number; memberCount: number; currentRound: number }) : undefined
              return (
                <li key={c}>
                  <Link to={`/circle/${c}`} className="flex items-center justify-between gap-3 rounded-2xl bg-white/[0.05] p-4">
                    <div className="min-w-0">
                      <p className="font-medium">{shortAddr(c)}</p>
                      <p className="text-xs text-[#9B9BA1]">{s ? phase(s.started, s.finalized, s.joined, s.memberCount, s.currentRound) : states.isLoading ? 'Loading' : 'Status unavailable'}</p>
                    </div>
                    <ArrowRight className="h-4 w-4 shrink-0 text-[#9B9BA1]" aria-hidden />
                  </Link>
                </li>
              )
            })}
          </ul>
        )}
        {mine.partial ? <p className="text-xs text-[#9B9BA1]">Showing recent history only: this network has no deployment block set.</p> : null}
      </section>

      <section className="space-y-3" aria-label="Activity">
        <h2 className="font-display text-lg font-semibold">Your activity</h2>
        {mine.circles.length === 0 ? (
          <Card>
            <p className="text-sm text-[#9B9BA1]">Your joins, payments and claims will show here.</p>
          </Card>
        ) : feed.isLoading ? (
          <Loading label="Reading onchain activity" />
        ) : (
          <Activity net={net!} logs={myRows} loading={false} error={feed.error} partial={feed.data?.partial} symbol="stablecoin" retry={() => void feed.refetch()} />
        )}
      </section>
    </div>
  )
}
