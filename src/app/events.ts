import { useQuery } from '@tanstack/react-query'
import { usePublicClient } from 'wagmi'
import type { AbiEvent, Address, PublicClient } from 'viem'
import type { Net } from './chains'

export interface LogRow {
  eventName: string
  args: Record<string, unknown>
  address: Address
  blockNumber: bigint
  logIndex: number
  transactionHash: `0x${string}`
}

/** Used only when the deployment block is unknown: a bounded recent window, never block 0. */
export const FALLBACK_LOOKBACK = 150_000n
const MAX_SPAN = 20_000n
const MIN_SPAN = 500n

export interface ScanSpec {
  address?: Address | Address[]
  events: readonly AbiEvent[]
  /** Indexed-argument filter, applied to every listed event that has those arguments. */
  args?: Record<string, unknown>
}

export interface ScanResult {
  logs: LogRow[]
  fromBlock: bigint
  toBlock: bigint
  /** True when the window did not start at the deployment block. */
  partial: boolean
}

/** Scans [from, head] in adaptive chunks. A failed chunk halves its span before giving up. */
export async function scanLogs(client: PublicClient, net: Net, spec: ScanSpec): Promise<ScanResult> {
  const head = await client.getBlockNumber()
  let from = net.deployBlock
  let partial = false
  if (from === 0n || from > head) {
    from = head > FALLBACK_LOOKBACK ? head - FALLBACK_LOOKBACK : 1n
    partial = true
  }
  const logs: LogRow[] = []
  let cursor = from
  let span = MAX_SPAN
  while (cursor <= head) {
    const end = cursor + span - 1n > head ? head : cursor + span - 1n
    try {
      const base = { address: spec.address, fromBlock: cursor, toBlock: end } as const
      let rows: unknown[]
      if (spec.args) {
        // Indexed filters apply per event, so query each event separately and merge.
        const parts = await Promise.all(spec.events.map((event) => client.getLogs({ ...base, event, args: spec.args } as never)))
        rows = parts.flat()
      } else {
        rows = (await client.getLogs({ ...base, events: spec.events } as never))
      }
      for (const row of rows as Array<Record<string, unknown>>) {
        logs.push({
          eventName: typeof row.eventName === 'string' ? row.eventName : spec.events[0].name,
          args: (row.args ?? {}) as Record<string, unknown>,
          address: row.address as Address,
          blockNumber: row.blockNumber as bigint,
          logIndex: Number(row.logIndex ?? 0),
          transactionHash: row.transactionHash as `0x${string}`,
        })
      }
      cursor = end + 1n
      if (span < MAX_SPAN) span *= 2n
    } catch (error) {
      if (span <= MIN_SPAN) throw error
      span /= 2n
    }
  }
  logs.sort((a, b) => (a.blockNumber === b.blockNumber ? a.logIndex - b.logIndex : a.blockNumber < b.blockNumber ? -1 : 1))
  return { logs, fromBlock: from, toBlock: head, partial }
}

/** Cached, event-based reads. `key` must change with every input that affects the query. */
export function useScan(net: Net | undefined, key: unknown[], spec: ScanSpec | undefined) {
  const client = usePublicClient({ chainId: net?.chainId })
  return useQuery({
    queryKey: ['scan', net?.chainId, ...key],
    enabled: Boolean(net && client && spec),
    staleTime: 20_000,
    queryFn: async () => scanLogs(client as PublicClient, net as Net, spec as ScanSpec),
  })
}
