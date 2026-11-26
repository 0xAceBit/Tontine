import { useEffect, useState } from 'react'
import { Check, Copy, Crown, Minus } from 'lucide-react'
import { isAddress, type Address } from 'viem'
import { buildShareLink } from '@/lib/share'
import { circleAbi } from './abi'
import { Activity } from './Activity'
import { CircleActions } from './CircleActions'
import { addressUrl } from './chains'
import { useScan, type LogRow } from './events'
import { fmtAmount, fmtCountdown, fmtDate, fmtDuration, shortAddr } from './format'
import { loadInvite, rememberCircle } from './invites'
import { useAgentName, useApp } from './useApp'
import { useCircle, useNow } from './useCircle'
import { Card, Empty, ErrorBox, ExternalA, Label, Link, Loading, Notice, Stat } from './ui'
import { eventsOf } from './events-abi'

function MemberRow({ net, member, slot, me, paid, defaulted, recipient }: { net: NonNullable<ReturnType<typeof useApp>['net']>; member: Address; slot: number; me: boolean; paid: boolean | undefined; defaulted: boolean; recipient: boolean }) {
  const name = useAgentName(net, member)
  return (
    <li className="flex min-h-[52px] items-center justify-between gap-3 py-2">
      <div className="flex min-w-0 items-center gap-3">
        <span className="grid h-8 w-8 shrink-0 place-items-center rounded-full bg-white/[0.08] text-xs font-semibold tabular-nums">{slot + 1}</span>
        <div className="min-w-0">
          <p className="truncate text-sm font-semibold">
            {name}
            {me ? <span className="ml-1.5 text-xs font-normal text-[#9B9BA1]">(you)</span> : null}
          </p>
          <p className="flex items-center gap-1 text-xs text-[#9B9BA1]">
            {recipient ? (
              <>
                <Crown className="h-3 w-3" aria-hidden /> Receives this round
              </>
            ) : (
              `Receives in round ${slot + 1}`
            )}
            {defaulted ? ' \u00b7 missed a payment' : ''}
          </p>
        </div>
      </div>
      {paid === undefined ? null : paid ? (
        <span className="flex items-center gap-1 text-xs font-semibold text-emerald-400">
          <Check className="h-4 w-4" aria-hidden /> Paid
        </span>
      ) : (
        <span className="flex items-center gap-1 text-xs font-semibold text-[#9B9BA1]">
          <Minus className="h-4 w-4" aria-hidden /> Not yet
        </span>
      )}
    </li>
  )
}

