import { useState } from 'react'
import { usePublicClient, useReadContracts } from 'wagmi'
import { formatEther, type Address } from 'viem'
import { routerAbi, vaultAbi } from './abi'
import type { Net } from './chains'
import { fmtAmount, fmtCountdown, fmtDate, fmtDuration } from './format'
import { friendlyError } from './errors'
import type { FlowStep } from './TxFlow'
import { TxFlow } from './TxFlow'
import { nowSec, useNow } from './useCircle'
import { Btn, Card, Label, Notice, Stat } from './ui'
import { useWriter } from './writer'

interface Props {
  net: Net & { vault: Address; router: Address; wbnb: Address }
  planId: bigint
  me: Address
  symbols: Record<string, { symbol: string; decimals: number }>
}

/** One plan with its signed-each-time "Buy BNB now" button. */
export function PlanCard({ net, planId, me, symbols }: Props) {
  const writeContractAsync = useWriter()
  const client = usePublicClient({ chainId: net.chainId })
  const now = useNow()
  const [slip, setSlip] = useState<number | undefined>()
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [flow, setFlow] = useState<{ title: string; steps: FlowStep[] } | undefined>()

  const reads = useReadContracts({
    allowFailure: true,
    contracts: [
      { abi: vaultAbi, address: net.vault, functionName: 'getPlan', args: [planId], chainId: net.chainId },
      { abi: vaultAbi, address: net.vault, functionName: 'nextStackAt', args: [planId], chainId: net.chainId },
    ],
    query: { refetchInterval: 15_000 },
  })
  const plan = reads.data?.[0]?.status === 'success' ? reads.data[0].result : undefined
  const nextAt = reads.data?.[1]?.status === 'success' ? Number(reads.data[1].result) : 0
  if (!plan) return null
  const tok = symbols[plan.token.toLowerCase()]
  if (!tok) return null

  const money = (v: bigint) => `${fmtAmount(v, tok.decimals)} ${tok.symbol}`
  const amountIn = plan.perBuyAmount < plan.remaining ? plan.perBuyAmount : plan.remaining
  const waiting = nextAt > now
  const cap = plan.maxSlippageBps
  const chosen = slip ?? Math.min(100, cap)
  const done = plan.remaining === 0n

  async function buyNow() {
    if (!client || !plan) return
    setBusy(true)
    setError('')
    try {
      const quoted = (await client.readContract({ abi: routerAbi, address: net.router, functionName: 'getAmountsOut', args: [amountIn, [plan.token, net.wbnb]] }))[1]
      // The minimum comes from this fresh quote, taken before you sign, so a price pushed against you before execution makes the swap revert.
      const minOut = (quoted * BigInt(10000 - chosen)) / 10000n
      const deadline = BigInt(nowSec() + 600)
      setFlow({
        title: 'Buy BNB now',
        steps: [
          {
            title: 'Buy BNB',
            lines: [
              { label: 'Leaves your plan', value: money(amountIn), kind: 'out' },
              { label: 'Goes to', value: 'The PancakeSwap router, in one swap, only for this amount', kind: 'info' },
              { label: 'Arrives in your wallet', value: `About ${Number(formatEther(quoted)).toFixed(5)} BNB, at least ${Number(formatEther(minOut)).toFixed(5)} BNB`, kind: 'in' },
              { label: 'Price limit', value: `${(chosen / 100).toFixed(2)}% slippage (your plan allows up to ${(cap / 100).toFixed(2)}%)`, kind: 'info' },
              { label: 'Expires', value: `${fmtDate(deadline)}. After that the swap fails and nothing is bought.`, kind: 'info' },
              { label: 'Risk', value: 'BNB can lose value. You may receive less than you put in.', kind: 'info' },
            ],
            run: () => writeContractAsync({ abi: vaultAbi, address: net.vault, functionName: 'stack', args: [planId, chosen, minOut, deadline], chainId: net.chainId }),
          },
        ],
      })
    } catch (e) {
      setError(friendlyError(e))
    } finally {
      setBusy(false)
    }
  }

  function withdraw() {
    if (!plan) return
    setFlow({
      title: 'Withdraw remaining',
      steps: [
        {
          title: 'Withdraw unspent budget',
          lines: [
            { label: 'Arrives in your wallet', value: money(plan.remaining), kind: 'in' },
            { label: 'From', value: 'The vault, your plan only', kind: 'info' },
            { label: 'Effect', value: 'The plan ends. Nothing is bought.', kind: 'info' },
          ],
          run: () => writeContractAsync({ abi: vaultAbi, address: net.vault, functionName: 'withdrawRemaining', args: [planId], chainId: net.chainId }),
        },
      ],
    })
  }

  if (plan.owner.toLowerCase() !== me.toLowerCase()) return null

  return (
    <Card className="space-y-4">
      <div className="flex items-center justify-between">
        <Label>Plan #{planId.toString()}</Label>
        <span className="text-xs font-semibold text-[#9B9BA1]">{done ? 'Finished' : 'Active'}</span>
      </div>
      <div className="grid grid-cols-2 gap-3">
        <Stat label="Remaining" value={money(plan.remaining)} />
        <Stat label="Per buy" value={money(plan.perBuyAmount)} sub={`wait ${fmtDuration(plan.minIntervalSeconds)} between buys`} />
      </div>
      {!done ? (
        <>
          <div>
            <Label>Slippage you accept</Label>
            <div className="mt-1.5 flex gap-2" role="group" aria-label="Slippage">
              {[25, 50, 100, 300, 500].filter((v) => v <= cap).map((v) => (
                <button key={v} type="button" onClick={() => setSlip(v)} className={`min-h-[44px] flex-1 rounded-xl border text-sm font-semibold ${chosen === v ? 'border-[#F3F1EC] bg-[#F3F1EC] text-[#0A0A0B]' : 'border-white/10 bg-white/[0.05]'}`}>
                  {(v / 100).toFixed(2)}%
                </button>
              ))}
            </div>
          </div>
          {waiting ? <p className="rounded-2xl bg-white/5 p-3 text-sm">Next buy allowed {fmtDate(nextAt)} ({fmtCountdown(nextAt - now)} left).</p> : null}
          <Btn busy={busy} disabled={waiting} onClick={buyNow}>
            Buy BNB now
          </Btn>
          <Btn variant="ghost" onClick={withdraw}>
            Withdraw remaining {money(plan.remaining)}
          </Btn>
          <p className="text-xs text-[#9B9BA1]">Nothing happens on a schedule. Every buy needs your signature.</p>
        </>
      ) : (
        <Notice>This plan is finished. Start a new one below if you want to buy more.</Notice>
      )}
      {error ? <Notice tone="error">{error}</Notice> : null}
      {flow ? (
        <TxFlow
          net={net}
          title={flow.title}
          steps={flow.steps}
          onClose={() => {
            setFlow(undefined)
            void reads.refetch()
          }}
        />
      ) : null}
    </Card>
  )
}
