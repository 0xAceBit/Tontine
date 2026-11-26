import { createPublicClient, http, isAddress, type Address, type PublicClient } from 'viem'
import { bsc, bscTestnet } from 'viem/chains'

/**
 * Read-only configuration. There is deliberately no private key, mnemonic, session or signer anywhere
 * in this service: it can only read the chain and build unsigned transaction data.
 */
export interface McpConfig {
  chainId: 56 | 97
  client: PublicClient
  factory: Address
  registry: Address
  vault?: Address
  agentId: Address
  router?: Address
  wbnb?: Address
  explorer: string
  deployBlock?: bigint
}

/** Built-in mainnet values supplied by the project owner. Everything else comes from the environment. */
const MAINNET = {
  agentId: '0x60B9262456dE011F7d15a54CdD8c48bAaa8B022F',
  router: '0x10ED43C718714eb63d5aA57B78B54704E256024E',
  wbnb: '0xbb4CdB9CBd36B01bD1cBaEBF2De08d9173bc095c',
} as const

type Env = Record<string, string | undefined>

function address(env: Env, name: string, fallback?: string): Address | undefined {
  const value = env[name]?.trim() || fallback
  if (!value) return undefined
  if (!isAddress(value)) throw new Error(`${name} is not a valid address.`)
  return value
}

function need(value: Address | undefined, name: string): Address {
  if (!value) throw new Error(`${name} is not set. Addresses are never guessed: set it to your deployed contract.`)
  return value
}

export function loadConfig(env: Env = process.env): McpConfig {
  const id = Number(env.TONTINE_CHAIN_ID ?? '56')
  if (id !== 56 && id !== 97) throw new Error('TONTINE_CHAIN_ID must be 56 (BNB Smart Chain) or 97 (testnet).')
  const main = id === 56
  const rpc = env.TONTINE_RPC_URL?.trim() || (main ? 'https://bsc-rpc.publicnode.com' : 'https://bsc-testnet-rpc.publicnode.com')
  const deploy = env.TONTINE_DEPLOY_BLOCK?.trim()
  const client = createPublicClient({ chain: main ? bsc : bscTestnet, transport: http(rpc) }) as PublicClient
  return {
    chainId: id,
    client,
    factory: need(address(env, 'TONTINE_FACTORY'), 'TONTINE_FACTORY'),
    registry: need(address(env, 'TONTINE_REGISTRY'), 'TONTINE_REGISTRY'),
    vault: address(env, 'TONTINE_VAULT'),
    agentId: need(address(env, 'TONTINE_AGENT_ID', main ? MAINNET.agentId : undefined), 'TONTINE_AGENT_ID'),
    router: address(env, 'TONTINE_ROUTER', main ? MAINNET.router : undefined),
    wbnb: address(env, 'TONTINE_WBNB', main ? MAINNET.wbnb : undefined),
    explorer: main ? 'https://bscscan.com' : 'https://testnet.bscscan.com',
    deployBlock: deploy && /^\d+$/.test(deploy) ? BigInt(deploy) : undefined,
  }
}
