import { afterAll, beforeAll, describe, expect, test } from 'bun:test'
import { readFileSync, readdirSync } from 'node:fs'
import { join } from 'node:path'
import { Client } from '@modelcontextprotocol/sdk/client/index.js'
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js'
import { createPublicClient, createWalletClient, decodeFunctionData, http, parseAbi, type Address, type Hex } from 'viem'
import { bscTestnet } from 'viem/chains'
import { circleAbi, erc20Abi, factoryAbi, vaultAbi } from '../../src/app/abi'
import { loadConfig, type McpConfig } from '../config'
import { ToolError } from '../format'
import { getCircleStatus, getReputation, getUpcomingDues, prepareContribution, prepareStack } from '../tools'

/*
 * End-to-end test on a local chain (anvil, chain id 97) with the real contracts and the testnet mocks.
 * Accounts are anvil's unlocked accounts, so this test holds no private keys. The prepared transactions
 * are sent here only to prove the data is correct: the service itself can never send anything.
 */

const PORT = 8599
const RPC = `http://127.0.0.1:${PORT}`
const ROOT = join(import.meta.dir, '..', '..')
const E18 = 10n ** 18n

const mockAbi = parseAbi(['function mint(address to, uint256 amount)'])
const agentAbi = parseAbi(['function mint(address to, uint256 tokenId)'])
const routerMockAbi = parseAbi(['function setRate(uint256 newRate)'])
const planCountAbi = parseAbi(['function planCount() view returns (uint256)'])

let anvil: ReturnType<typeof Bun.spawn>
let cfg: McpConfig
let env: Record<string, string>
let accounts: Address[] = []
let usdc: Address
let circle: Address
let vault: Address
const pub = createPublicClient({ chain: bscTestnet, transport: http(RPC) })
const wallet = createWalletClient({ chain: bscTestnet, transport: http(RPC) })

async function sendTx(from: Address, to: Address, data: Hex) {
  const hash = await wallet.sendTransaction({ account: from, to, data, value: 0n })
  const receipt = await pub.waitForTransactionReceipt({ hash })
  expect(receipt.status).toBe('success')
}

async function write(from: Address, address: Address, abi: Parameters<typeof wallet.writeContract>[0]['abi'], functionName: string, args: readonly unknown[]) {
  const hash = await wallet.writeContract({ account: from, address, abi, functionName, args } as never)
  const receipt = await pub.waitForTransactionReceipt({ hash })
  expect(receipt.status).toBe('success')
}

async function advance(seconds: number) {
  await pub.request({ method: 'evm_increaseTime', params: [seconds] } as never)
  await pub.request({ method: 'evm_mine', params: [] } as never)
}

function run(cmd: string[]) {
  const p = Bun.spawnSync(cmd, { cwd: ROOT, stdout: 'pipe', stderr: 'pipe' })
  const out = p.stdout.toString()
  if (p.exitCode !== 0) throw new Error(`${cmd.join(' ')} failed:\n${out}\n${p.stderr.toString()}`)
  return out
}

const pick = (out: string, label: string): Address => {
  const m = new RegExp(`${label}\\s+(0x[0-9a-fA-F]{40})`).exec(out)
  if (!m) throw new Error(`missing ${label} in deploy output`)
  return m[1] as Address
}

