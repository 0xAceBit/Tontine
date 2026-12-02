import { BaseError, ContractFunctionRevertedError, UserRejectedRequestError } from 'viem'

const COPY: Record<string, string> = {
  InvalidParameters: 'Those settings are outside the allowed range.',
  InviteRequired: 'This circle is invite-only. Open it from its invite link.',
  InvalidInvite: 'The invite code does not match this circle.',
  EnrollmentClosed: 'This circle is full or has already started.',
  SeatTaken: 'This wallet already has a seat in this circle.',
  NoAgentId: 'This wallet does not hold an Agent ID.',
  MintEnded: 'The Tontine Genesis mint window has ended.',
  SoldOut: 'All pieces of this collection have been minted.',
  CircleNotFromFactory: 'That is not a Torntine circle.',
  NotCircleMember: 'This wallet is not a member of that circle right now.',
  NoPurchaseYet: 'That Stack plan has no completed purchase yet.',
  AlreadyMinted: 'This wallet has already minted its Tontine Genesis piece.',
  InvalidToken: 'That piece does not exist.',
  ActiveDefault: 'You have an unpaid shortfall in another circle. Repay it there first.',
  NotMember: 'This wallet is not a member of this circle.',
  AgentIdNotHeld: 'This wallet no longer holds an Agent ID.',
  NothingDue: 'You have nothing left to pay in this circle.',
  NotStarted: 'The circle has not started yet.',
  RoundNotOpen: 'The next round has not opened yet.',
  RoundOverdue: 'That round is overdue. It has to be marked as missed before you can pay the next one.',
  GraceNotOver: 'The payment window, including grace, is still open.',
  AlreadyClaimed: 'This payout was already claimed.',
  RoundNotFunded: 'The round is not fully paid yet and its deadline has not passed.',
  NotFinished: 'The circle is not finished yet.',
  BondAlreadyWithdrawn: 'You already withdrew your deposit.',
  NothingToWithdraw: 'There is nothing left to withdraw.',
  NothingOwed: 'You do not owe anything in this circle.',
  NothingToClaim: 'There is nothing to claim.',
  AllowanceNotExact: 'The approval must equal the exact amount. Approve again.',
  InexactTransfer: 'The token delivered a different amount than requested.',
  InsufficientGas: 'Not enough gas was supplied. Try again with the wallet\u2019s suggested gas.',
  TokenNotAllowed: 'Only USDT and USDC are supported.',
  InvalidInviteHash: 'The invite code is invalid.',
  NotPlanOwner: 'Only the plan owner can do that.',
  PlanNotFound: 'That plan does not exist.',
  SlippageTooHigh: 'That slippage is above this plan\u2019s limit.',
  DeadlinePassed: 'The quote expired. Get a fresh quote and sign again.',
  NothingToStack: 'This plan has no budget left.',
  IntervalNotElapsed: 'The minimum wait between buys has not passed yet.',
  AmountOutZero: 'The minimum amount out cannot be zero.',
  OutputBelowMinimum: 'The price moved too far. Nothing was bought.',
  InexactSpend: 'The swap spent a different amount than expected. Nothing was bought.',
  NothingToRefund: 'There is nothing to refund for this wallet.',
  BnbRefundFailed: 'Your wallet could not receive the BNB refund.',
}

const ROUTER_COPY: [RegExp, string][] = [
  [/INSUFFICIENT_OUTPUT_AMOUNT/i, 'The price moved too far. Nothing was bought.'],
  [/EXPIRED/i, 'The quote expired. Get a fresh quote and sign again.'],
]

export function friendlyError(error: unknown): string {
  if (error instanceof BaseError) {
    if (error.walk((e) => e instanceof UserRejectedRequestError)) return 'Cancelled in your wallet.'
    const reverted = error.walk((e) => e instanceof ContractFunctionRevertedError)
    if (reverted instanceof ContractFunctionRevertedError) {
      const name = reverted.data?.errorName
      if (name && COPY[name]) return COPY[name]
      if (name) return `The contract rejected this (${name}).`
      const text = reverted.reason ?? reverted.shortMessage
      for (const [pattern, copy] of ROUTER_COPY) if (pattern.test(text)) return copy
    }
    for (const [pattern, copy] of ROUTER_COPY) if (pattern.test(error.message)) return copy
    return error.shortMessage
  }
  return error instanceof Error ? error.message : 'Something went wrong.'
}
