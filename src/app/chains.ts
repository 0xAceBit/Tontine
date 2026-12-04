import { isAddress, type Address } from 'viem'
import { bsc, bscTestnet } from 'viem/chains'

/** Fixed facts the owner of this project supplied for BNB Smart Chain mainnet (56). */
const MAINNET = {
  agentId: '0x60B9262456dE011F7d15a54CdD8c48bAaa8B022F',
  usdc: '0x8AC76a51cc950d9822D68b83fE1Ad97B32Cd580d',
  usdt: '0x55d398326f99059fF775485246999027B3197955',
  router: '0x10ED43C718714eb63d5aA57B78B54704E256024E',
  wbnb: '0xbb4CdB9CBd36B01bD1cBaEBF2De08d9173bc095c',
} as const satisfies Record<string, Address>

export interface Token {
  symbol: 'USDC' | 'USDT'
  address: Address
}

export interface Net {
  chainId: 56 | 97
  name: string
  testnet: boolean
  explorer: string
  agentId?: Address
  factory?: Address
  registry?: Address
  vault?: Address
  /** Tontine Genesis NFT collection. */
  genesis?: Address
  /** Tontine Genesis II collection. */
  genesis2?: Address
  /** Toolz collection. */
  toolz?: Address
  router?: Address
  wbnb?: Address
  tokens: Token[]
  /** First block worth scanning for events. Never scan from block 0. */
  deployBlock: bigint
}

function env(name: string): Address | undefined {
  const value = (import.meta.env as Record<string, string | undefined>)[name]
  return value && isAddress(value) ? value : undefined
}

function envBlock(name: string): bigint {
  const value = (import.meta.env as Record<string, string | undefined>)[name]
  return value && /^\d+$/.test(value) ? BigInt(value) : 0n
}

function tokens(usdc?: Address, usdt?: Address): Token[] {
  const list: Token[] = []
  if (usdc) list.push({ symbol: 'USDC', address: usdc })
  if (usdt) list.push({ symbol: 'USDT', address: usdt })
  return list
}

export const NETWORKS: Record<number, Net> = {
  [bsc.id]: {
    chainId: 56,
    name: 'BNB Smart Chain',
    testnet: false,
    explorer: bsc.blockExplorers.default.url,
    agentId: MAINNET.agentId,
    factory: env('VITE_FACTORY_56'),
    registry: env('VITE_REGISTRY_56'),
    vault: env('VITE_VAULT_56'),
    genesis: env('VITE_GENESIS_56'),
    genesis2: env('VITE_GENESIS2_56'),
    toolz: env('VITE_TOOLZ_56'),
    router: env('VITE_ROUTER_56') ?? MAINNET.router,
    wbnb: MAINNET.wbnb,
    tokens: tokens(MAINNET.usdc, MAINNET.usdt),
    deployBlock: envBlock('VITE_DEPLOY_BLOCK_56'),
  },
  [bscTestnet.id]: {
    chainId: 97,
    name: 'BNB Smart Chain Testnet',
    testnet: true,
    explorer: bscTestnet.blockExplorers.default.url,
    agentId: env('VITE_AGENT_ID_97'),
    factory: env('VITE_FACTORY_97'),
    registry: env('VITE_REGISTRY_97'),
    vault: env('VITE_VAULT_97'),
    genesis: env('VITE_GENESIS_97'),
    genesis2: env('VITE_GENESIS2_97'),
    toolz: env('VITE_TOOLZ_97'),
    router: env('VITE_ROUTER_97'),
    wbnb: env('VITE_WBNB_97'),
    tokens: tokens(env('VITE_USDC_97'), env('VITE_USDT_97')),
    deployBlock: envBlock('VITE_DEPLOY_BLOCK_97'),
  },
}

export function netFor(chainId: number | undefined): Net | undefined {
  return chainId === undefined ? undefined : NETWORKS[chainId]
}

export const txUrl = (net: Net, hash: string) => `${net.explorer}/tx/${hash}`
export const addressUrl = (net: Net, address: string) => `${net.explorer}/address/${address}`

/** The factory, registry and agent ID are needed by every circle screen. */
export function circlesReady(net: Net | undefined): net is Net & { factory: Address; registry: Address; agentId: Address } {
  return Boolean(net?.factory && net.registry && net.agentId)
}
