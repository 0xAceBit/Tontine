import { useState } from 'react'
import { useWriteContract } from 'wagmi'
import type { Address } from 'viem'
import type { Net } from './chains'
import { fmtAmount } from './format'
import { claimStep, contributeSteps, coverStep, finalizeStep, leaveStep, repaySteps, topUpStep, withdrawSteps, type Tok } from './flows'
import { TxFlow, type FlowStep } from './TxFlow'
import { useNow, type CircleData } from './useCircle'
import { Btn, Card, Label, Notice } from './ui'

interface Props {
  net: Net
  circle: Address
  me: Address
  data: CircleData
}

/** Contextual actions. Each one opens a review sheet that lists exactly what moves before the wallet prompt. */
export function CircleActions({ net, circle, me, data }: Props) {
  const { writeContractAsync } = useWriteContract()
  const now = useNow()
  const [flow, setFlow] = useState<{ title: string; steps: FlowStep[] } | undefined>()
  const { info, mine, roundInfos, memberStatuses, members, token, topUpDue } = data
  if (!info || !mine || token.decimals === undefined || !token.symbol) return null

  const tok: Tok = { address: info.token, symbol: token.symbol, decimals: token.decimals }
  const ctx = { write: writeContractAsync, net, circle, tok }
  const count = info.memberCount
  const money = (v: bigint) => `${fmtAmount(v, tok.decimals)} ${tok.symbol}`
  const open = (title: string, steps: FlowStep[]) => setFlow({ title, steps })

  const full = (1 << count) - 1
  const next = mine.nextRound
  const nextInfo = info.started && next < count ? roundInfos[next] : undefined
  const canPay = Boolean(nextInfo && now >= Number(nextInfo.opensAt) && now <= Number(nextInfo.deadline))
  const overdue = Boolean(nextInfo && now > Number(nextInfo.deadline))
  const myRound = roundInfos[mine.slot]
  const claimable = Boolean(info.started && myRound && !myRound.claimed && (myRound.paidBitmap === full || now > Number(myRound.deadline)))
  const lastInfo = roundInfos[count - 1]
  const ended = Boolean(info.started && lastInfo && now > Number(lastInfo.deadline))
  const canFinalize = info.started && !info.finalized && ended
  const canWithdraw = mine.bond > 0n && !mine.bondWithdrawn && (info.finalized || ended)
  const toCover = members.flatMap((m, i) => {
    const st = memberStatuses[i]
    const ri = st && st.nextRound < count ? roundInfos[st.nextRound] : undefined
    return st && ri && now > Number(ri.deadline) ? [{ member: m, round: st.nextRound, bond: st.bond }] : []
  })

  const rows: { key: string; node: React.ReactNode }[] = []

  if (!info.started) {
    rows.push({
      key: 'leave',
      node: (
        <Btn variant="ghost" onClick={() => open('Leave circle', [leaveStep(ctx, mine.bond)])}>
          Leave and take back my deposit
        </Btn>
      ),
    })
  }
  if (info.started && nextInfo && canPay) {
    rows.push({
      key: 'pay',
      node: (
        <Btn onClick={() => open(`Pay round ${next + 1}`, contributeSteps(ctx, info.contribution, token.allowance, next))}>
          Pay round {next + 1}: {money(info.contribution)}
        </Btn>
      ),
    })
  }
  if (overdue && nextInfo) {
    rows.push({
      key: 'overdue',
      node: (
        <Notice tone="warn" title="You missed a payment">
          Round {next + 1} is past its deadline. Anyone can mark it as missed using your deposit. After that you can pay the next round.
        </Notice>
      ),
    })
  }
  if (claimable && myRound) {
    rows.push({
      key: 'claim',
      node: (
        <Btn onClick={() => open('Claim payout', [claimStep(ctx, mine.slot, myRound.pot, myRound.paidBitmap === full)])}>
          Claim my payout (round {mine.slot + 1})
        </Btn>
      ),
    })
  }
  if (topUpDue > 0n) {
    rows.push({
      key: 'topup',
      node: <Btn onClick={() => open('Claim top-up', [topUpStep(ctx, topUpDue)])}>Claim top-up: {money(topUpDue)}</Btn>,
    })
  }
  if (mine.owed > 0n) {
    rows.push({
      key: 'repay',
      node: (
        <div className="space-y-2">
          <Notice tone="warn" title="Unpaid shortfall">
            Your deposit ran out before covering your missed payments. You cannot join new circles until you repay {money(mine.owed)}.
          </Notice>
          <Btn onClick={() => open('Repay shortfall', repaySteps(ctx, mine.owed, token.allowance))}>Repay {money(mine.owed)}</Btn>
        </div>
      ),
    })
  }
  if (canFinalize) {
    rows.push({ key: 'finalize', node: <Btn variant="ghost" onClick={() => open('Finish circle', [finalizeStep(ctx)])}>Finish the circle</Btn> })
  }
  if (canWithdraw) {
    rows.push({
      key: 'withdraw',
      node: <Btn onClick={() => open('Withdraw deposit', withdrawSteps(ctx, mine.bond))}>Withdraw my deposit: {money(mine.bond)}</Btn>,
    })
  }

  return (
    <>
      <Card className="space-y-3">
        <Label>Your actions</Label>
        {rows.length === 0 ? (
          <p className="text-sm text-[#9B9BA1]">
            {info.finalized ? 'Nothing left to do here.' : info.started ? 'Nothing is due right now. Come back when the next round opens.' : 'Waiting for the circle to fill.'}
          </p>
        ) : (
          rows.map((r) => <div key={r.key}>{r.node}</div>)
        )}
        {toCover.length > 0 ? (
          <div className="space-y-2 border-t border-white/[0.08] pt-3">
            <Label>Missed payments anyone can settle</Label>
            {toCover.map((c) => (
              <Btn key={`${c.member}-${c.round}`} variant="ghost" onClick={() => open('Mark missed payment', [coverStep(ctx, c.member, c.round, info.contribution, c.bond)])}>
                Mark round {c.round + 1} missed for {c.member === me ? 'me' : `${c.member.slice(0, 6)}\u2026${c.member.slice(-4)}`}
              </Btn>
            ))}
          </div>
        ) : null}
      </Card>
      {flow ? (
        <TxFlow
          net={net}
          title={flow.title}
          steps={flow.steps}
          onClose={() => {
            setFlow(undefined)
            data.refetch()
          }}
        />
      ) : null}
    </>
  )
}
