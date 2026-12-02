/**
 * wagmi configuration: BNB Smart Chain mainnet (56) and testnet (97), injected wallets only.
 */

import { http, createConfig } from 'wagmi'
import { bsc, bscTestnet } from 'viem/chains'
import { injected } from 'wagmi/connectors'
import { registerChain } from './tracing'

const BSC_RPC = 'https://bsc-rpc.publicnode.com'
const BSC_TESTNET_RPC = 'https://bsc-testnet-rpc.publicnode.com'

// Pre-register chain RPC URLs so trace events show correct chain names immediately
registerChain(bsc.id, BSC_RPC)
registerChain(bscTestnet.id, BSC_TESTNET_RPC)

export const config = createConfig({
  chains: [bsc, bscTestnet],
  connectors: [
    injected(),
    // In-app browsers of some wallets expose their provider under their own name instead of window.ethereum.
    injected({
      target: {
        id: 'binanceWallet',
        name: 'Binance Wallet',
        provider: (w) => {
          const win = w as unknown as { binancew3w?: { ethereum?: unknown }; BinanceChain?: unknown } | undefined
          return (win?.binancew3w?.ethereum ?? win?.BinanceChain) as never
        },
      },
    }),
  ],
  transports: {
    [bsc.id]: http(BSC_RPC),
    [bscTestnet.id]: http(BSC_TESTNET_RPC),
  },
})
