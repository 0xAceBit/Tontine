import { useReadContracts } from 'wagmi'
import { erc20Abi, type Address } from 'viem'
import type { Net } from './chains'

/** Decimals, symbol, the wallet's balance and its allowance for one spender, read from the token itself. */
export function useToken(net: Net | undefined, token: Address | undefined, owner?: Address, spender?: Address) {
  const enabled = Boolean(net && token)
  const result = useReadContracts({
    allowFailure: true,
    contracts: [
      { abi: erc20Abi, address: token, functionName: 'decimals', chainId: net?.chainId },
      { abi: erc20Abi, address: token, functionName: 'symbol', chainId: net?.chainId },
      { abi: erc20Abi, address: token, functionName: 'balanceOf', args: owner ? [owner] : undefined, chainId: net?.chainId },
      { abi: erc20Abi, address: token, functionName: 'allowance', args: owner && spender ? [owner, spender] : undefined, chainId: net?.chainId },
    ],
    query: { enabled, refetchInterval: 15_000 },
  })
  const [dec, sym, bal, alw] = result.data ?? []
  return {
    decimals: dec?.status === 'success' ? Number(dec.result) : undefined,
    symbol: sym?.status === 'success' ? String(sym.result) : undefined,
    balance: bal?.status === 'success' ? (bal.result) : undefined,
    allowance: alw?.status === 'success' ? (alw.result) : undefined,
    isLoading: result.isLoading,
    refetch: result.refetch,
  }
}
