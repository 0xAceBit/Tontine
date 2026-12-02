import { useEffect, useState } from 'react'
import { ArrowRight, Copy, X } from 'lucide-react'
import { toast } from 'sonner'
import type { Net } from './chains'
import { shortAddr } from './format'
import type { FlowStep } from './TxFlow'
import { collectTxs, type PreparedTx } from './writer'
import { Btn, Label, Notice } from './ui'

async function copy(text: string, what: string) {
  try {
    await navigator.clipboard.writeText(text)
    toast.success(`${what} copied`)
  } catch {
    toast.error('Could not copy. Select the text and copy it by hand.')
  }
}

/** The Binance preview command for one prepared transaction. It only previews; nothing is sent by it. */
export function previewCommand(tx: PreparedTx, from: string, chainId: number): string {
  const value = tx.value > 0n ? ` --value ${tx.value.toString()}` : ''
  return `baw contract-call preview --binanceChainId ${tx.chainId ?? chainId} --from ${from} --to ${tx.to} --inputData ${tx.data}${value} --json`
}

function instruction(title: string, steps: FlowStep[], txs: PreparedTx[], from: string, chainId: number): string {
  const head = [
    `Torntine action: ${title}`,
    `Wallet: ${from} on BNB Smart Chain (chain ${chainId}).`,
    '',
    'Do these steps in order. For each step:',
    '1. Run the preview command exactly as given. Do not change the target, data or value.',
    '2. Show me the parsed transaction and any risks it reports.',
    '3. Run `baw contract-call execute --requestId <requestId> --json` only after I clearly say yes, and wait for it to confirm before the next step.',
    'If Developer Mode is off, or any preview looks different from the summary, stop and tell me. Never ask for or handle keys.',
    '',
  ]
  const body = steps.flatMap((s, i) => [
    `Step ${i + 1}: ${s.title}`,
    ...s.lines.map((l) => `  - ${l.label}: ${l.value}`),
    `  Preview command: ${previewCommand(txs[i], from, chainId)}`,
    '',
  ])
  return [...head, ...body].join('\n')
}

interface Props {
  net: Net
  title: string
  steps: FlowStep[]
  from: string
  onClose: () => void
}

/**
 * For wallets that cannot connect to a website (a Binance Agentic Wallet). Torntine does not log in, hold keys or
 * connect to the wallet. It prepares each step as plain transaction data plus Binance's own preview command; the
 * person's agent previews it and the person approves it inside the Binance App.
 */
export function HandoffSheet({ net, title, steps, from, onClose }: Props) {
  const [txs, setTxs] = useState<PreparedTx[] | undefined>()
  const [error, setError] = useState('')

  useEffect(() => {
    let alive = true
    collectTxs(steps)
      .then((t) => {
        if (alive) setTxs(t)
      })
      .catch((e: unknown) => {
        if (alive) setError(e instanceof Error ? e.message : 'Could not prepare this action.')
      })
    return () => {
      alive = false
    }
  }, [steps])

  return (
    <div className="fixed inset-0 z-50 flex items-end justify-center bg-black/70 sm:items-center" role="dialog" aria-modal="true" aria-label={title}>
      <div className="max-h-[92dvh] w-full max-w-md overflow-y-auto rounded-t-3xl border border-white/10 bg-[#111113] p-5 pb-8 shadow-2xl sm:rounded-3xl">
        <div className="flex items-start justify-between gap-3">
          <div>
            <Label>Hand off to your agent</Label>
            <h2 className="mt-1 font-display text-xl font-semibold text-[#F3F1EC]">{title}</h2>
          </div>
          <button type="button" aria-label="Close" onClick={onClose} className="grid h-11 w-11 place-items-center rounded-full text-[#F3F1EC] hover:bg-white/5">
            <X className="h-5 w-5" aria-hidden />
          </button>
        </div>

        <p className="mt-3 text-sm text-[#9B9BA1] text-pretty">
          Your Binance Agentic Wallet signs inside the Binance App, so Torntine does not connect to it, log you in or ask for keys. Give these steps to your own agent,
          or run the commands yourself, and approve each one in the Binance App.
        </p>

        {error ? (
          <div className="mt-3">
            <Notice tone="error" title="Could not prepare">
              {error}
            </Notice>
          </div>
        ) : null}

        {txs ? (
          <div className="mt-4 space-y-3">
            {steps.map((s, i) => {
              const tx = txs[i]
              const cmd = previewCommand(tx, from, net.chainId)
              return (
                <div key={s.title} className="rounded-2xl bg-white/[0.05] p-4">
                  <p className="text-sm font-semibold text-[#F3F1EC]">
                    {steps.length > 1 ? `Step ${i + 1} of ${steps.length}: ` : ''}
                    {s.title}
                  </p>
                  <dl className="mt-3 space-y-2 text-sm">
                    {s.lines.map((line) => (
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
                  <div className="mt-3 space-y-1 rounded-xl bg-black/30 p-3 text-xs text-[#9B9BA1]">
                    <p>
                      To <span className="font-mono text-[#F3F1EC]">{shortAddr(tx.to)}</span> · value {tx.value.toString()} · data {tx.data.length > 18 ? `${tx.data.slice(0, 18)}…` : tx.data}
                    </p>
                  </div>
                  <div className="mt-3 flex flex-wrap gap-2">
                    <button
                      type="button"
                      onClick={() => void copy(cmd, 'Preview command')}
                      className="inline-flex min-h-[40px] items-center gap-2 rounded-xl border border-white/15 px-3 text-xs font-semibold text-[#F3F1EC] hover:bg-white/5"
                    >
                      <Copy className="h-3.5 w-3.5" aria-hidden /> Copy preview command
                    </button>
                    <button
                      type="button"
                      onClick={() => void copy(tx.data, 'Transaction data')}
                      className="inline-flex min-h-[40px] items-center gap-2 rounded-xl border border-white/15 px-3 text-xs font-semibold text-[#F3F1EC] hover:bg-white/5"
                    >
                      <Copy className="h-3.5 w-3.5" aria-hidden /> Copy data
                    </button>
                  </div>
                </div>
              )
            })}

            <Btn onClick={() => copy(instruction(title, steps, txs, from, net.chainId), 'Instruction for your agent')}>
              <Copy className="h-4 w-4" aria-hidden /> Copy everything as an instruction for my agent
            </Btn>

            <Notice title="Before you start">
              In the Binance App, turn on Developer Mode for the Agentic Wallet (Agentic Wallet management, then Settings). It stays on for a limited time and needs a
              wallet balance under its cap. Run the steps in order and wait for each to confirm. {net.testnet ? 'Testnet may not be supported by your wallet; use mainnet for real use. ' : ''}
              Torntine has not run these commands, so check each preview against the summary above before you approve.
            </Notice>
          </div>
        ) : error ? null : (
          <p className="mt-4 text-sm text-[#9B9BA1]">Preparing your steps…</p>
        )}

        <div className="mt-5">
          <Btn variant="ghost" onClick={onClose}>
            Close
          </Btn>
        </div>
      </div>
    </div>
  )
}
