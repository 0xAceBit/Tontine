import { useState } from 'react'
import { usePublicClient } from 'wagmi'
import { ArrowRight, CheckCircle2, Loader2, X } from 'lucide-react'
import { clsx } from 'clsx'
import type { Hash, TransactionReceipt } from 'viem'
import { txUrl, type Net } from './chains'
import { friendlyError } from './errors'
import { HandoffSheet } from './Handoff'
import { useIsViewerMode, useViewer } from './viewer'
import { Btn, ExternalA, Label, Notice } from './ui'

export interface Line {
  label: string
  value: string
  /** out: leaves your wallet. in: arrives in your wallet. info: no movement. */
  kind?: 'out' | 'in' | 'info'
}

export interface FlowStep {
  title: string
  /** Exactly what moves and where, shown before the wallet prompt. */
  lines: Line[]
  run: () => Promise<Hash>
}

interface Props {
  net: Net
  title: string
  steps: FlowStep[]
  onClose: () => void
  onFinished?: (receipt: TransactionReceipt) => void
}

type Phase = 'review' | 'signing' | 'confirming' | 'error' | 'done'

/** Bottom sheet that shows what each transaction moves, then asks the wallet, one step at a time. */
export function TxFlow({ net, title, steps, onClose, onFinished }: Props) {
  const client = usePublicClient({ chainId: net.chainId })
  const [index, setIndex] = useState(0)
  const [phase, setPhase] = useState<Phase>('review')
  const [hash, setHash] = useState<Hash | undefined>()
  const [message, setMessage] = useState('')
  const step = steps[index]
  const last = index === steps.length - 1
  const busy = phase === 'signing' || phase === 'confirming'
  const viewer = useViewer()
  const viewerMode = useIsViewerMode()

  async function confirm() {
    setPhase('signing')
    setMessage('')
    try {
      const submitted = await step.run()
      setHash(submitted)
      setPhase('confirming')
      if (!client) throw new Error('No network connection.')
      const receipt = await client.waitForTransactionReceipt({ hash: submitted })
      if (receipt.status !== 'success') throw new Error('The transaction was reverted onchain.')
      if (last) {
        setPhase('done')
        onFinished?.(receipt)
      } else {
        setIndex(index + 1)
        setPhase('review')
        setHash(undefined)
      }
    } catch (error) {
      setMessage(friendlyError(error))
      setPhase('error')
    }
  }

  if (viewerMode && viewer.address) {
    return <HandoffSheet net={net} title={title} steps={steps} from={viewer.address} onClose={onClose} />
  }

  return (
    <div className="fixed inset-0 z-50 flex items-end justify-center bg-black/70 sm:items-center" role="dialog" aria-modal="true" aria-label={title}>
      <div className="max-h-[92dvh] w-full max-w-md overflow-y-auto rounded-t-3xl border border-white/10 bg-[#111113] p-5 pb-8 shadow-2xl sm:rounded-3xl">
        <div className="flex items-start justify-between gap-3">
          <div>
            <Label>Review before you sign</Label>
            <h2 className="mt-1 font-display text-xl font-semibold text-[#F3F1EC]">{title}</h2>
          </div>
          <button type="button" aria-label="Close" disabled={busy} onClick={onClose} className="grid h-11 w-11 place-items-center rounded-full text-[#F3F1EC] hover:bg-white/5 disabled:opacity-40">
            <X className="h-5 w-5" aria-hidden />
          </button>
        </div>

        {steps.length > 1 ? (
          <ol className="mt-4 space-y-1.5 text-sm">
            {steps.map((s, i) => (
              <li key={s.title} className={clsx('flex items-center gap-2', i === index && phase !== 'done' ? 'font-semibold text-[#F3F1EC]' : 'text-[#9B9BA1]')}>
                {i < index || phase === 'done' ? <CheckCircle2 className="h-4 w-4 text-emerald-400" aria-hidden /> : <span className="grid h-4 w-4 place-items-center rounded-full border border-current text-[10px]">{i + 1}</span>}
                {s.title}
              </li>
            ))}
          </ol>
        ) : null}

        {phase !== 'done' ? (
          <div className="mt-4 space-y-3">
            <div className="rounded-2xl bg-white/[0.05] p-4">
              <p className="text-sm font-semibold text-[#F3F1EC]">
                {steps.length > 1 ? `Step ${index + 1} of ${steps.length}: ` : ''}
                {step.title}
              </p>
              <dl className="mt-3 space-y-2 text-sm">
                {step.lines.map((line) => (
                  <div key={line.label + line.value} className="flex items-start justify-between gap-3">
                    <dt className="flex items-center gap-1 text-[#9B9BA1]">
                      {line.kind === 'out' ? <ArrowRight className="h-3.5 w-3.5 text-red-600" aria-hidden /> : null}
                      {line.kind === 'in' ? <ArrowRight className="h-3.5 w-3.5 rotate-180 text-emerald-400" aria-hidden /> : null}
                      {line.label}
                    </dt>
                    <dd className="min-w-0 break-words text-right font-medium tabular-nums text-[#F3F1EC]">{line.value}</dd>
                  </div>
                ))}
              </dl>
            </div>
            <p className="text-xs text-[#9B9BA1]">Nothing else is moved. Only your own signature can move your funds.</p>
          </div>
        ) : (
          <div className="mt-4">
            <Notice title="Confirmed">Your transaction is confirmed onchain.</Notice>
          </div>
        )}

        {phase === 'error' ? (
          <div className="mt-3">
            <Notice tone="error" title="Not completed">
              {message}
            </Notice>
          </div>
        ) : null}

        {hash && phase !== 'review' ? (
          <p className="mt-3 text-xs text-[#9B9BA1]">
            <ExternalA href={txUrl(net, hash)}>View transaction</ExternalA>
          </p>
        ) : null}

        <div className="mt-5 space-y-2">
          {phase === 'done' ? (
            <Btn onClick={onClose}>Done</Btn>
          ) : (
            <>
              <Btn busy={busy} onClick={confirm}>
                {phase === 'signing' ? 'Confirm in your wallet' : phase === 'confirming' ? 'Waiting for confirmation' : phase === 'error' ? 'Try again' : `Continue to wallet${steps.length > 1 ? ` (step ${index + 1})` : ''}`}
              </Btn>
              <Btn variant="ghost" disabled={busy} onClick={onClose}>
                Cancel
              </Btn>
            </>
          )}
        </div>
        {busy ? (
          <p className="mt-3 flex items-center gap-2 text-xs text-[#9B9BA1]">
            <Loader2 className="h-3.5 w-3.5 animate-spin" aria-hidden />
            {phase === 'signing' ? 'Waiting for you to approve in your wallet.' : 'Submitted. Waiting for the network.'}
          </p>
        ) : null}
      </div>
    </div>
  )
}
