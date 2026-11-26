import type { useWriteContract } from 'wagmi'
import { erc20Abi, type Address } from 'viem'
import { circleAbi } from './abi'
import type { Net } from './chains'
import { fmtAmount, shortAddr } from './format'
import type { FlowStep } from './TxFlow'

export type Write = ReturnType<typeof useWriteContract>['writeContractAsync']

export interface Tok {
  address: Address
  symbol: string
  decimals: number
}

interface Ctx {
  write: Write
  net: Net
  circle: Address
  tok: Tok
}

const money = (tok: Tok, v: bigint) => `${fmtAmount(v, tok.decimals)} ${tok.symbol}`

/** Exact-amount approval. The contract rejects anything else and resets the approval to zero after use. */
export function approveStep(c: Ctx, spender: Address, spenderLabel: string, amount: bigint): FlowStep {
  return {
    title: `Approve exactly ${money(c.tok, amount)}`,
    lines: [
      { label: 'Funds that move', value: 'None yet. This only sets an allowance.', kind: 'info' },
      { label: 'Allowance set', value: `${money(c.tok, amount)} for ${spenderLabel}`, kind: 'out' },
      { label: 'Spender', value: shortAddr(spender), kind: 'info' },
      { label: 'After use', value: 'The allowance returns to zero. It is never unlimited.', kind: 'info' },
    ],
    run: () => c.write({ abi: erc20Abi, address: c.tok.address, functionName: 'approve', args: [spender, amount], chainId: c.net.chainId }),
  }
}

export function joinSteps(c: Ctx, bond: bigint, allowance: bigint | undefined, code?: `0x${string}`): FlowStep[] {
  const steps: FlowStep[] = []
  if (allowance !== bond) steps.push(approveStep(c, c.circle, 'this circle', bond))
  steps.push({
    title: 'Join the circle',
    lines: [
      { label: 'Leaves your wallet', value: money(c.tok, bond), kind: 'out' },
      { label: 'Goes to', value: `This circle (${shortAddr(c.circle)}), held as your deposit`, kind: 'info' },
      { label: 'You get back', value: 'Your remaining deposit when the circle finishes, or at once if you leave before it starts', kind: 'in' },
      { label: 'Your payout slot', value: 'Your place in the order of joining', kind: 'info' },
    ],
    run: () =>
      code
        ? c.write({ abi: circleAbi, address: c.circle, functionName: 'joinWithCode', args: [code], chainId: c.net.chainId })
        : c.write({ abi: circleAbi, address: c.circle, functionName: 'join', chainId: c.net.chainId }),
  })
  return steps
}

export function contributeSteps(c: Ctx, amount: bigint, allowance: bigint | undefined, round: number): FlowStep[] {
  const steps: FlowStep[] = []
  if (allowance !== amount) steps.push(approveStep(c, c.circle, 'this circle', amount))
  steps.push({
    title: `Pay round ${round + 1}`,
    lines: [
      { label: 'Leaves your wallet', value: money(c.tok, amount), kind: 'out' },
      { label: 'Goes to', value: `This circle (${shortAddr(c.circle)}), added to round ${round + 1}'s pot`, kind: 'info' },
      { label: 'Paid out to', value: 'The member whose turn this round is, when they claim it', kind: 'info' },
    ],
    run: () => c.write({ abi: circleAbi, address: c.circle, functionName: 'contribute', chainId: c.net.chainId }),
  })
  return steps
}

export function repaySteps(c: Ctx, owed: bigint, allowance: bigint | undefined): FlowStep[] {
  const steps: FlowStep[] = []
  if (allowance !== owed) steps.push(approveStep(c, c.circle, 'this circle', owed))
  steps.push({
    title: 'Repay your shortfall',
    lines: [
      { label: 'Leaves your wallet', value: money(c.tok, owed), kind: 'out' },
      { label: 'Goes to', value: 'Members who were short. They claim it themselves.', kind: 'info' },
      { label: 'Effect', value: 'Clears the block on joining new circles. Your full-deposit rule stays.', kind: 'info' },
    ],
    run: () => c.write({ abi: circleAbi, address: c.circle, functionName: 'repayShortfall', chainId: c.net.chainId }),
  })
  return steps
}

