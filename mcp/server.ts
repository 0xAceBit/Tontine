#!/usr/bin/env bun
import { McpServer } from '@modelcontextprotocol/sdk/server/mcp.js'
import { StdioServerTransport } from '@modelcontextprotocol/sdk/server/stdio.js'
import { z } from 'zod'
import { loadConfig, type McpConfig } from './config'
import { ToolError } from './format'
import { getCircleStatus, getReputation, getUpcomingDues, prepareContribution, prepareStack } from './tools'

/**
 * Torntine agent tools, over stdio.
 *
 * Read-only and stateless. It runs as a local process started by YOUR agent: no network listener, no
 * login, no pairing code, no stored session, no keys. The prepare_* tools return unsigned transaction
 * data and a plain-language summary. They cannot sign or send, and the account holder confirms every
 * transaction in their own wallet.
 */

const SERVER_NAME = 'tontine'
const READ_ONLY = { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: true } as const

const PROPOSAL_RULE =
  ' Returns an UNSIGNED proposal. Show the summary to the account holder; nothing happens until they confirm each transaction in their own wallet.'

type Run = () => Promise<unknown>

/** Wraps a tool so errors are short, typed and never carry RPC URLs. */
async function respond(run: Run) {
  try {
    const result = await run()
    return { content: [{ type: 'text' as const, text: JSON.stringify(result, null, 2) }] }
  } catch (error) {
    const known = error instanceof ToolError
    const body = known ? { error: { code: error.code, message: error.message } } : { error: { code: 'network_error', message: 'The network request failed. Check the RPC setting and try again.' } }
    return { isError: true, content: [{ type: 'text' as const, text: JSON.stringify(body) }] }
  }
}

export function createServer(cfg: McpConfig): McpServer {
  const server = new McpServer({ name: SERVER_NAME, version: '1.0.0' })
  const address = z.string().describe('A 0x wallet address.')

  server.registerTool(
    'get_upcoming_dues',
    {
      title: 'Get upcoming dues',
      description: 'Lists the payments a wallet owes in the circles it belongs to, with deadlines, plus payouts, top-ups or shortfalls waiting for it. Read-only.',
      inputSchema: { address },
      annotations: READ_ONLY,
    },
    ({ address: a }) => respond(() => getUpcomingDues(cfg, a)),
  )

  server.registerTool(
    'get_circle_status',
    {
      title: 'Get circle status',
      description: 'Public status of one circle: round, who has paid, deadlines and pots. circleId is the circle contract address. Read-only.',
      inputSchema: { circleId: address.describe('The circle contract address.') },
      annotations: READ_ONLY,
    },
    ({ circleId }) => respond(() => getCircleStatus(cfg, circleId)),
  )

  server.registerTool(
    'get_reputation',
    {
      title: 'Get reputation',
      description: 'Reputation record for a wallet that holds an Agent ID: completed circles, on-time payments, defaults and current deposit tier. Read-only.',
      inputSchema: { address },
      annotations: READ_ONLY,
    },
    ({ address: a }) => respond(() => getReputation(cfg, a)),
  )

  server.registerTool(
    'prepare_contribution',
    {
      title: 'Prepare a circle payment',
      description:
        'Prepares the next payment for a member of a circle: the exact approval (if needed) and the payment, each as unsigned transaction data with a plain-language summary.' + PROPOSAL_RULE,
      inputSchema: { circleId: address.describe('The circle contract address.'), member: address.describe('The wallet that will pay. It must be the account holder\u2019s own wallet.') },
      annotations: READ_ONLY,
    },
    ({ circleId, member }) => respond(() => prepareContribution(cfg, circleId, member)),
  )

  server.registerTool(
    'prepare_stack',
    {
      title: 'Prepare a BNB purchase',
      description:
        'Prepares one purchase of BNB from a stack plan, with a minimum amount out taken from a fresh quote. Only the plan owner\u2019s wallet can send it. Carries market risk.' + PROPOSAL_RULE,
      inputSchema: {
        planId: z.union([z.string(), z.number().int()]).describe('The plan number.'),
        slippageBps: z.number().int().min(1).max(500).optional().describe('Price tolerance in basis points. Cannot exceed the plan\u2019s own cap. Defaults to 100.'),
      },
      annotations: READ_ONLY,
    },
    ({ planId, slippageBps }) => respond(() => prepareStack(cfg, planId, slippageBps)),
  )

  return server
}

if (import.meta.main) {
  try {
    const cfg = loadConfig()
    const server = createServer(cfg)
    await server.connect(new StdioServerTransport())
    // stderr only: stdout is the protocol channel. No addresses or URLs are printed.
    console.error(`tontine MCP ready (chain ${cfg.chainId}, read-only)`)
  } catch (error) {
    console.error(error instanceof Error ? error.message : 'Could not start.')
    process.exit(1)
  }
}
