import { useState } from 'react'
import { useWriteContract } from 'wagmi'
import { isAddress, type Address } from 'viem'
import { addressUrl } from './chains'
import { fmtAmount, fmtDuration, isCode, shortAddr } from './format'
import { joinSteps } from './flows'
import { rememberCircle } from './invites'
import { navigate } from './router'
import { TxFlow, type FlowStep } from './TxFlow'
import { useApp } from './useApp'
import { useCircle } from './useCircle'
import { Btn, Card, Empty, ErrorBox, ExternalA, Field, Label, Link, Loading, Notice, Stat, inputClass } from './ui'

/** Parses a pasted invite link or a bare circle address, returning the circle and any code. */
export function parseInvite(text: string): { circle?: string; code?: string } {
  const trimmed = text.trim()
  const circle = /0x[0-9a-fA-F]{40}/.exec(trimmed)?.[0]
  const code = /#(0x[0-9a-fA-F]{64})/.exec(trimmed)?.[1]
  return { circle, code }
}

/** Entry screen for "Join with a link or code". There is no list of circles to browse. */
export function JoinEntry() {
  const [text, setText] = useState('')
  const parsed = parseInvite(text)
  return (
    <div className="space-y-4">
      <div>
        <h1 className="font-display text-2xl font-semibold tracking-tight">Join a circle</h1>
        <p className="mt-1 text-sm text-[#9B9BA1] text-pretty">Circles are private to people who hold the invite. Paste the link you were sent.</p>
      </div>
      <Card className="space-y-3">
        <Field label="Invite link or circle address">
          <input className={inputClass} value={text} onChange={(e) => setText(e.target.value)} placeholder="https://... or 0x..." aria-label="Invite link or circle address" />
        </Field>
        <Btn disabled={!parsed.circle} onClick={() => navigate(`/join/${parsed.circle}${parsed.code ? `#${parsed.code}` : ''}`)}>
          Continue
        </Btn>
      </Card>
    </div>
  )
}

export function JoinPage({ circle, hash }: { circle: string; hash: string }) {
  const app = useApp()
  const net = app.net
  const valid = isAddress(circle)
  const addr = valid ? (circle) : undefined
  const data = useCircle(net, addr, app.address)
  const { writeContractAsync } = useWriteContract()
  const [typed, setTyped] = useState('')
  const [flow, setFlow] = useState<FlowStep[] | undefined>()
  const { info, mine, token, requiredBond } = data

  if (!valid) return <ErrorBox message="That is not a valid circle address." />
  if (!net || !addr) return null
  if (data.isLoading) return <Loading label="Loading circle" />
  if (data.loadFailed || !info) return <Empty title="Circle not found">There is no circle at this address on {net.name}. Check the link and your network.</Empty>

  const decimals = token.decimals
  const symbol = token.symbol
  const code = isCode(hash) ? hash : isCode(typed.trim()) ? (typed.trim() as `0x${string}`) : undefined
  const full = info.joined >= info.memberCount
  const closed = info.started || full
  const needsCode = info.inviteOnly && !code
  const ready = decimals !== undefined && symbol && requiredBond !== undefined
  const money = (v: bigint) => `${fmtAmount(v, decimals ?? 18)} ${symbol ?? ''}`
  const enough = token.balance !== undefined && requiredBond !== undefined ? token.balance >= requiredBond : undefined

  function review() {
    if (!net || !addr || !ready || requiredBond === undefined || !info || decimals === undefined || !symbol) return
    rememberCircle(net.chainId, addr)
    setFlow(joinSteps({ write: writeContractAsync, net, circle: addr, tok: { address: info.token, symbol, decimals } }, requiredBond, token.allowance, info.inviteOnly ? code : undefined))
  }

  return (
    <div className="space-y-4">
      <div>
        <Label>Invitation</Label>
        <h1 className="font-display text-2xl font-semibold tracking-tight">Join this circle</h1>
        <p className="mt-1 text-xs text-[#9B9BA1]">
          <ExternalA href={addressUrl(net, addr)}>{shortAddr(addr)}</ExternalA>
        </p>
      </div>

      <Card className="space-y-4">
        <div className="grid grid-cols-2 gap-3">
          <Stat label="You pay" value={ready ? money(info.contribution) : '\u2014'} sub="each round" />
          <Stat label="Members" value={`${info.joined} of ${info.memberCount}`} sub={`${fmtDuration(info.roundDuration)} rounds`} />
        </div>
        <div className="rounded-2xl bg-white/5 p-4">
          <Label>Deposit you post today</Label>
          <p className="mt-1 font-display text-2xl font-semibold tabular-nums">{requiredBond !== undefined && ready ? money(requiredBond) : '\u2014'}</p>
          <p className="mt-1 text-xs text-[#9B9BA1] text-pretty">
            Sized from your Agent ID history. It is held by the circle and comes back when the circle finishes, minus anything used to cover payments you missed.
          </p>
          {enough === false ? <p className="mt-2 text-sm font-semibold text-red-300">Your balance is below the deposit.</p> : null}
        </div>
      </Card>

      {info.inviteOnly && !isCode(hash) ? (
        <Card>
          <Field label="Invite code" hint="Paste the code from your invite, if your link did not include it.">
            <input className={inputClass} value={typed} onChange={(e) => setTyped(e.target.value)} placeholder="0x..." aria-label="Invite code" />
          </Field>
        </Card>
      ) : null}

      {mine ? (
        <Notice title="You are already in this circle">
          <Link to={`/circle/${addr}`} className="font-semibold underline">Open the circle</Link>
        </Notice>
      ) : closed ? (
        <Notice tone="warn" title="This circle can no longer be joined">{info.started ? 'It has already started.' : 'All seats are taken.'}</Notice>
      ) : (
        <Btn disabled={!app.canAct || !ready || needsCode || enough === false} onClick={review}>
          {!app.canAct ? 'Connect a wallet with an Agent ID to join' : needsCode ? 'Enter the invite code to continue' : 'Review and join'}
        </Btn>
      )}

      {flow ? (
        <TxFlow
          net={net}
          title="Join circle"
          steps={flow}
          onClose={() => {
            setFlow(undefined)
            data.refetch()
          }}
          onFinished={() => navigate(`/circle/${addr}`)}
        />
      ) : null}
    </div>
  )
}
