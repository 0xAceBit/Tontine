import { useMemo, useState } from 'react'
import { useReadContracts } from 'wagmi'
import { formatEther, type Address } from 'viem'
import { erc20Abi, vaultAbi } from './abi'
import { Activity } from './Activity'
import { useScan, type LogRow } from './events'
import { eventsOf } from './events-abi'
import { fmtAmount, fmtDuration, parseAmount, shortAddr } from './format'
import { PlanCard } from './PlanCard'
import { TxFlow, type FlowStep } from './TxFlow'
import { useApp } from './useApp'
import { useToken } from './useToken'
import { Btn, Card, Empty, Field, Label, Loading, Notice, RiskBanner, inputClass } from './ui'
import { useWriter } from './writer'

const HOUR = 3600

export function StackPage() {
  const app = useApp()
  const net = app.net
  const me = app.address
  const writeContractAsync = useWriter()
  const [tokenIdx, setTokenIdx] = useState(0)
  const [budget, setBudget] = useState('100')
  const [perBuy, setPerBuy] = useState('20')
  const [waitHours, setWaitHours] = useState(24)
  const [slip, setSlip] = useState(100)
  const [flow, setFlow] = useState<{ title: string; steps: FlowStep[] } | undefined>()

  const ready = Boolean(net?.vault && net.router && net.wbnb)
  const vaultNet = ready ? (net as NonNullable<typeof net> & { vault: Address; router: Address; wbnb: Address }) : undefined
  const token = net?.tokens[tokenIdx]
  const meta = useToken(net, token?.address, me, net?.vault)
  const decimals = meta.decimals ?? 18

  const t0 = net?.tokens[0]
  const t1 = net?.tokens[1]
  const metas = useReadContracts({
    allowFailure: true,
    contracts: [t0, t1].flatMap((t) => (t ? [{ abi: erc20Abi, address: t.address, functionName: 'decimals' as const, chainId: net?.chainId }] : [])),
    query: { enabled: Boolean(net) },
  })
  const symbols = useMemo(() => {
    const out: Record<string, { symbol: string; decimals: number }> = {}
    ;[t0, t1].forEach((t, i) => {
      const r = metas.data?.[i]
      if (t && r?.status === 'success') out[t.address.toLowerCase()] = { symbol: t.symbol, decimals: Number(r.result) }
    })
    return out
  }, [t0, t1, metas.data])

  const created = useScan(net, ['plans', me], net?.vault && me ? { address: net.vault, events: eventsOf(vaultAbi, ['PlanCreated']), args: { owner: me } } : undefined)
  const planIds = (created.data?.logs ?? []).map((l) => l.args.planId as bigint).reverse()

  const credits = useReadContracts({
    allowFailure: true,
    contracts: [
      { abi: vaultAbi, address: net?.vault, functionName: 'bnbCredit', args: me ? [me] : undefined, chainId: net?.chainId },
      ...(net?.tokens ?? []).map((t) => ({ abi: vaultAbi, address: net?.vault, functionName: 'tokenCredit' as const, args: me ? ([me, t.address] as const) : undefined, chainId: net?.chainId })),
    ],
    query: { enabled: Boolean(net?.vault && me), refetchInterval: 20_000 },
  })
  const feed = useScan(
    net,
    ['vault-feed', me],
    net?.vault && me ? { address: net.vault, events: eventsOf(vaultAbi, ['Stacked', 'Withdrawn', 'BnbRefunded', 'TokenRefunded']), args: { [''] : undefined } } : undefined,
  )

  if (!net || !me) return null

  const total = parseAmount(budget, decimals)
  const per = parseAmount(perBuy, decimals)
  const valid = Boolean(total && per && per <= total && token)

  function review() {
    if (!vaultNet || !token || !total || !per) return
    const steps: FlowStep[] = []
    if (meta.allowance !== total) {
      steps.push({
        title: `Approve exactly ${fmtAmount(total, decimals)} ${token.symbol}`,
        lines: [
          { label: 'Funds that move', value: 'None yet. This only sets an allowance.', kind: 'info' },
          { label: 'Allowance set', value: `${fmtAmount(total, decimals)} ${token.symbol} for the Torntine vault`, kind: 'out' },
          { label: 'After use', value: 'The allowance returns to zero. It is never unlimited.', kind: 'info' },
        ],
        run: () => writeContractAsync({ abi: erc20Abi, address: token.address, functionName: 'approve', args: [vaultNet.vault, total], chainId: net?.chainId }),
      })
    }
    steps.push({
      title: 'Create plan and deposit budget',
      lines: [
        { label: 'Leaves your wallet', value: `${fmtAmount(total, decimals)} ${token.symbol}`, kind: 'out' },
        { label: 'Goes to', value: `The Torntine vault (${shortAddr(vaultNet.vault)}), held for your plan only`, kind: 'info' },
        { label: 'You can take it back', value: 'Any time, whatever is unspent, with one tap', kind: 'in' },
        { label: 'Each buy', value: `${fmtAmount(per, decimals)} ${token.symbol} into BNB, only when you sign`, kind: 'info' },
        { label: 'Wait between buys', value: waitHours === 0 ? 'None' : fmtDuration(waitHours * HOUR), kind: 'info' },
        { label: 'Slippage limit', value: `${(slip / 100).toFixed(2)}% at most`, kind: 'info' },
      ],
      run: () => writeContractAsync({ abi: vaultAbi, address: vaultNet.vault, functionName: 'createPlan', args: [token.address, total, per, waitHours * HOUR, slip], chainId: net?.chainId }),
    })
    setFlow({ title: 'Create buying plan', steps })
  }

  function refundBnbStep(amount: bigint): FlowStep {
    return {
      title: 'Refund my BNB',
      lines: [
        { label: 'Arrives in your wallet', value: `${formatEther(amount)} BNB`, kind: 'in' },
        { label: 'From', value: 'BNB this wallet sent straight to the vault', kind: 'info' },
      ],
      run: () => writeContractAsync({ abi: vaultAbi, address: net?.vault as Address, functionName: 'refundBnb', chainId: net?.chainId }),
    }
  }

  const bnbCredit = credits.data?.[0]?.status === 'success' ? (credits.data[0].result as bigint) : 0n
  const tokenCredits = (net.tokens ?? []).map((t, i) => {
    const r = credits.data?.[i + 1]
    const info = symbols[t.address.toLowerCase()]
    return { t, info, amount: r?.status === 'success' ? (r.result as bigint) : 0n }
  })
  const hasCredit = bnbCredit > 0n || tokenCredits.some((c) => c.amount > 0n)

  return (
    <div className="space-y-4">
      <RiskBanner />
      <div>
        <h1 className="font-display text-2xl font-semibold tracking-tight">Stack BNB</h1>
        <p className="mt-1 text-sm text-[#9B9BA1] text-pretty">
          Turn your own USDT or USDC into BNB in steps you sign. Nothing runs on its own, and your unspent budget is yours to take back at any time.
        </p>
      </div>

      {!vaultNet ? (
        <Notice title="Stacking is not set up on this network">The vault, router and BNB token addresses have not been added here, so nothing can be created.</Notice>
      ) : (
        <>
          <Card className="space-y-4">
            <Label>New plan</Label>
            <Field label="Token">
              <div className="grid grid-cols-2 gap-2">
                {net.tokens.map((t, i) => (
                  <button key={t.symbol} type="button" onClick={() => setTokenIdx(i)} className={`min-h-[48px] rounded-2xl border text-sm font-semibold ${i === tokenIdx ? 'border-[#F3F1EC] bg-[#F3F1EC] text-[#0A0A0B]' : 'border-white/10 bg-white/[0.05]'}`}>
                    {t.symbol}
                  </button>
                ))}
              </div>
            </Field>
            <Field label="Total budget" hint={meta.balance !== undefined ? `Your balance: ${fmtAmount(meta.balance, decimals)} ${token?.symbol ?? ''}` : undefined}>
              <input className={inputClass} inputMode="decimal" value={budget} onChange={(e) => setBudget(e.target.value)} aria-label="Total budget" />
            </Field>
            <Field label="Amount per buy">
              <input className={inputClass} inputMode="decimal" value={perBuy} onChange={(e) => setPerBuy(e.target.value)} aria-label="Amount per buy" />
            </Field>
            <Field label={`Minimum wait between buys: ${waitHours === 0 ? 'none' : fmtDuration(waitHours * HOUR)}`}>
              <input type="range" min={0} max={168} step={1} value={waitHours} onChange={(e) => setWaitHours(Number(e.target.value))} className="h-11 w-full" />
            </Field>
            <Field label={`Highest slippage you allow: ${(slip / 100).toFixed(2)}%`} hint="The hard ceiling is 5%.">
              <input type="range" min={10} max={500} step={10} value={slip} onChange={(e) => setSlip(Number(e.target.value))} className="h-11 w-full" />
            </Field>
            {total && per && per > total ? <Notice tone="warn">Each buy cannot be larger than the budget.</Notice> : null}
            <Btn disabled={!valid || !app.canAct} onClick={review}>{app.canAct ? 'Review and create plan' : 'Connect a wallet with an Agent ID to create a plan'}</Btn>
          </Card>

          <div className="space-y-3">
            <Label>Your plans</Label>
            {created.isLoading ? (
              <Loading label="Finding your plans" />
            ) : planIds.length === 0 ? (
              <Empty title="No plans yet">Create a plan above. You will sign each buy yourself.</Empty>
            ) : (
              planIds.map((id) => <PlanCard key={id.toString()} net={vaultNet} planId={id} me={me} symbols={symbols} />)
            )}
          </div>

          <Card className="space-y-3">
            <Label>Refunds</Label>
            {hasCredit ? (
              <div className="space-y-2">
                {bnbCredit > 0n ? <Btn onClick={() => setFlow({ title: 'Refund BNB', steps: [refundBnbStep(bnbCredit)] })}>Refund {formatEther(bnbCredit)} BNB</Btn> : null}
                {tokenCredits.filter((c) => c.amount > 0n && c.info).map((c) => (
                  <Btn
                    key={c.t.symbol}
                    onClick={() =>
                      setFlow({
                        title: `Refund ${c.t.symbol}`,
                        steps: [
                          {
                            title: `Refund my ${c.t.symbol}`,
                            lines: [
                              { label: 'Arrives in your wallet', value: `${fmtAmount(c.amount, c.info.decimals)} ${c.t.symbol}`, kind: 'in' },
                              { label: 'From', value: 'Tokens this wallet deposited to the vault outside a plan', kind: 'info' },
                            ],
                            run: () => writeContractAsync({ abi: vaultAbi, address: net.vault as Address, functionName: 'refundToken', args: [c.t.address], chainId: net.chainId }),
                          },
                        ],
                      })
                    }
                  >
                    Refund {fmtAmount(c.amount, c.info.decimals)} {c.t.symbol}
                  </Btn>
                ))}
              </div>
            ) : (
              <p className="text-sm text-[#9B9BA1] text-pretty">Nothing to refund. Funds sent to the vault by a plain transfer carry no sender and cannot be recovered, so always use the plan button above.</p>
            )}
          </Card>

          <div className="space-y-3">
            <Label>Activity</Label>
            <Activity
              net={net}
              logs={(feed.data?.logs)}
              loading={feed.isLoading}
              error={feed.error}
              partial={feed.data?.partial}
              render={(row) => {
                const dec = 18
                if (row.eventName === 'Stacked') return `Bought ${Number(formatEther(row.args.bnbOut as bigint)).toFixed(5)} BNB with ${fmtAmount(row.args.amountIn as bigint, dec)} (plan #${String(row.args.planId)})`
                if (row.eventName === 'Withdrawn') return `Withdrew ${fmtAmount(row.args.amount as bigint, dec)} unspent budget from plan #${String(row.args.planId)}`
                if (row.eventName === 'BnbRefunded') return `Refunded ${formatEther(row.args.amount as bigint)} BNB`
                return `Refunded ${fmtAmount(row.args.amount as bigint, dec)} tokens`
              }}
              retry={() => void feed.refetch()}
            />
          </div>
        </>
      )}

      {flow ? (
        <TxFlow
          net={net}
          title={flow.title}
          steps={flow.steps}
          onClose={() => {
            setFlow(undefined)
            void created.refetch()
            void credits.refetch()
            void meta.refetch()
          }}
        />
      ) : null}
    </div>
  )
}
