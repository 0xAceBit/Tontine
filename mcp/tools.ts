import { encodeFunctionData, getAbiItem, isAddress, zeroAddress, type Abi, type AbiEvent, type Address, type Hex } from 'viem'
import { agentIdAbi, circleAbi, erc20Abi, factoryAbi, registryAbi, vaultAbi } from '../src/app/abi'
import type { McpConfig } from './config'
import { AGENTIC_WALLET_NOTE, BNB_RISK_NOTICE, CONFIRMATION_NOTICE, ToolError, amount, iso, money, safeSymbol } from './format'
import { scanEvent } from './scan'

/*
 * Read-only tools for a person's own agent. Every function here either reads the chain or builds
 * UNSIGNED transaction data. There is no signer, no stored session and no way to send anything.
 */

interface CircleState {
  started: boolean
  finalized: boolean
  joined: number
  memberCount: number
  startTime: number
  currentRound: number
  contribution: bigint
  roundDuration: number
  graceDuration: number
  token: Address
  inviteOnly: boolean
}
interface MemberStatus {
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
interface RoundInfo {
  pot: bigint
  paidBitmap: number
  claimed: boolean
  opensAt: number
  deadline: number
  shortfall: bigint
  topUpFunded: bigint
  topUpPaid: bigint
}
interface Plan {
  owner: Address
  minIntervalSeconds: number
  maxSlippageBps: number
  lastStackedAt: number
  token: Address
  remaining: bigint
  perBuyAmount: bigint
}

const ev = (abi: Abi, name: string) => getAbiItem({ abi, name }) as AbiEvent

export function parseAddress(value: unknown, label: string): Address {
  if (typeof value !== 'string' || !isAddress(value) || value.toLowerCase() === zeroAddress) throw new ToolError('invalid_input', `${label} must be a valid 0x address.`)
  return value
}

export function parsePlanId(value: unknown): bigint {
  const text = typeof value === 'number' || typeof value === 'bigint' ? String(value) : value
  if (typeof text !== 'string' || !/^\d{1,30}$/.test(text) || BigInt(text) === 0n) throw new ToolError('invalid_input', 'planId must be a positive whole number.')
  return BigInt(text)
}

async function chainNow(cfg: McpConfig): Promise<number> {
  const block = await cfg.client.getBlock({ blockTag: 'latest' })
  return Number(block.timestamp)
}

async function requireCircle(cfg: McpConfig, circle: Address): Promise<CircleState> {
  const known = await cfg.client.readContract({ abi: factoryAbi, address: cfg.factory, functionName: 'isCircle', args: [circle] })
  if (!known) throw new ToolError('not_a_circle', 'That address is not a circle created by the Torntine factory on this network.')
  return (await cfg.client.readContract({ abi: circleAbi, address: circle, functionName: 'state' })) as unknown as CircleState
}

async function tokenInfo(cfg: McpConfig, token: Address) {
  const [decimals, symbol] = await Promise.all([
    cfg.client.readContract({ abi: erc20Abi, address: token, functionName: 'decimals' }),
    cfg.client.readContract({ abi: erc20Abi, address: token, functionName: 'symbol' }).catch(() => 'TOKEN'),
  ])
  return { decimals: Number(decimals), symbol: safeSymbol(symbol) }
}

const readRound = async (cfg: McpConfig, circle: Address, r: number) =>
  (await cfg.client.readContract({ abi: circleAbi, address: circle, functionName: 'roundInfo', args: [BigInt(r)] })) as unknown as RoundInfo
const readMember = async (cfg: McpConfig, circle: Address, member: Address) =>
  (await cfg.client.readContract({ abi: circleAbi, address: circle, functionName: 'memberStatus', args: [member] })) as unknown as MemberStatus

const phaseText = (s: CircleState): string =>
  s.finalized ? 'Finished' : !s.started ? `Waiting for members (${s.joined} of ${s.memberCount})` : `Round ${Math.min(s.currentRound + 1, s.memberCount)} of ${s.memberCount}`

/** Reputation record for one wallet. */
export async function getReputation(cfg: McpConfig, addressInput: unknown) {
  const address = parseAddress(addressInput, 'address')
  const c = cfg.client
  const [stats, score, held, ...tiers] = await Promise.all([
    c.readContract({ abi: registryAbi, address: cfg.registry, functionName: 'stats', args: [address] }),
    c.readContract({ abi: registryAbi, address: cfg.registry, functionName: 'score', args: [address] }),
    c.readContract({ abi: agentIdAbi, address: cfg.agentId, functionName: 'balanceOf', args: [address] }),
    ...[0, 1, 2, 3, 4, 5].map((i) => c.readContract({ abi: registryAbi, address: cfg.registry, functionName: 'tierBpsAt', args: [BigInt(i)] }).catch(() => undefined)),
  ])
  const s = stats as unknown as { completedCircles: number; onTimeContributions: number; defaults: number; activeDefault: boolean; largestCleanContribution: bigint; tierBps: number }
  const table = tiers.flatMap((t, i) => (t === undefined ? [] : [{ completedCircles: i, depositPercent: Number(t) / 100 }]))
  return {
    address,
    holdsAgentId: (held as bigint) > 0n,
    completedCircles: s.completedCircles,
    onTimeContributions: s.onTimeContributions,
    defaults: s.defaults,
    hasUnresolvedDefault: s.activeDefault,
    largestCleanContributionRaw: s.largestCleanContribution.toString(),
    currentDepositPercent: s.tierBps / 100,
    score: Number(score),
    tierTable: table,
    summary:
      `${s.completedCircles} circle(s) completed, ${s.onTimeContributions} on-time payment(s), ${s.defaults} default(s). ` +
      `Deposit is ${s.tierBps / 100}% of the full amount${s.activeDefault ? '. An unpaid shortfall currently blocks joining new circles until it is repaid' : ''}.`,
    note: 'Read from the onchain registry. Names and personal details are never returned.',
  }
}

/** Public status of one circle. circleId is the circle contract address. */
export async function getCircleStatus(cfg: McpConfig, circleInput: unknown) {
  const circle = parseAddress(circleInput, 'circleId')
  const s = await requireCircle(cfg, circle)
  const tok = await tokenInfo(cfg, s.token)
  const members = (await cfg.client.readContract({ abi: circleAbi, address: circle, functionName: 'getMembers' })) as readonly Address[]
  const statuses = await Promise.all(members.map((m) => readMember(cfg, circle, m)))
  const rounds = s.started ? await Promise.all(Array.from({ length: s.memberCount }, (_, r) => readRound(cfg, circle, r))) : []
  const now = await chainNow(cfg)
  const cur = Math.min(s.currentRound, Math.max(0, s.memberCount - 1))
  const curInfo = rounds[cur]
  return {
    circle,
    network: cfg.chainId,
    phase: phaseText(s),
    started: s.started,
    finalized: s.finalized,
    inviteOnly: s.inviteOnly,
    membersJoined: s.joined,
    memberCount: s.memberCount,
    contributionPerRound: amount(s.contribution, tok.decimals, tok.symbol),
    potPerRound: amount(s.contribution * BigInt(s.memberCount), tok.decimals, tok.symbol),
    roundLengthSeconds: s.roundDuration,
    graceSeconds: s.graceDuration,
    startedAt: s.started ? iso(s.startTime) : null,
    currentRound: s.started && !s.finalized ? cur + 1 : null,
    members: members.map((address, i) => ({
      slot: i + 1,
      address,
      paidCurrentRound: curInfo ? (curInfo.paidBitmap & (1 << i)) !== 0 : null,
      missedAPayment: statuses[i]?.defaulted ?? false,
      shortfallOwed: statuses[i] ? amount(statuses[i].owed, tok.decimals, tok.symbol) : null,
      receivesInRound: i + 1,
    })),
    rounds: rounds.map((r, i) => ({
      round: i + 1,
      recipient: members[i] ?? null,
      opensAt: iso(r.opensAt),
      paymentDeadline: iso(r.deadline),
      paid: `${popcount(r.paidBitmap)} of ${s.memberCount}`,
      pot: amount(r.pot, tok.decimals, tok.symbol),
      payoutClaimed: r.claimed,
      deadlinePassed: now > r.deadline,
    })),
    summary: `${phaseText(s)}. Each member pays ${money(s.contribution, tok.decimals, tok.symbol)} per round.`,
  }
}

const popcount = (n: number): number => {
  let c = 0
  for (let v = n; v > 0; v >>= 1) c += v & 1
  return c
}

type DueStatus = 'can_pay_now' | 'not_open_yet' | 'overdue_needs_cover' | 'all_settled' | 'not_started'

/** Everything this wallet owes or is owed across the circles it belongs to. */
export async function getUpcomingDues(cfg: McpConfig, addressInput: unknown) {
  const member = parseAddress(addressInput, 'address')
  const scan = await scanEvent(cfg.client, { event: ev(circleAbi, 'Joined'), args: { member }, deployBlock: cfg.deployBlock })
  const candidates = [...new Set(scan.logs.map((l) => l.address.toLowerCase()))] as Address[]
  const verified: Address[] = []
  for (const c of candidates) {
    if (await cfg.client.readContract({ abi: factoryAbi, address: cfg.factory, functionName: 'isCircle', args: [c] })) verified.push(c)
  }
  const now = await chainNow(cfg)
  const dues: Array<Record<string, unknown>> = []
  const other: Array<Record<string, unknown>> = []
  for (const circle of verified) {
    const s = (await cfg.client.readContract({ abi: circleAbi, address: circle, functionName: 'state' })) as unknown as CircleState
    const mine = await readMember(cfg, circle, member)
    if (!mine.isMember) continue
    const tok = await tokenInfo(cfg, s.token)
    const base = { circleId: circle, phase: phaseText(s), token: tok.symbol }
    if (!s.started) {
      dues.push({ ...base, status: 'not_started' satisfies DueStatus, note: `Waiting for members (${s.joined} of ${s.memberCount}). Nothing is due yet.` })
      continue
    }
    const r = mine.nextRound
    if (r < s.memberCount) {
      const info = await readRound(cfg, circle, r)
      const status: DueStatus = now < info.opensAt ? 'not_open_yet' : now <= info.deadline ? 'can_pay_now' : 'overdue_needs_cover'
      dues.push({
        ...base,
        status,
        round: r + 1,
        amount: amount(s.contribution, tok.decimals, tok.symbol),
        opensAt: iso(info.opensAt),
        deadline: iso(info.deadline),
        secondsLeft: Math.max(0, info.deadline - now),
        howToAct: status === 'can_pay_now' ? 'Call prepare_contribution with this circleId and your address.' : status === 'overdue_needs_cover' ? 'The payment window has closed. Anyone can mark it missed; it is then covered from the deposit.' : 'Not open yet.',
      })
    } else {
      dues.push({ ...base, status: 'all_settled' satisfies DueStatus, note: 'All of your payments in this circle are settled.' })
    }
    // Things the member can claim or repay. Informational: the app handles these, there is no prepare tool for them.
    const slotInfo = await readRound(cfg, circle, mine.slot)
    const full = (1 << s.memberCount) - 1
    if (!slotInfo.claimed && (slotInfo.paidBitmap === full || now > slotInfo.deadline)) other.push({ ...base, action: 'payout_available', round: mine.slot + 1, potSoFar: amount(slotInfo.pot, tok.decimals, tok.symbol) })
    if (mine.owed > 0n) other.push({ ...base, action: 'shortfall_to_repay', owed: amount(mine.owed, tok.decimals, tok.symbol), note: 'An unpaid shortfall blocks joining new circles until repaid.' })
    const topUp = (await cfg.client.readContract({ abi: circleAbi, address: circle, functionName: 'topUpDue', args: [member] })) as bigint
    if (topUp > 0n) other.push({ ...base, action: 'top_up_available', amount: amount(topUp, tok.decimals, tok.symbol) })
  }
  dues.sort((a, b) => Number((a.secondsLeft as number | undefined) ?? Number.MAX_SAFE_INTEGER) - Number((b.secondsLeft as number | undefined) ?? Number.MAX_SAFE_INTEGER))
  return {
    address: member,
    network: cfg.chainId,
    circlesFound: verified.length,
    dues,
    otherActions: other,
    scan: { fromBlock: scan.fromBlock.toString(), toBlock: scan.toBlock.toString(), complete: !scan.partial },
    caveat: scan.partial ? 'No deployment block is configured, so only recent history was searched. Older circles may be missing.' : undefined,
    summary: `${dues.filter((d) => d.status === 'can_pay_now').length} payment(s) can be made now across ${verified.length} circle(s).`,
  }
}

const tx = (cfg: McpConfig, from: Address, to: Address, data: Hex, step: number, description: string, simulated: boolean | 'after_previous_step') => ({
  step,
  description,
  chainId: cfg.chainId,
  from,
  to,
  data,
  value: '0',
  simulated,
  /** For a Binance Agentic Wallet: previews only. Nothing is sent by this command. */
  binancePreviewCommand: `baw contract-call preview --binanceChainId ${cfg.chainId} --from ${from} --to ${to} --inputData ${data} --json`,
})

function blocked(reason: string) {
  return { ready: false as const, blockedReason: reason, transactions: [] as never[], requiresUserConfirmation: true as const, notice: CONFIRMATION_NOTICE }
}

/** Unsigned transaction proposal for the member's next payment. */
export async function prepareContribution(cfg: McpConfig, circleInput: unknown, memberInput: unknown) {
  const circle = parseAddress(circleInput, 'circleId')
  const member = parseAddress(memberInput, 'member')
  const s = await requireCircle(cfg, circle)
  const tok = await tokenInfo(cfg, s.token)
  const pay = (v: bigint) => money(v, tok.decimals, tok.symbol)
  const held = (await cfg.client.readContract({ abi: agentIdAbi, address: cfg.agentId, functionName: 'balanceOf', args: [member] })) as bigint
  if (held === 0n) return blocked('This wallet does not hold an Agent ID, so the circle will not accept its payment.')
  if (!s.started) return blocked('The circle has not started yet, so no payment is due.')
  const mine = await readMember(cfg, circle, member)
  if (!mine.isMember) return blocked('This wallet is not a member of that circle.')
  const r = mine.nextRound
  if (r >= s.memberCount) return blocked('All of this wallet\u2019s payments in the circle are already settled.')
  const info = await readRound(cfg, circle, r)
  const now = await chainNow(cfg)
  if (now < info.opensAt) return blocked(`Round ${r + 1} opens at ${iso(info.opensAt)}.`)
  if (now > info.deadline) return blocked(`The window for round ${r + 1} closed at ${iso(info.deadline)}. The missed payment has to be marked as missed (anyone can do it) before later rounds can be paid.`)
  const [balance, allowance] = await Promise.all([
    cfg.client.readContract({ abi: erc20Abi, address: s.token, functionName: 'balanceOf', args: [member] }),
    cfg.client.readContract({ abi: erc20Abi, address: s.token, functionName: 'allowance', args: [member, circle] }),
  ])
  if (balance < s.contribution) return blocked(`Not enough ${tok.symbol}: the wallet has ${pay(balance)} and needs ${pay(s.contribution)}.`)

  const transactions: Array<ReturnType<typeof tx>> = []
  const needsApproval = allowance !== s.contribution
  let simulatedContribute: boolean | 'after_previous_step' = 'after_previous_step'
  if (needsApproval) {
    const data = encodeFunctionData({ abi: erc20Abi, functionName: 'approve', args: [circle, s.contribution] })
    await cfg.client.call({ account: member, to: s.token, data }).catch((e: unknown) => {
      throw new ToolError('simulation_failed', `The approval would fail: ${e instanceof Error ? e.message.split('\n')[0] : 'unknown error'}`)
    })
    transactions.push(tx(cfg, member, s.token, data, 1, `Allow the circle to take exactly ${pay(s.contribution)}. The allowance returns to zero after the payment.`, true))
  } else {
    simulatedContribute = true
  }
  const contributeData = encodeFunctionData({ abi: circleAbi, functionName: 'contribute' })
  if (simulatedContribute === true) {
    await cfg.client.call({ account: member, to: circle, data: contributeData }).catch((e: unknown) => {
      throw new ToolError('simulation_failed', `The payment would be rejected: ${e instanceof Error ? e.message.split('\n')[0] : 'unknown error'}`)
    })
  }
  transactions.push(tx(cfg, member, circle, contributeData, transactions.length + 1, `Pay round ${r + 1}: ${pay(s.contribution)} goes into the circle's pot.`, simulatedContribute))

  const lateNote = now > info.opensAt + s.roundDuration ? ' This payment is in the grace period, so it will not count as on time.' : ''
  return {
    ready: true as const,
    summary:
      `Pay round ${r + 1} of ${s.memberCount}: ${pay(s.contribution)} from ${member} into circle ${circle}. ` +
      (needsApproval ? `First a one-time approval of exactly ${pay(s.contribution)}, then the payment. ` : 'The exact approval is already in place. ') +
      `Window closes ${iso(info.deadline)}.${lateNote}`,
    moves: [
      { from: member, to: circle, amount: amount(s.contribution, tok.decimals, tok.symbol), purpose: `round ${r + 1} payment` },
    ],
    nothingElseMoves: true,
    windowCloses: iso(info.deadline),
    transactions,
    requiresUserConfirmation: true as const,
    notice: CONFIRMATION_NOTICE,
    agenticWalletNote: AGENTIC_WALLET_NOTE,
  }
}

/** Unsigned proposal to run one purchase of a plan. The owner's wallet must confirm it. */
export async function prepareStack(cfg: McpConfig, planInput: unknown, slippageInput?: unknown) {
  if (!cfg.vault || !cfg.router || !cfg.wbnb) throw new ToolError('not_configured', 'The stack vault, router or WBNB address is not configured for this network.')
  const planId = parsePlanId(planInput)
  const c = cfg.client
  const plan = (await c.readContract({ abi: vaultAbi, address: cfg.vault, functionName: 'getPlan', args: [planId] }).catch(() => {
    throw new ToolError('plan_not_found', 'There is no plan with that id.')
  })) as unknown as Plan
  const tok = await tokenInfo(cfg, plan.token)
  const owner = plan.owner
  if (plan.remaining === 0n) return blocked('This plan has no budget left. The owner can withdraw nothing further; create a new plan to continue.')
  const cap = plan.maxSlippageBps
  const slip = slippageInput === undefined ? Math.min(100, cap) : Number(slippageInput)
  if (!Number.isInteger(slip) || slip < 1 || slip > 10000) throw new ToolError('invalid_input', 'slippageBps must be a whole number of basis points, at least 1.')
  if (slip > cap) throw new ToolError('slippage_above_cap', `The plan's own cap is ${cap} basis points; ${slip} is above it.`)
  const [nextAt, now] = await Promise.all([c.readContract({ abi: vaultAbi, address: cfg.vault, functionName: 'nextStackAt', args: [planId] }), chainNow(cfg)])
  if (nextAt > BigInt(now)) return blocked(`The next purchase is allowed at ${iso(nextAt)}.`)
  const [amountIn, quotedOut, floorOut] = (await c.readContract({ abi: vaultAbi, address: cfg.vault, functionName: 'previewStack', args: [planId, slip] })) as unknown as readonly [bigint, bigint, bigint]
  const deadline = BigInt(now + 600)
  const data = encodeFunctionData({ abi: vaultAbi, functionName: 'stack', args: [planId, slip, floorOut, deadline] })
  await c.call({ account: owner, to: cfg.vault, data }).catch((e: unknown) => {
    throw new ToolError('simulation_failed', `The purchase would be rejected right now: ${e instanceof Error ? e.message.split('\n')[0] : 'unknown error'}`)
  })
  const bnb = (v: bigint) => `${trimBnb(v)} BNB`
  return {
    ready: true as const,
    summary:
      `Buy BNB with ${money(amountIn, tok.decimals, tok.symbol)} from plan #${planId} through PancakeSwap. ` +
      `Expected about ${bnb(quotedOut)}; the purchase is rejected if the result would be below ${bnb(floorOut)} (${slip / 100}% tolerance). ` +
      `The BNB is sent straight to ${owner}. This proposal expires at ${iso(deadline)}.`,
    moves: [
      { from: `plan #${planId} in the vault`, to: 'PancakeSwap router', amount: amount(amountIn, tok.decimals, tok.symbol), purpose: 'swap for BNB' },
      { from: 'PancakeSwap', to: owner, amount: { raw: quotedOut.toString(), formatted: `about ${bnb(quotedOut)}`, decimals: 18, symbol: 'BNB' }, purpose: 'BNB you receive (minimum enforced)' },
    ],
    minimumReceived: { raw: floorOut.toString(), formatted: bnb(floorOut) },
    expiresAt: iso(deadline),
    transactions: [tx(cfg, owner, cfg.vault, data, 1, `Run purchase for plan #${planId}. Only the plan owner's wallet can send this.`, true)],
    onlyPlanOwnerCanSend: owner,
    requiresUserConfirmation: true as const,
    riskWarning: BNB_RISK_NOTICE,
    notice: CONFIRMATION_NOTICE,
    agenticWalletNote: AGENTIC_WALLET_NOTE,
  }
}

function trimBnb(v: bigint): string {
  const s = v.toString().padStart(19, '0')
  const whole = s.slice(0, -18)
  const frac = s.slice(-18, -14).replace(/0+$/, '')
  return frac ? `${whole}.${frac}` : whole
}