beforeAll(async () => {
  anvil = Bun.spawn(['anvil', '--chain-id', '97', '--port', String(PORT), '--silent'], { stdout: 'ignore', stderr: 'ignore' })
  for (let i = 0; i < 50; i++) {
    try {
      await pub.getBlockNumber()
      break
    } catch {
      await Bun.sleep(200)
    }
  }
  accounts = (await pub.request({ method: 'eth_accounts', params: [] } as never)) as Address[]
  const deployer = accounts[0] as Address

  const out = run(['forge', 'script', 'contracts/script/DeployCirclesTestnet.s.sol', '--rpc-url', RPC, '--broadcast', '--unlocked', '--sender', deployer])
  const agent = pick(out, 'MockAgentId')
  usdc = pick(out, 'MockUSDC')
  const usdt = pick(out, 'MockUSDT')
  const registry = pick(out, 'ReputationRegistry')
  const factory = pick(out, 'CircleFactory')

  const create = (target: string, args: string[]) => {
    const json = run(['forge', 'create', target, '--rpc-url', RPC, '--unlocked', '--from', deployer, '--broadcast', '--json', '--constructor-args', ...args])
    return JSON.parse(json.slice(json.indexOf('{'))).deployedTo as Address
  }
  const router = create('contracts/mocks/MockRouter.sol:MockRouter', [usdt, String(E18 / 1000n)])
  vault = create('contracts/StackVault.sol:StackVault', [router, usdt, usdc, usdt])
  await pub.request({ method: 'anvil_setBalance', params: [router, '0x56BC75E2D63100000'] } as never)

  env = {
    TONTINE_CHAIN_ID: '97',
    TONTINE_RPC_URL: RPC,
    TONTINE_FACTORY: factory,
    TONTINE_REGISTRY: registry,
    TONTINE_VAULT: vault,
    TONTINE_AGENT_ID: agent,
    TONTINE_ROUTER: router,
    TONTINE_WBNB: usdt,
    TONTINE_DEPLOY_BLOCK: '0',
  }
  cfg = loadConfig(env)

  // Five members with Agent IDs and tokens.
  const members = accounts.slice(1, 6)
  for (const [i, m] of members.entries()) {
    await write(deployer, agent, agentAbi, 'mint', [m, BigInt(i + 1)])
    await write(deployer, usdc, mockAbi, 'mint', [m, 10_000n * E18])
  }
  await write(deployer, factory, factoryAbi, 'createCircle', [usdc, 100n * E18, 5, 86_400, 3_600])
  const logs = await pub.getContractEvents({ abi: factoryAbi, address: factory, eventName: 'CircleCreated', fromBlock: 0n })
  circle = (logs[0]?.args as { circle: Address }).circle
  for (const m of members) {
    const bond = (await pub.readContract({ abi: circleAbi, address: circle, functionName: 'requiredBond', args: [m] })) as bigint
    await write(m, usdc, erc20Abi, 'approve', [circle, bond])
    await write(m, circle, circleAbi, 'join', [])
  }
}, 180_000)

afterAll(() => {
  anvil?.kill()
})

describe('read tools', () => {
  test('reputation of a fresh member', async () => {
    const r = await getReputation(cfg, accounts[1])
    expect(r.holdsAgentId).toBe(true)
    expect(r.completedCircles).toBe(0)
    expect(r.currentDepositPercent).toBe(100)
    expect(r.tierTable.length).toBe(5)
  }, 30_000)

  test('circle status', async () => {
    const s = await getCircleStatus(cfg, circle)
    expect(s.phase).toBe('Round 1 of 5')
    expect(s.membersJoined).toBe(5)
    expect(s.members.length).toBe(5)
    expect(s.contributionPerRound.formatted).toBe('100 MST')
    expect(s.potPerRound.formatted).toBe('500 MST')
  }, 30_000)

  test('upcoming dues show the open round', async () => {
    const d = await getUpcomingDues(cfg, accounts[1])
    expect(d.circlesFound).toBe(1)
    expect(d.dues[0]?.status).toBe('can_pay_now')
    expect(d.dues[0]?.round).toBe(1)
  }, 30_000)

  test('bad input and unknown circles are refused cleanly', async () => {
    await expect(getReputation(cfg, 'nope')).rejects.toBeInstanceOf(ToolError)
    await expect(getReputation(cfg, '0x0000000000000000000000000000000000000000')).rejects.toBeInstanceOf(ToolError)
    await expect(getCircleStatus(cfg, accounts[9])).rejects.toMatchObject({ code: 'not_a_circle' })
  }, 30_000)
})