export function CirclePage({ circle }: { circle: string }) {
  const app = useApp()
  const net = app.net
  const valid = isAddress(circle)
  const addr = valid ? (circle) : undefined
  const data = useCircle(net, addr, app.address)
  const now = useNow()
  const [link, setLink] = useState<string | undefined>()
  const [copied, setCopied] = useState(false)
  const { info, members, mine, roundInfos, memberStatuses, token } = data

  useEffect(() => {
    if (net && addr) rememberCircle(net.chainId, addr)
  }, [net, addr])

  const code = net && addr ? loadInvite(net.chainId, addr) : undefined
  useEffect(() => {
    if (!addr || !code) return
    void buildShareLink(`/join/${addr}`).then((base) => setLink(`${base}#${code}`))
  }, [addr, code])

  const feed = useScan(net, ['circle', addr], addr ? { address: addr, events: eventsOf(circleAbi, ['Joined', 'Left', 'Started', 'Contributed', 'DefaultCovered', 'Claimed', 'Finalized', 'BondWithdrawn', 'ShortfallRepaid', 'TopUpClaimed']) } : undefined)

  if (!valid) return <ErrorBox message="That is not a valid circle address." />
  if (!net || !addr) return null
  if (data.isLoading) return <Loading label="Loading circle" />
  if (data.loadFailed || !info) return <Empty title="Circle not found" action={<Link to="/app" className="font-semibold underline">Back to home</Link>}>There is no circle at this address on {net.name}.</Empty>

  const decimals = token.decimals ?? 18
  const symbol = token.symbol ?? ''
  const count = info.memberCount
  const money = (v: bigint) => `${fmtAmount(v, decimals)} ${symbol}`
  const phase = info.finalized ? 'Finished' : info.started ? `Round ${Math.min(info.currentRound + 1, count)} of ${count}` : `Waiting for members (${info.joined} of ${count})`
  const total = count * info.roundDuration
  const elapsed = info.started ? Math.max(0, Math.min(total, now - Number(info.startTime))) : 0
  const progress = info.started ? Math.round((elapsed / total) * 100) : Math.round((info.joined / count) * 100)
  const currentRound = Math.min(info.currentRound, count - 1)
  const currentInfo = info.started ? roundInfos[currentRound] : undefined
  const nextInfo = mine && info.started && mine.nextRound < count ? roundInfos[mine.nextRound] : undefined
  const nextDueText = !mine ? undefined : nextInfo ? (now < Number(nextInfo.opensAt) ? `Round ${mine.nextRound + 1} opens ${fmtDate(nextInfo.opensAt)}` : `Round ${mine.nextRound + 1} due ${fmtDate(nextInfo.deadline)} (${fmtCountdown(Number(nextInfo.deadline) - now)} left)`) : info.started ? 'All your payments are settled' : 'Starts when the circle is full'

  const copy = async () => {
    if (!link) return
    await navigator.clipboard.writeText(link)
    setCopied(true)
    setTimeout(() => setCopied(false), 2000)
  }

  return (
    <div className="space-y-4">
      <div>
        <Label>Circle</Label>
        <h1 className="font-display text-2xl font-semibold tracking-tight">{phase}</h1>
        <p className="mt-1 text-xs text-[#9B9BA1]">
          <ExternalA href={addressUrl(net, addr)}>{shortAddr(addr)}</ExternalA>
          {' \u00b7 '}
          {info.inviteOnly ? 'Invite only' : 'Open to anyone with the address'}
        </p>
      </div>

      <Card className="space-y-4">
        <div className="grid grid-cols-3 gap-3">
          <Stat label="Pays" value={money(info.contribution)} sub="each round" />
          <Stat label="Pot" value={money(info.contribution * BigInt(count))} sub="per round" />
          <Stat label="Rounds" value={`${count} \u00d7 ${fmtDuration(info.roundDuration)}`} sub={info.graceDuration > 0 ? `${fmtDuration(info.graceDuration)} grace` : 'no grace'} />
        </div>
        <div>
          <div className="h-2 overflow-hidden rounded-full bg-white/10" role="progressbar" aria-valuenow={progress} aria-valuemin={0} aria-valuemax={100} aria-label="Circle progress">
            <div className="h-full rounded-full bg-[#F2A93B] transition-[width] duration-700" style={{ width: `${progress}%` }} />
          </div>
          <p className="mt-1.5 text-xs text-[#9B9BA1]">{info.started ? `Progress by time: ${progress}%` : `${info.joined} of ${count} seats filled`}</p>
        </div>
        {nextDueText ? <p className="rounded-2xl bg-white/5 p-3 text-sm">{nextDueText}</p> : null}
        {mine && mine.bond > 0n ? <p className="text-xs text-[#9B9BA1]">Your deposit held: {money(mine.bond)}</p> : null}
      </Card>

      {!mine && !info.started && info.joined < count ? (
        <Link to={`/join/${addr}${code ? `#${code}` : ''}`} className="inline-flex min-h-[48px] w-full items-center justify-center rounded-2xl bg-[#F3F1EC] px-5 text-[15px] font-semibold text-[#0A0A0B]">
          Join this circle
        </Link>
      ) : null}
      {!mine && info.started ? <Notice>This circle has started. Only its members can act here.</Notice> : null}

      <Card>
        <Label>Members{currentInfo ? ` \u00b7 paid for round ${currentRound + 1}` : ''}</Label>
        {members.length === 0 ? (
          <div className="mt-3"><Empty title="No members yet">Seats fill in the order people join. That order sets who is paid first.</Empty></div>
        ) : (
          <ul className="mt-1 divide-y divide-white/10">
            {members.map((m, i) => (
              <MemberRow
                key={m}
                net={net}
                member={m}
                slot={i}
                me={m.toLowerCase() === app.address?.toLowerCase()}
                paid={currentInfo ? Boolean(currentInfo.paidBitmap & (1 << i)) : undefined}
                defaulted={Boolean(memberStatuses[i]?.defaulted)}
                recipient={info.started && !info.finalized && i === currentRound}
              />
            ))}
          </ul>
        )}
      </Card>

      {mine && app.address ? <CircleActions net={net} circle={addr} me={app.address} data={data} /> : null}

      {link ? (
        <Card className="space-y-3">
          <Label>Invite link</Label>
          <p className="break-all rounded-2xl bg-white/5 p-3 text-xs">{link}</p>
          <button type="button" onClick={() => void copy()} className="inline-flex min-h-[44px] items-center gap-2 text-sm font-semibold">
            {copied ? <Check className="h-4 w-4" aria-hidden /> : <Copy className="h-4 w-4" aria-hidden />}
            {copied ? 'Copied' : 'Copy link'}
          </button>
          <p className="text-xs text-[#9B9BA1]">Anyone with this link can try to join. Share it only with people you trust. The code is saved on this device only.</p>
        </Card>
      ) : null}

      <div className="space-y-3">
        <Label>Activity</Label>
        <Activity net={net} logs={feed.data?.logs} loading={feed.isLoading} error={feed.error} partial={feed.data?.partial} decimals={decimals} symbol={symbol} retry={() => void feed.refetch()} />
      </div>
    </div>
  )
}
