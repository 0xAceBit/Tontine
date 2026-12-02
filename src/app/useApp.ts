import { useAccount, useReadContract } from 'wagmi'
import { keccak256, stringToBytes, type Address } from 'viem'
import { agentIdAbi } from './abi'
import { NETWORKS, circlesReady, netFor, type Net } from './chains'
import { shortAddr } from './format'
import { useViewer } from './viewer'

export type Gate = 'disconnected' | 'wrong-network' | 'not-configured' | 'checking' | 'no-agent' | 'error' | 'ok'

/** Wallet, network and Agent ID state shared by every screen. */
export function useApp() {
  const account = useAccount()
  const viewer = useViewer()
  const isConnecting = account.isConnecting
  // A connected wallet wins. Otherwise a pasted viewing address (for a wallet that cannot connect to a website,
  // such as a Binance Agentic Wallet) is used to read. With neither, pages read from BNB Smart Chain.
  const walletOn = account.isConnected && Boolean(account.address)
  const address = walletOn ? account.address : viewer.address
  const mode: 'wallet' | 'viewer' | 'none' = walletOn ? 'wallet' : viewer.address ? 'viewer' : 'none'
  const chainId = walletOn ? account.chainId : viewer.address ? viewer.chainId : undefined
  const net = walletOn ? netFor(account.chainId) : viewer.address ? NETWORKS[viewer.chainId] : NETWORKS[56]
  const agent = net?.agentId

  const balance = useReadContract({
    abi: agentIdAbi,
    address: agent,
    functionName: 'balanceOf',
    args: address ? [address] : undefined,
    chainId: net?.chainId,
    query: { enabled: Boolean(address && agent) },
  })

  let gate: Gate
  if (!address) gate = 'disconnected'
  else if (!net) gate = 'wrong-network'
  else if (!circlesReady(net)) gate = 'not-configured'
  else if (balance.isLoading) gate = 'checking'
  else if (balance.isError) gate = 'error'
  else gate = (balance.data ?? 0n) > 0n ? 'ok' : 'no-agent'

  return {
    address: address,
    chainId,
    net: net,
    connecting: isConnecting,
    /** wallet: a wallet is connected. viewer: a pasted address, actions are handed to the user's own agent. */
    mode,
    gate,
    holdsAgentId: gate === 'ok',
    /** True when the address (connected or viewed) is on a configured network and holds an Agent ID. */
    canAct: gate === 'ok',
    retry: () => void balance.refetch(),
  }
}

const HANDLE = /^[a-z0-9][a-z0-9._-]{0,31}$/

/**
 * Resolves an Agent ID name for a wallet only when it checks out: the handle must look valid and
 * its hashed token id must be owned by that same wallet. Otherwise a shortened address is shown.
 * This reads one wallet at a time; there is no search and no directory.
 */
export function useAgentName(net: Net | undefined, address: Address | undefined): string {
  const enabled = Boolean(net?.agentId && address)
  const handle = useReadContract({
    abi: agentIdAbi,
    address: net?.agentId,
    functionName: 'handleOf',
    args: address ? [address] : undefined,
    chainId: net?.chainId,
    query: { enabled, staleTime: 5 * 60_000, retry: false },
  })
  const valid = typeof handle.data === 'string' && HANDLE.test(handle.data)
  const tokenId = valid ? BigInt(keccak256(stringToBytes(handle.data))) : undefined
  const owner = useReadContract({
    abi: agentIdAbi,
    address: net?.agentId,
    functionName: 'ownerOf',
    args: tokenId === undefined ? undefined : [tokenId],
    chainId: net?.chainId,
    query: { enabled: tokenId !== undefined, staleTime: 5 * 60_000, retry: false },
  })
  const verified = Boolean(address && owner.data && owner.data.toLowerCase() === address.toLowerCase())
  if (verified && valid) return handle.data
  return address ? shortAddr(address) : ''
}