describe('prepare_contribution', () => {
  test('proposes an exact approval and the payment, and the data works when the person sends it', async () => {
    const member = accounts[1] as Address
    const p = await prepareContribution(cfg, circle, member)
    expect(p.ready).toBe(true)
    if (!p.ready) return
    expect(p.requiresUserConfirmation).toBe(true)
    expect(p.notice).toContain('unsigned proposal')
    expect(p.transactions.length).toBe(2)
    const [approve, contribute] = p.transactions
    expect(approve?.to.toLowerCase()).toBe(usdc.toLowerCase())
    const decoded = decodeFunctionData({ abi: erc20Abi, data: approve?.data as Hex })
    expect(decoded.functionName).toBe('approve')
    expect(decoded.args?.[0]).toBe(circle)
    expect(decoded.args?.[1]).toBe(100n * E18) // exact amount, never unlimited
    expect(contribute?.to.toLowerCase()).toBe(circle.toLowerCase())
    expect(p.transactions.every((t) => t.value === '0')).toBe(true)
    expect(p.moves.length).toBe(1)

    // Proving the data: the person's wallet sends each one.
    const before = (await pub.readContract({ abi: erc20Abi, address: usdc, functionName: 'balanceOf', args: [member] })) as bigint
    await sendTx(member, approve?.to as Address, approve?.data as Hex)
    await sendTx(member, contribute?.to as Address, contribute?.data as Hex)
    const after = (await pub.readContract({ abi: erc20Abi, address: usdc, functionName: 'balanceOf', args: [member] })) as bigint
    expect(before - after).toBe(100n * E18)
    const allowance = (await pub.readContract({ abi: erc20Abi, address: usdc, functionName: 'allowance', args: [member, circle] })) as bigint
    expect(allowance).toBe(0n)
  }, 60_000)

  test('after paying, the next round is not open yet', async () => {
    const p = await prepareContribution(cfg, circle, accounts[1])
    expect(p.ready).toBe(false)
    if (!p.ready) expect(p.blockedReason).toContain('opens at')
  }, 30_000)

  test('with the exact approval already in place only the payment is proposed', async () => {
    await advance(86_400 + 5)
    const member = accounts[1] as Address
    await write(member, usdc, erc20Abi, 'approve', [circle, 100n * E18])
    const p = await prepareContribution(cfg, circle, member)
    expect(p.ready).toBe(true)
    if (p.ready) {
      expect(p.transactions.length).toBe(1)
      expect(p.transactions[0]?.simulated).toBe(true)
      // Hand-off for a Binance Agentic Wallet: a preview-only command, never an execute command.
      const cmd = p.transactions[0]?.binancePreviewCommand ?? ''
      expect(cmd.startsWith('baw contract-call preview --binanceChainId 97 --from ')).toBe(true)
      expect(cmd).not.toContain('execute')
      expect(JSON.stringify(p)).toContain('agenticWalletNote')
    }
    await write(member, usdc, erc20Abi, 'approve', [circle, 0n])
  }, 60_000)

  test('wallets without an Agent ID, non-members and overdue rounds are blocked, not proposed', async () => {
    const stranger = accounts[8] as Address
    const noId = await prepareContribution(cfg, circle, stranger)
    expect(noId.ready).toBe(false)
    // account 7 holds an Agent ID but never joined
    const deployer = accounts[0] as Address
    await write(deployer, env.TONTINE_AGENT_ID as Address, agentAbi, 'mint', [accounts[7], 77n])
    const notMember = await prepareContribution(cfg, circle, accounts[7])
    expect(notMember.ready).toBe(false)
    if (!notMember.ready) expect(notMember.blockedReason).toContain('not a member')
    await advance(2 * 86_400)
    const late = await prepareContribution(cfg, circle, accounts[2])
    expect(late.ready).toBe(false)
    if (!late.ready) expect(late.blockedReason).toContain('closed')
    const dues = await getUpcomingDues(cfg, accounts[2])
    expect(dues.dues[0]?.status).toBe('overdue_needs_cover')
  }, 60_000)
})

