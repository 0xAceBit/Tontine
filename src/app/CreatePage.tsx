import { useState } from 'react'
import { useReadContracts } from 'wagmi'
import { keccak256, parseEventLogs, type Address } from 'viem'
import { factoryAbi, registryAbi } from './abi'
import { circlesReady } from './chains'
import { fmtAmount, fmtDuration, fmtPercent, parseAmount, randomCode } from './format'
import { navigate } from './router'
import { TxFlow, type FlowStep } from './TxFlow'
import { useApp } from './useApp'
import { useToken } from './useToken'
import { Btn, Card, Field, Label, Notice, inputClass } from './ui'
import { saveInvite } from './invites'
import { useWriter } from './writer'

const DAY = 86400
/** Planned tier table, shown until the registry can be read. */
const DEFAULT_TIERS = [10000, 7500, 5000, 3000, 1500]

export function CreatePage() {
  const app = useApp()
  const net = app.net
  const writeContractAsync = useWriter()
  const [tokenIdx, setTokenIdx] = useState(0)
  const [amount, setAmount] = useState('50')
  const [members, setMembers] = useState(5)
  const [roundDays, setRoundDays] = useState(7)
  const [graceDays, setGraceDays] = useState(1)
  const [priv, setPriv] = useState(true)
  const [flow, setFlow] = useState<{ steps: FlowStep[]; code?: `0x${string}` } | undefined>()

  const token = net?.tokens[tokenIdx]
  const meta = useToken(net, token?.address, app.address)
  const decimals = meta.decimals ?? 18
  const contribution = parseAmount(amount, decimals)

  const tiers = useReadContracts({
    allowFailure: true,
    contracts: [0, 1, 2, 3, 4, 5].map((i) => ({ abi: registryAbi, address: net?.registry, functionName: 'tierBpsAt' as const, args: [BigInt(i)] as const, chainId: net?.chainId })),
    query: { enabled: Boolean(net?.registry) },
  })
  const mine = useReadContracts({
    allowFailure: true,
    contracts: [{ abi: registryAbi, address: net?.registry, functionName: 'bondFactorBps', args: app.address && contribution ? [app.address, contribution] : undefined, chainId: net?.chainId }],
    query: { enabled: Boolean(net?.registry && app.address && contribution) },
  })
  const liveTiers = (tiers.data ?? []).flatMap((t) => (t.status === 'success' ? [Number(t.result)] : []))
  const tierList = liveTiers.length > 0 ? liveTiers : DEFAULT_TIERS
  const bondFor = (bps: number) => (contribution ? (contribution * BigInt(members - 1) * BigInt(bps) + 9999n) / 10000n : undefined)
  const myBps = mine.data?.[0]?.status === 'success' ? Number(mine.data[0].result) : undefined

  const graceOk = graceDays * DAY <= Math.min(roundDays * DAY, 7 * DAY)
  const valid = Boolean(contribution && token && members >= 3 && members <= 12 && roundDays >= 1 && roundDays <= 90 && graceOk)

  function review() {
    if (!net || !circlesReady(net) || !token || !contribution) return
    const code = priv ? randomCode() : undefined
    const common = [token.address, contribution, members, roundDays * DAY, graceDays * DAY] as const
    const step: FlowStep = {
      title: 'Create circle',
      lines: [
        { label: 'Funds that move', value: 'None. This only creates the circle.', kind: 'info' },
        { label: 'Network fee', value: 'Paid in BNB to the network', kind: 'out' },
        { label: 'Contract', value: 'New Circle created by the Torntine factory', kind: 'info' },
        { label: 'Each member pays', value: `${fmtAmount(contribution, decimals)} ${token.symbol} per round`, kind: 'info' },
        { label: 'Members / rounds', value: `${members} members, ${members} rounds of ${fmtDuration(roundDays * DAY)}`, kind: 'info' },
        { label: 'Access', value: priv ? 'Invite link or code only' : 'Anyone with the circle address', kind: 'info' },
      ],
      run: () =>
        priv && code
          ? writeContractAsync({ abi: factoryAbi, address: net.factory, functionName: 'createPrivateCircle', args: [...common, keccak256(code)], chainId: net.chainId })
          : writeContractAsync({ abi: factoryAbi, address: net.factory, functionName: 'createCircle', args: [...common], chainId: net.chainId }),
    }
    setFlow({ steps: [step], code })
  }

  return (
    <div className="space-y-4">
      <div>
        <h1 className="font-display text-2xl font-semibold tracking-tight">Create a circle</h1>
        <p className="mt-1 text-sm text-[#9B9BA1] text-pretty">Members take turns receiving the pot. Everyone pays each round and posts a deposit that covers missed payments.</p>
      </div>

      <Card className="space-y-4">
        <Field label="Token">
          <div className="grid grid-cols-2 gap-2">
            {(net?.tokens ?? []).map((t, i) => (
              <button key={t.symbol} type="button" onClick={() => setTokenIdx(i)} className={`min-h-[48px] rounded-2xl border text-sm font-semibold ${i === tokenIdx ? 'border-[#F3F1EC] bg-[#F3F1EC] text-[#0A0A0B]' : 'border-white/10 bg-white/[0.05]'}`}>
                {t.symbol}
              </button>
            ))}
          </div>
        </Field>
        <Field label="Contribution per round" hint={meta.balance !== undefined ? `Your balance: ${fmtAmount(meta.balance, decimals)} ${token?.symbol ?? ''}` : undefined}>
          <input className={inputClass} inputMode="decimal" value={amount} onChange={(e) => setAmount(e.target.value)} aria-label="Contribution per round" />
        </Field>
        <Field label={`Members: ${members}`} hint="3 to 12. Payout order is the order people join.">
          <input type="range" min={3} max={12} value={members} onChange={(e) => setMembers(Number(e.target.value))} className="h-11 w-full" />
        </Field>
        <Field label={`Round length: ${fmtDuration(roundDays * DAY)}`} hint="1 to 90 days.">
          <input type="range" min={1} max={90} value={roundDays} onChange={(e) => setRoundDays(Number(e.target.value))} className="h-11 w-full" />
        </Field>
        <Field label={`Grace period: ${graceDays === 0 ? 'none' : fmtDuration(graceDays * DAY)}`} hint="Late payments are accepted during grace, up to 7 days and never longer than a round.">
          <input type="range" min={0} max={7} value={graceDays} onChange={(e) => setGraceDays(Number(e.target.value))} className="h-11 w-full" />
        </Field>
        <label className="flex min-h-[44px] items-center gap-3 text-sm">
          <input type="checkbox" checked={priv} onChange={(e) => setPriv(e.target.checked)} className="h-5 w-5" />
          Invite only (members join with your link or code)
        </label>
        {!graceOk ? <Notice tone="warn">Grace cannot be longer than the round.</Notice> : null}
      </Card>

      <Card className="space-y-3">
        <Label>Deposit each member posts</Label>
        {contribution ? (
          <>
            <ul className="divide-y divide-white/10 text-sm">
              {tierList.map((bps, i) => (
                <li key={i} className="flex min-h-[44px] items-center justify-between gap-3">
                  <span className="text-[#9B9BA1]">
                    {i === 0 ? 'New Agent ID' : `${i}${i === tierList.length - 1 ? '+' : ''} completed circle${i === 1 ? '' : 's'}`} ({fmtPercent(bps)})
                  </span>
                  <span className="font-semibold tabular-nums">
                    {fmtAmount(bondFor(bps), decimals)} {token?.symbol}
                  </span>
                </li>
              ))}
            </ul>
            {myBps !== undefined ? (
              <p className="rounded-2xl bg-white/5 p-3 text-sm">
                Your deposit for this circle: <strong className="tabular-nums">{fmtAmount(bondFor(myBps), decimals)} {token?.symbol}</strong> ({fmtPercent(myBps)}).
              </p>
            ) : null}
            <p className="text-xs text-[#9B9BA1] text-pretty">
              Lower deposits only apply to circles of the same size or smaller than one you finished cleanly. A missed payment means a full deposit from then on. Deposits come back at the end, minus anything used to cover misses.
            </p>
          </>
        ) : (
          <p className="text-sm text-[#9B9BA1]">Enter a contribution to see the deposit.</p>
        )}
      </Card>

      {liveTiers.length === 0 ? <p className="text-xs text-[#9B9BA1]">Planned deposit tiers are shown. Live tiers load once the contracts are set up on this network.</p> : null}
      <Btn disabled={!valid || !app.canAct} onClick={review}>
        {app.canAct ? 'Review and create' : 'Connect a wallet with an Agent ID to create'}
      </Btn>

      {flow && net ? (
        <TxFlow
          net={net}
          title="Create circle"
          steps={flow.steps}
          onClose={() => setFlow(undefined)}
          onFinished={(receipt) => {
            const created = parseEventLogs({ abi: factoryAbi, logs: receipt.logs, eventName: 'CircleCreated' })[0]
            const circle = created?.args.circle as Address | undefined
            if (!circle) return
            if (flow.code) saveInvite(net.chainId, circle, flow.code)
            navigate(`/circle/${circle}`)
          }}
        />
      ) : null}
    </div>
  )
}
