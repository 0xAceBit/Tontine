import { useEffect, useState } from 'react'
import { useReadContracts } from 'wagmi'
import type { Address } from 'viem'
import { circleAbi } from './abi'
import type { Net } from './chains'
import { useToken } from './useToken'

export const nowSec = () => Math.floor(Date.now() / 1000)

/** Current time in seconds, refreshed every 15 seconds. */
export function useNow(): number {
  const [now, setNow] = useState(nowSec)
  useEffect(() => {
    const t = setInterval(() => setNow(nowSec()), 15_000)
    return () => clearInterval(t)
  }, [])
  return now
}

/** Everything a circle screen needs, read from the circle contract itself. */
export interface RoundInfoT {
  pot: bigint
  paidBitmap: number
  claimed: boolean
  opensAt: number
  deadline: number
  shortfall: bigint
  topUpFunded: bigint
  topUpPaid: bigint
}

export interface MemberStatusT {
  isMember: boolean
  slot: number
  bond: bigint
  nextRound: number
  defaulted: boolean
  bondWithdrawn: boolean
  payoutClaimed: boolean
  owed: bigint
  shortfallOpen: boolean
  pendingNotices: number
}

export function useCircle(net: Net | undefined, circle: Address | undefined, me: Address | undefined) {
  const base = { abi: circleAbi, address: circle, chainId: net?.chainId } as const
  const head = useReadContracts({
    allowFailure: true,
    contracts: [
      { ...base, functionName: 'state' },
      { ...base, functionName: 'getMembers' },
      { ...base, functionName: 'memberStatus', args: me ? [me] : undefined },
      { ...base, functionName: 'requiredBond', args: me ? [me] : undefined },
      { ...base, functionName: 'topUpDue', args: me ? [me] : undefined },
    ],
    query: { enabled: Boolean(net && circle), refetchInterval: 10_000 },
  })
  const [stateR, membersR, statusR, bondR, topUpR] = head.data ?? []
  const info = stateR?.status === 'success' ? stateR.result : undefined
  const members = membersR?.status === 'success' ? (membersR.result) : []
  const mine = statusR?.status === 'success' ? statusR.result : undefined
  const requiredBond = bondR?.status === 'success' ? (bondR.result) : undefined
  const topUpDue = topUpR?.status === 'success' ? (topUpR.result) : 0n
  const count = info?.memberCount ?? 0

  const rounds = useReadContracts({
    allowFailure: true,
    contracts: Array.from({ length: count }, (_, r) => ({ ...base, functionName: 'roundInfo' as const, args: [BigInt(r)] as const })),
    query: { enabled: Boolean(info?.started && count > 0), refetchInterval: 10_000 },
  })
  const roundInfos: Array<RoundInfoT | undefined> = (rounds.data ?? []).map((r) => (r.status === 'success' ? (r.result as RoundInfoT) : undefined))

  const statuses = useReadContracts({
    allowFailure: true,
    contracts: members.map((m) => ({ ...base, functionName: 'memberStatus' as const, args: [m] as const })),
    query: { enabled: members.length > 0, refetchInterval: 10_000 },
  })
  const memberStatuses: Array<MemberStatusT | undefined> = (statuses.data ?? []).map((s) => (s.status === 'success' ? (s.result as MemberStatusT) : undefined))

  const token = useToken(net, info?.token, me, circle)

  return {
    info,
    members,
    mine: mine?.isMember ? mine : undefined,
    requiredBond,
    topUpDue,
    roundInfos,
    memberStatuses,
    token,
    isLoading: head.isLoading,
    loadFailed: !head.isLoading && !info,
    refetch: () => {
      void head.refetch()
      void rounds.refetch()
      void statuses.refetch()
      void token.refetch()
    },
  }
}

export type CircleData = ReturnType<typeof useCircle>