export function leaveStep(c: Ctx, bond: bigint): FlowStep {
  return {
    title: 'Leave the circle',
    lines: [
      { label: 'Arrives in your wallet', value: money(c.tok, bond), kind: 'in' },
      { label: 'From', value: `This circle (${shortAddr(c.circle)}), your full deposit`, kind: 'info' },
      { label: 'Effect', value: 'You give up your seat. Later members move up one place.', kind: 'info' },
    ],
    run: () => c.write({ abi: circleAbi, address: c.circle, functionName: 'leave', chainId: c.net.chainId }),
  }
}

export function claimStep(c: Ctx, round: number, pot: bigint, final: boolean): FlowStep {
  return {
    title: `Claim round ${round + 1} payout`,
    lines: [
      { label: 'Arrives in your wallet', value: final ? money(c.tok, pot) : `Up to ${money(c.tok, pot)}`, kind: 'in' },
      { label: 'From', value: `This circle (${shortAddr(c.circle)}), round ${round + 1}'s pot`, kind: 'info' },
      { label: 'Note', value: 'If members missed payments and their deposits ran short, the pot can be smaller.', kind: 'info' },
    ],
    run: () => c.write({ abi: circleAbi, address: c.circle, functionName: 'claimPayout', chainId: c.net.chainId }),
  }
}

export function topUpStep(c: Ctx, amount: bigint): FlowStep {
  return {
    title: 'Claim your top-up',
    lines: [
      { label: 'Arrives in your wallet', value: money(c.tok, amount), kind: 'in' },
      { label: 'From', value: 'A member repaying a shortfall in your round', kind: 'info' },
    ],
    run: () => c.write({ abi: circleAbi, address: c.circle, functionName: 'claimTopUp', chainId: c.net.chainId }),
  }
}

export function coverStep(c: Ctx, member: Address, round: number, contribution: bigint, bond: bigint): FlowStep {
  const covered = bond < contribution ? bond : contribution
  return {
    title: 'Mark a missed payment',
    lines: [
      { label: 'Funds that move', value: 'None leave your wallet. This is bookkeeping inside the circle.', kind: 'info' },
      { label: 'Member', value: shortAddr(member), kind: 'info' },
      { label: 'Round', value: String(round + 1), kind: 'info' },
      { label: 'Covered from their deposit', value: `Up to ${money(c.tok, covered)} (their own round costs them nothing extra)`, kind: 'info' },
      { label: 'Effect', value: 'A default is recorded on their Agent ID. Their deposit is used, never yours.', kind: 'info' },
    ],
    run: () => c.write({ abi: circleAbi, address: c.circle, functionName: 'coverDefault', args: [member], chainId: c.net.chainId }),
  }
}

export function withdrawSteps(c: Ctx, bond: bigint): FlowStep[] {
  return [
    {
      title: 'Withdraw your deposit',
      lines: [
        { label: 'Arrives in your wallet', value: money(c.tok, bond), kind: 'in' },
        { label: 'From', value: `This circle (${shortAddr(c.circle)}), your remaining deposit`, kind: 'info' },
        { label: 'Note', value: 'Anything used to cover your missed payments is not returned.', kind: 'info' },
      ],
      run: () => c.write({ abi: circleAbi, address: c.circle, functionName: 'withdrawBond', chainId: c.net.chainId }),
    },
  ]
}

export function finalizeStep(c: Ctx): FlowStep {
  return {
    title: 'Finish the circle',
    lines: [
      { label: 'Funds that move', value: 'None. This closes the circle and records results.', kind: 'info' },
      { label: 'Effect', value: 'Clean members earn credit on their Agent ID.', kind: 'info' },
    ],
    run: () => c.write({ abi: circleAbi, address: c.circle, functionName: 'finalize', chainId: c.net.chainId }),
  }
}
