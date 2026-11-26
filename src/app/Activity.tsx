import { Activity as ActivityIcon } from 'lucide-react'
import type { LogRow } from './events'
import { addressUrl, txUrl, type Net } from './chains'
import { fmtAmount, shortAddr } from './format'
import { Empty, ErrorBox, ExternalA, Loading, Notice } from './ui'

function describe(row: LogRow, decimals: number, symbol: string): string {
  const a = row.args
  const money = (v: unknown) => `${fmtAmount(v as bigint, decimals)} ${symbol}`
  const who = (v: unknown) => (typeof v === 'string' ? shortAddr(v) : 'someone')
  switch (row.eventName) {
    case 'Joined':
      return `${who(a.member)} joined and posted a ${money(a.bond)} deposit`
    case 'Left':
      return `${who(a.member)} left and took back ${money(a.bond)}`
    case 'Started':
      return 'The circle started'
    case 'Contributed':
      return `${who(a.member)} paid ${money(a.amount)} for round ${Number(a.round) + 1}`
    case 'DefaultCovered':
      return `${who(a.member)} missed round ${Number(a.round) + 1}; ${money(a.covered)} was covered from their deposit`
    case 'Claimed':
      return `${who(a.member)} claimed ${money(a.amount)} for round ${Number(a.round) + 1}`
    case 'Finalized':
      return 'The circle finished'
    case 'BondWithdrawn':
      return `${who(a.member)} withdrew ${money(a.amount)} of their deposit`
    case 'ShortfallRepaid':
      return `${who(a.member)} repaid ${money(a.amount)} of a shortfall`
    case 'TopUpClaimed':
      return `${who(a.member)} claimed a ${money(a.amount)} top-up for round ${Number(a.round) + 1}`
    default:
      return row.eventName
  }
}

interface Props {
  net: Net
  logs: LogRow[] | undefined
  loading: boolean
  error: unknown
  partial?: boolean
  decimals?: number
  symbol?: string
  render?: (row: LogRow) => string
  limit?: number
  retry?: () => void
}

/** Events-based activity feed. Reads only logs; nothing here is simulated. */
export function Activity({ net, logs, loading, error, partial, decimals = 18, symbol = '', render, limit = 12, retry }: Props) {
  if (loading) return <Loading label="Reading onchain activity" />
  if (error) return <ErrorBox message="Could not read activity from the network." onRetry={retry} />
  const rows = [...(logs ?? [])].reverse().slice(0, limit)
  return (
    <div className="space-y-3">
      {partial ? <Notice>Showing recent activity only, because this network has no deployment block set.</Notice> : null}
      {rows.length === 0 ? (
        <Empty title="No activity yet">Payments, claims and joins will appear here as they happen onchain.</Empty>
      ) : (
        <ul className="space-y-2">
          {rows.map((row) => (
            <li key={`${row.transactionHash}-${row.logIndex}`} className="flex gap-3 rounded-2xl bg-white/[0.05] p-3 text-sm">
              <ActivityIcon className="mt-0.5 h-4 w-4 shrink-0 text-[#9B9BA1]" aria-hidden />
              <div className="min-w-0">
                <p className="text-pretty">{render ? render(row) : describe(row, decimals, symbol)}</p>
                <p className="mt-0.5 text-xs text-[#9B9BA1]">
                  <ExternalA href={txUrl(net, row.transactionHash)}>Transaction</ExternalA>
                  {' \u00b7 '}
                  <ExternalA href={addressUrl(net, row.address)}>Contract</ExternalA>
                </p>
              </div>
            </li>
          ))}
        </ul>
      )}
    </div>
  )
}
