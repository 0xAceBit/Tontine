import type { AbiEvent, Address, PublicClient } from 'viem'

export interface LogRow {
  eventName: string
  args: Record<string, unknown>
  address: Address
  blockNumber: bigint
}

/** Used only when no deployment block is configured: a bounded recent window, never block 0. */
export const FALLBACK_LOOKBACK = 150_000n
const MAX_SPAN = 20_000n
const MIN_SPAN = 500n

export interface ScanResult {
  logs: LogRow[]
  fromBlock: bigint
  toBlock: bigint
  /** True when the scan did not start at the deployment block, so older events may be missing. */
  partial: boolean
}

/** Reads one event in adaptive block ranges. A failing range is halved before giving up. */
export async function scanEvent(
  client: PublicClient,
  spec: { address?: Address | Address[]; event: AbiEvent; args?: Record<string, unknown>; deployBlock?: bigint },
): Promise<ScanResult> {
  const head = await client.getBlockNumber()
  const known = spec.deployBlock !== undefined
  const from = spec.deployBlock ?? (head > FALLBACK_LOOKBACK ? head - FALLBACK_LOOKBACK : 0n)
  const logs: LogRow[] = []
  let cursor = from
  let span = MAX_SPAN
  while (cursor <= head) {
    const end = cursor + span - 1n > head ? head : cursor + span - 1n
    try {
      const rows = (await client.getLogs({ address: spec.address, event: spec.event, args: spec.args, fromBlock: cursor, toBlock: end } as never)) as unknown as Array<Record<string, unknown>>
      for (const row of rows) {
        logs.push({
          eventName: typeof row.eventName === 'string' ? row.eventName : spec.event.name,
          args: (row.args ?? {}) as Record<string, unknown>,
          address: row.address as Address,
          blockNumber: row.blockNumber as bigint,
        })
      }
      cursor = end + 1n
      span = span < MAX_SPAN ? span * 2n : span
    } catch (error) {
      if (span <= MIN_SPAN) throw error
      span = span / 2n
    }
  }
  return { logs, fromBlock: from, toBlock: head, partial: !known }
}
