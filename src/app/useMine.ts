import { useMemo } from 'react'
import { useReadContracts } from 'wagmi'
import { getAbiItem, type Abi, type AbiEvent, type Address } from 'viem'
import { circleAbi, factoryAbi } from './abi'
import type { Net } from './chains'
import { useScan } from './events'
import { rememberedCircles } from './invites'

const ev = (abi: Abi, name: string) => getAbiItem({ abi, name }) as AbiEvent

/**
 * The circles this wallet created or joined, found from the wallet's own events and checked against the
 * factory. This is the wallet's own history, not a directory: nothing here can be searched by name.
 */
export function useMyCircles(net: Net | undefined, me: Address | undefined) {
  const joined = useScan(net, ['joined', me], net && me ? { events: [ev(circleAbi, 'Joined')], args: { member: me } } : undefined)
  const created = useScan(
    net,
    ['created', me],
    net?.factory && me ? { address: net.factory, events: [ev(factoryAbi, 'CircleCreated')], args: { creator: me } } : undefined,
  )

  const candidates = useMemo(() => {
    const set = new Set<string>()
    for (const l of joined.data?.logs ?? []) set.add(l.address.toLowerCase())
    for (const l of created.data?.logs ?? []) set.add(String(l.args.circle).toLowerCase())
    if (net) for (const a of rememberedCircles(net.chainId)) set.add(a.toLowerCase())
    return [...set] as Address[]
  }, [joined.data, created.data, net])

  const checks = useReadContracts({
    allowFailure: true,
    contracts: candidates.map((c) => ({ abi: factoryAbi, address: net?.factory, functionName: 'isCircle' as const, args: [c] as const, chainId: net?.chainId })),
    query: { enabled: Boolean(net?.factory && candidates.length > 0) },
  })
  const verified = candidates.filter((_, i) => checks.data?.[i]?.status === 'success' && checks.data[i].result === true)

  return {
    circles: verified.reverse(),
    isLoading: joined.isLoading || created.isLoading || checks.isLoading,
    error: joined.error ?? created.error,
    partial: Boolean(joined.data?.partial || created.data?.partial),
    refetch: () => {
      void joined.refetch()
      void created.refetch()
    },
  }
}

/** Counts this wallet's circle payments from events, to put its onchain on-time count in context. */
export function usePaymentCount(net: Net | undefined, me: Address | undefined, circles: Address[]) {
  const scan = useScan(net, ['payments', me], net && me ? { events: [ev(circleAbi, 'Contributed')], args: { member: me } } : undefined)
  const known = new Set(circles.map((c) => c.toLowerCase()))
  const total = (scan.data?.logs ?? []).filter((l) => known.has(l.address.toLowerCase())).length
  return { total, isLoading: scan.isLoading, error: scan.error, partial: Boolean(scan.data?.partial) }
}
