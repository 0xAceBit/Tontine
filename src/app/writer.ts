import { useWriteContract } from 'wagmi'
import { encodeFunctionData, type Abi, type Address, type Hash, type Hex } from 'viem'
import type { Write } from './flows'
import type { FlowStep } from './TxFlow'
import { useIsViewerMode } from './viewer'

/** A transaction described as plain data. Nothing here signs or sends. */
export interface PreparedTx {
  to: Address
  data: Hex
  value: bigint
  chainId?: number
}

interface CallParams {
  abi: Abi
  address: Address
  functionName: string
  args?: readonly unknown[]
  value?: bigint
  chainId?: number
}

let sink: PreparedTx[] | null = null
const NO_HASH: Hash = `0x${'0'.repeat(64)}`

/** Stand-in for a wallet write: records the call as data instead of sending it. Used only while preparing a hand-off. */
function record(p: CallParams): Promise<Hash> {
  if (!sink) return Promise.reject(new Error('Connect a wallet to send this yourself, or hand it to your own agent.'))
  sink.push({
    to: p.address,
    data: encodeFunctionData({ abi: p.abi, functionName: p.functionName, args: p.args }),
    value: p.value ?? 0n,
    chainId: p.chainId,
  })
  return Promise.resolve(NO_HASH)
}

/** A wallet write when a wallet is connected, otherwise a recorder that turns each step into transaction data. */
export function useWriter(): Write {
  const { writeContractAsync } = useWriteContract()
  const viewerMode = useIsViewerMode()
  return viewerMode ? (record as unknown as Write) : writeContractAsync
}

/** Turns flow steps into transaction data, in order, without sending anything. */
export async function collectTxs(steps: FlowStep[]): Promise<PreparedTx[]> {
  const out: PreparedTx[] = []
  try {
    for (const step of steps) {
      sink = []
      await step.run()
      const tx = sink[0]
      if (!tx) throw new Error('This step cannot be prepared as plain transaction data.')
      out.push(tx)
    }
  } finally {
    sink = null
  }
  return out
}
