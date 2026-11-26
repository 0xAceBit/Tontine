import { useReadContracts } from 'wagmi'
import { registryAbi } from './abi'
import { Activity } from './Activity'
import { useScan, type LogRow } from './events'
import { eventsOf } from './events-abi'
import { fmtPercent, shortAddr } from './format'
import { useMyCircles, usePaymentCount } from './useMine'
import { useAgentName, useApp } from './useApp'
import { Card, Empty, ErrorBox, Label, Link, Loading, Notice, Stat } from './ui'

const REGISTRY_EVENTS = eventsOf(registryAbi, ['DefaultRecorded', 'ShortfallOpened', 'ShortfallResolved', 'CompletionRecorded'])

function describeRegistry(row: LogRow): string {
  switch (row.eventName) {
    case 'DefaultRecorded':
      return `A missed payment was recorded on your Agent ID (${String(row.args.defaults)} in total)`
    case 'ShortfallOpened':
      return 'A shortfall was opened: you cannot join new circles until it is repaid'
    case 'ShortfallResolved':
      return 'A shortfall was repaid and joining is open again'
    case 'CompletionRecorded':
      return `A circle finished cleanly (${String(row.args.completedCircles)} completed in total)`
    default:
      return row.eventName
  }
}

interface StatsT {
  completedCircles: number
  onTimeContributions: number
  defaults: number
  activeDefault: boolean
  largestCleanContribution: bigint
  tierBps: number
}

export function ProfilePage() {
  const app = useApp()
  const net = app.net
  const me = app.address
  const name = useAgentName(net, me)
  const mine = useMyCircles(net, me)
  const payments = usePaymentCount(net, me, mine.circles)

  const reads = useReadContracts({
    allowFailure: true,
    contracts: [
      { abi: registryAbi, address: net?.registry, functionName: 'stats', args: me ? [me] : undefined, chainId: net?.chainId },
      { abi: registryAbi, address: net?.registry, functionName: 'score', args: me ? [me] : undefined, chainId: net?.chainId },
      ...[0, 1, 2, 3, 4, 5].map((i) => ({ abi: registryAbi, address: net?.registry, functionName: 'tierBpsAt' as const, args: [BigInt(i)] as const, chainId: net?.chainId })),
    ],
    query: { enabled: Boolean(net?.registry && me) },
  })
  const feed = useScan(net, ['registry-feed', me], net?.registry && me ? { address: net.registry, events: REGISTRY_EVENTS, args: { member: me } } : undefined)

  if (!net || !me) return null
  if (reads.isLoading) return <Loading label="Reading your record" />
  const statsR = reads.data?.[0]
  if (statsR?.status !== 'success') return <ErrorBox message="Could not read your reputation record." onRetry={() => void reads.refetch()} />
  const stats = statsR.result as StatsT
  const score = reads.data?.[1]?.status === 'success' ? Number(reads.data[1].result) : 0
  const tiers = (reads.data ?? []).slice(2).flatMap((r) => (r.status === 'success' ? [Number(r.result)] : []))
  const tierIndex = stats.defaults > 0 ? -1 : Math.min(stats.completedCircles, tiers.length - 1)
  const rate = payments.total > 0 ? Math.min(100, Math.round((stats.onTimeContributions / payments.total) * 100)) : undefined
  const mineLogs = feed.data?.logs

  return (
    <div className="space-y-4">
      <div>
        <Label>Your Agent ID</Label>
        <h1 className="font-display text-2xl font-semibold tracking-tight">{name}</h1>
        <p className="text-xs text-[#9B9BA1]">{shortAddr(me)}</p>
      </div>

      {stats.activeDefault ? (
        <Notice tone="warn" title="Unpaid shortfall">
          You cannot join new circles until you repay your shortfall in the circle where it happened.
        </Notice>
      ) : null}

      <Card className="space-y-5">
        <div className="grid grid-cols-2 gap-4">
          <Stat label="Circles completed" value={stats.completedCircles} />
          <Stat label="Defaults" value={stats.defaults} sub={stats.defaults > 0 ? 'Full deposit from now on' : 'None'} />
          <Stat label="On-time payments" value={stats.onTimeContributions} />
          <Stat
            label="On-time rate"
            value={rate === undefined ? (payments.isLoading ? 'Checking' : '\u2014') : `${rate}%`}
            sub={payments.partial ? 'Recent history only' : payments.total > 0 ? `of ${payments.total} payments` : 'No payments yet'}
          />
          <Stat label="Score" value={`${score}/1000`} />
          <Stat label="Deposit tier" value={fmtPercent(stats.tierBps)} sub="of the full deposit" />
        </div>
      </Card>

      <Card className="space-y-2">
        <Label>Deposit tiers</Label>
        <ul className="divide-y divide-white/10 text-sm">
          {tiers.map((bps, i) => (
            <li key={i} className="flex min-h-[44px] items-center justify-between">
              <span className={i === tierIndex ? 'font-semibold' : 'text-[#9B9BA1]'}>
                {i === 0 ? 'New Agent ID' : `${i}${i === tiers.length - 1 ? '+' : ''} clean circle${i === 1 ? '' : 's'}`}
                {i === tierIndex ? ' (you)' : ''}
              </span>
              <span className="tabular-nums">{fmtPercent(bps)}</span>
            </li>
          ))}
        </ul>
        <p className="text-xs text-[#9B9BA1] text-pretty">
          A lower tier only applies to circles no larger than the biggest one you finished cleanly. A default sets you to the full deposit for good.
        </p>
      </Card>

      <div className="space-y-3">
        <Label>Your circles</Label>
        {mine.isLoading ? (
          <Loading label="Finding your circles" />
        ) : mine.circles.length === 0 ? (
          <Empty title="No circles yet">Create one or join with an invite link.</Empty>
        ) : (
          <ul className="space-y-2">
            {mine.circles.map((c) => (
              <li key={c}>
                <Link to={`/circle/${c}`} className="flex min-h-[48px] items-center justify-between rounded-2xl bg-white/[0.05] px-4 text-sm font-semibold">
                  {shortAddr(c)}
                  <span className="text-[#9B9BA1]">Open</span>
                </Link>
              </li>
            ))}
          </ul>
        )}
      </div>

      <div className="space-y-3">
        <Label>Reputation activity</Label>
        <Activity net={net} logs={mineLogs} loading={feed.isLoading} error={feed.error} partial={feed.data?.partial} render={describeRegistry} retry={() => void feed.refetch()} />
      </div>
    </div>
  )
}