describe('prepare_stack', () => {
  let planId = 1n
  test('proposes one purchase with a minimum, and only the owner can send it', async () => {
    const owner = accounts[3] as Address
    await write(owner, usdc, erc20Abi, 'approve', [vault, 1_000n * E18])
    await write(owner, vault, vaultAbi, 'createPlan', [usdc, 1_000n * E18, 100n * E18, 3_600, 100])
    planId = (await pub.readContract({ abi: planCountAbi, address: vault, functionName: 'planCount' })) as bigint

    const p = await prepareStack(cfg, planId)
    expect(p.ready).toBe(true)
    if (!p.ready) return
    expect(p.requiresUserConfirmation).toBe(true)
    expect(p.riskWarning).toContain('market risk')
    expect(p.onlyPlanOwnerCanSend.toLowerCase()).toBe(owner.toLowerCase())
    const tx = p.transactions[0]
    expect(tx?.to.toLowerCase()).toBe(vault.toLowerCase())
    const decoded = decodeFunctionData({ abi: vaultAbi, data: tx?.data as Hex })
    expect(decoded.functionName).toBe('stack')
    expect((decoded.args?.[2] as bigint) > 0n).toBe(true) // a real minimum is included

    // Someone else cannot send it.
    await expect(sendTx(accounts[4] as Address, vault, tx?.data as Hex)).rejects.toBeDefined()
    // The owner's own confirmation does.
    const before = await pub.getBalance({ address: owner })
    await sendTx(owner, tx?.to as Address, tx?.data as Hex)
    const after = await pub.getBalance({ address: owner })
    expect(after > before - E18 / 100n).toBe(true)
    expect(await pub.getBalance({ address: vault })).toBe(0n)
  }, 60_000)

  test('interval, slippage cap and unknown plans', async () => {
    const again = await prepareStack(cfg, planId)
    expect(again.ready).toBe(false)
    if (!again.ready) expect(again.blockedReason).toContain('next purchase')
    await expect(prepareStack(cfg, planId, 501)).rejects.toBeInstanceOf(ToolError)
    await expect(prepareStack(cfg, planId, 200)).rejects.toMatchObject({ code: 'slippage_above_cap' })
    await expect(prepareStack(cfg, 9_999)).rejects.toMatchObject({ code: 'plan_not_found' })
    await expect(prepareStack(cfg, 'abc')).rejects.toBeInstanceOf(ToolError)
    await advance(3_700)
    const later = await prepareStack(cfg, planId)
    expect(later.ready).toBe(true)
    // price moved: the proposal reflects the new quote
    await write(accounts[0] as Address, env.TONTINE_ROUTER as Address, routerMockAbi, 'setRate', [E18 / 2000n])
    const moved = await prepareStack(cfg, planId)
    expect(moved.ready).toBe(true)
  }, 60_000)
})

describe('the service itself', () => {
  test('speaks MCP over stdio, lists exactly five read-only tools and answers calls', async () => {
    const client = new Client({ name: 'test', version: '1.0.0' })
    const transport = new StdioClientTransport({ command: 'bun', args: ['mcp/server.ts'], cwd: ROOT, env: { PATH: process.env.PATH ?? '', ...env } })
    await client.connect(transport)
    try {
      const { tools } = await client.listTools()
      expect(tools.map((t) => t.name).sort()).toEqual(['get_circle_status', 'get_reputation', 'get_upcoming_dues', 'prepare_contribution', 'prepare_stack'])
      expect(tools.every((t) => t.annotations?.readOnlyHint === true && t.annotations.destructiveHint === false)).toBe(true)
      expect(tools.some((t) => /send|sign|execute|transfer|login|pair/i.test(t.name))).toBe(false)

      const ok = await client.callTool({ name: 'get_reputation', arguments: { address: accounts[1] } })
      expect(ok.isError).toBeFalsy()
      expect(JSON.stringify(ok.content)).toContain('holdsAgentId')

      const bad = await client.callTool({ name: 'get_circle_status', arguments: { circleId: 'not-an-address' } })
      expect(bad.isError).toBe(true)
      expect(JSON.stringify(bad.content)).not.toContain('127.0.0.1')
    } finally {
      await client.close()
    }
  }, 60_000)

  test('has no way to sign, store sessions or hold keys', () => {
    const files = readdirSync(join(ROOT, 'mcp')).filter((f) => f.endsWith('.ts'))
    const banned = /privateKey|mnemonic|signMessage|signTransaction|signTypedData|sendRawTransaction|sendTransaction|writeContract|createWalletClient|privateKeyToAccount|localStorage|sessionStorage|createServer\(|\.listen\(|qrcode|pairing/i
    for (const f of files) {
      const code = readFileSync(join(ROOT, 'mcp', f), 'utf8')
        .split('\n')
        .filter((l) => !l.trim().startsWith('//') && !l.trim().startsWith('*') && !l.trim().startsWith('/*'))
        .join('\n')
      // server.ts defines createServer(cfg) for the MCP object, which is not a network listener.
      const scrubbed = code.replace(/createServer\(cfg(: McpConfig)?\)/g, '')
      expect(banned.test(scrubbed), `${f} contains a forbidden capability`).toBe(false)
    }
  })
})
