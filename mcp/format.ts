import { formatUnits } from 'viem'

export class ToolError extends Error {
  constructor(
    readonly code: string,
    message: string,
  ) {
    super(message)
  }
}

/** Token symbols come from the chain. Only short plain symbols are passed on, so contract text cannot reach the agent. */
export const safeSymbol = (s: unknown): string => (typeof s === 'string' && /^[A-Za-z0-9]{1,12}$/.test(s) ? s : 'TOKEN')

export const iso = (seconds: number | bigint): string => new Date(Number(seconds) * 1000).toISOString()

export function amount(value: bigint, decimals: number, symbol: string) {
  return { raw: value.toString(), formatted: `${trim(formatUnits(value, decimals))} ${symbol}`, decimals, symbol }
}

function trim(v: string): string {
  const [whole, frac = ''] = v.split('.')
  const cut = frac.slice(0, 4).replace(/0+$/, '')
  return cut ? `${whole}.${cut}` : (whole ?? '0')
}

export const money = (value: bigint, decimals: number, symbol: string): string => amount(value, decimals, symbol).formatted

/** Every prepared transaction carries this. Agents must show it to the person before anything is signed. */
export const CONFIRMATION_NOTICE =
  'This is an unsigned proposal. Nothing has been sent and nothing moves until the account holder reviews the details and confirms each transaction in their own wallet. Never sign for them and never ask for keys or seed phrases.'

/** For people whose wallet is a Binance Agentic Wallet: it cannot export keys or connect to websites. */
export const AGENTIC_WALLET_NOTE =
  'If the account holder uses a Binance Agentic Wallet: run each transaction\'s binancePreviewCommand in order (it only previews), show the person the parsed result and risks, and run `baw contract-call execute --requestId <id> --json` only after they clearly say yes. They approve it in the Binance App. Developer Mode must be on in the Binance App. Do not change the target, data or value, wait for each step to confirm before the next, and never handle keys.'

export const BNB_RISK_NOTICE =
  'Swapping a stablecoin for BNB carries market risk. The price can move against you and you may receive less value than you put in. Only use amounts you can afford to lose.'
