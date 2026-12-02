# Torntine agent tools

A small, read-only service that lets a person's own AI agent look at their Torntine circles and
**propose** transactions. The agent proposes. The person confirms. Always.

## The promise

- **Every transaction needs your own confirmation.** The two `prepare_*` tools return unsigned
  transaction data and a plain-language summary. This service cannot sign, cannot send and cannot
  move anything. You review each transaction in your own wallet and confirm it there.
- **No keys, no sessions, no logins.** There is no private key, seed phrase, API secret, stored
  session, QR code or pairing code anywhere in this service. It remembers nothing between calls.
- **No server acts for you.** It runs as a local process that your own agent starts (stdio). It opens
  no network port and is not hosted by anyone.
- **Exact approvals only.** A proposed approval is for exactly the amount being paid, never unlimited.
- **Your wallet is the only signer.** A proposal for the wrong wallet is useless: the contracts only
  accept payments from the member's own wallet, and a purchase from a plan only from the plan's owner.

## Tools

| Tool | What it does |
| --- | --- |
| `get_upcoming_dues(address)` | Payments a wallet owes across its circles, with deadlines, plus payouts, top-ups or shortfalls waiting for it. |
| `get_circle_status(circleId)` | Public status of one circle: round, who has paid, deadlines and pots. `circleId` is the circle's contract address. |
| `get_reputation(address)` | Completed circles, on-time payments, defaults, current deposit tier and score. |
| `prepare_contribution(circleId, member)` | Unsigned approval (only if needed) and payment for the member's next round, simulated before it is returned. |
| `prepare_stack(planId, slippageBps?)` | Unsigned purchase of BNB from a plan, with a minimum amount out from a fresh quote, simulated before it is returned. Only the plan owner's wallet can send it. |

Notes:

- Circles have no numeric ids, so `circleId` is the circle's address.
- `prepare_contribution` also needs the paying `member` address, because the exact approval and the
  round depend on who is paying.
- A prepared proposal that cannot work right now (window not open, window closed, no Agent ID, not a
  member, not enough balance, interval not elapsed) comes back as `ready: false` with a reason, and no
  transaction data.
- `prepare_stack` carries market risk and says so in `riskWarning`. Nothing in these tools promises any
  outcome.

## What a proposal looks like

```json
{
  "ready": true,
  "summary": "Pay round 2 of 5: 100 USDC from 0x... into circle 0x.... First a one-time approval of exactly 100 USDC, then the payment. Window closes 2026-12-02T09:00:00.000Z.",
  "moves": [{ "from": "0x...", "to": "0x...", "amount": { "formatted": "100 USDC" }, "purpose": "round 2 payment" }],
  "nothingElseMoves": true,
  "transactions": [
    { "step": 1, "description": "Allow the circle to take exactly 100 USDC...", "chainId": 56, "from": "0x...", "to": "0x...", "data": "0x...", "value": "0", "simulated": true },
    { "step": 2, "description": "Pay round 2: ...", "chainId": 56, "from": "0x...", "to": "0x...", "data": "0x...", "value": "0", "simulated": "after_previous_step" }
  ],
  "requiresUserConfirmation": true,
  "notice": "This is an unsigned proposal. Nothing has been sent..."
}
```

An agent must show the `summary` and the `moves` to the person and wait for them. It must not try to
sign, to ask for keys, or to send the transaction itself.

## Run it

```bash
bun run mcp        # starts the stdio server (your agent normally starts it for you)
bun run mcp:test   # end-to-end test on a local chain with the real contracts
```

Add it to an MCP-capable agent (replace the placeholders with your own deployed addresses):

```json
{
  "mcpServers": {
    "tontine": {
      "command": "bun",
      "args": ["/path/to/this/project/mcp/server.ts"],
      "env": {
        "TONTINE_CHAIN_ID": "56",
        "TONTINE_FACTORY": "0x...",
        "TONTINE_REGISTRY": "0x...",
        "TONTINE_VAULT": "0x...",
        "TONTINE_DEPLOY_BLOCK": "0"
      }
    }
  }
}
```

For agents that use skill files instead of MCP, `mcp/SKILL.md` describes the same five tools and the
confirmation rule.

## Settings

| Variable | Purpose |
| --- | --- |
| `TONTINE_CHAIN_ID` | `56` (BNB Smart Chain) or `97` (testnet). Defaults to `56`. |
| `TONTINE_FACTORY`, `TONTINE_REGISTRY` | Required. Your deployed contracts. Never guessed. |
| `TONTINE_VAULT` | Needed for `prepare_stack`. |
| `TONTINE_DEPLOY_BLOCK` | Block the contracts were deployed at. Without it only recent history is searched and results say so. |
| `TONTINE_RPC_URL` | Optional RPC endpoint. Defaults to a public node. Never printed or returned. |
| `TONTINE_AGENT_ID`, `TONTINE_ROUTER`, `TONTINE_WBNB` | Built in for mainnet. Required for testnet. |

## Threat model

- **Prompt injection.** Everything returned is built from onchain numbers and fixed text. Token
  symbols are restricted to short plain symbols, names and handles are never returned, and callers
  cannot pass in a target address or calldata: the transaction targets are only the configured
  contracts and the circle's own token.
- **A confused or hijacked agent.** The worst it can do through this service is show you a wrong
  proposal. Each proposal names exactly what moves and where, the approval is exact, and nothing
  happens until you confirm in your wallet. Read the details there too.
- **Stale quotes.** A purchase proposal expires after 10 minutes and enforces a minimum amount out.
  Prices can still move before you confirm, and a minimum from a quote does not stop every sandwich
  attack. Use a private or protected route in your wallet if it offers one.
- **Third-party risk.** The RPC endpoint you configure can see which addresses you query. Use one you
  trust.

## Binance Agentic Wallet

If the account holder uses a Binance Agentic Wallet (no key export, no website connection), pair these tools with Binance's own `baw` tool:

1. Call `prepare_contribution` or `prepare_stack`. Each returned transaction has a `binancePreviewCommand`.
2. Run the commands one at a time, in order. They only **preview**: they parse the transaction and report risks.
3. Show the person the preview next to Torntine's summary. Run `baw contract-call execute --requestId <id> --json` only after they clearly say yes. They approve it in the Binance App.
4. Wait for each step to confirm before starting the next. Developer Mode must be on in the Binance App. Never change the target, data or value, and never handle keys.

Torntine's tools never run `baw`, never sign and never send. The person's own agent and the Binance App do the signing step, with the person's confirmation.
