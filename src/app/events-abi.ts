import { getAbiItem, type Abi, type AbiEvent } from 'viem'

/** Picks named events out of an ABI for log queries. */
export function eventsOf(abi: Abi, names: string[]): AbiEvent[] {
  return names.map((name) => getAbiItem({ abi, name }) as AbiEvent)
}
