# Tontine

Rotating savings circles (ajo / esusu) on BNB Smart Chain, where trust follows a person (their Agent ID) instead of a wallet. Members put USDT or USDC into a circle each round and one member receives the pot per round. A separate, optional vault lets you convert your own stablecoin into BNB in steps you sign yourself.

## Status

The smart contracts are finished and tested. The web app in `src/app/` now works with the new contracts (circle factory, registry and stack vault). It shows a setup notice on any network until you deploy the contracts and set the addresses below. Nothing is deployed yet.

## What it does

- **Circles.** 3 to 12 members, a fixed contribution and round length, and a grace period for late payments. Payout order is the order members joined.
- **Agent ID is the gate.** Only wallets holding an Agent ID can join, and the Agent ID cannot be transferred, so one wallet is one person.
- **Reputation follows the wallet.** Finished circles, on-time payments and defaults are recorded for each wallet. A new wallet posts the full deposit. Finished circles lower it step by step, down to 15%, but only up to the size of the largest circle you finished cleanly. Any default means the full deposit again.
- **Deposits.** Every member locks the same flat deposit when joining. It is used only to cover that member's own missed contributions and is returned when the circle ends.
- **Defaults.** After the grace period anyone can mark a missed contribution as covered from that member's deposit. If the deposit runs out, the member has an unresolved default and cannot join new circles until they repay. Repayment goes to the members who were short, who claim it themselves.
- **Payouts are claimed, never sent.** A recipient claims their pot with their own transaction.
- **Invites by link or code only.** There is no directory or search of wallets, names or circles.
- **StackVault (optional).** You deposit USDT or USDC into your own plan, then sign each buy. Each buy swaps a fixed amount to BNB through the PancakeSwap router and sends the BNB straight to your wallet. You can withdraw whatever is left at any time. Nothing runs on a schedule and no one else can touch your plan.
  - **Refunds.** BNB sent to the vault normally is recorded against the sender, and a refund button returns exactly that amount to the same wallet. USDT or USDC can be parked with the vault's deposit action and refunded the same way. A refund only ever pays the wallet that made the deposit, and never touches plan funds.
  - **Cannot be recovered.** A plain token transfer (not made through the deposit action) and BNB forced in by a self-destruct carry no sender, so nobody can claim them, including the deployer. Use the app's deposit and plan actions instead of sending tokens directly.

## Safety rules

- Funds move only when you sign a transaction yourself. No scheduled pulls, no automatic transfers, no bundled extra transfers.
- Approvals are always for the exact amount being used. The contracts reject any other amount, and the allowance is zero afterwards.
- No admin can withdraw user funds. See the next section.
- No private keys, seed phrases, API secrets or QR-code logins are used anywhere.

## Owner powers (complete list)

**None.** `CircleFactory`, `Circle`, `ReputationRegistry` and `StackVault` have no owner, no admin, no pause, no whitelist setter, no upgrade and no rescue function. Everything is fixed at deployment:

- The factory allows exactly two stablecoins, USDC and USDT, set at deployment.
- The registry's tier table, its minimum circle size for credit and the one factory allowed to write to it are set at deployment.
- The vault's router, WBNB and stablecoins are set at deployment.

Because nothing can be changed, a mistake is fixed by deploying new contracts. The same statements are in each contract's NatSpec.

## Risk warning

Swapping stablecoins for BNB carries market risk. BNB's price can fall as well as rise, and you may receive less value than you put in. Swaps also carry slippage and network fees, and the price can be moved against you between signing and execution. Always sign with a minimum amount out from a fresh quote. Savings circles carry the risk that a member stops paying: deposits can be lower for members with a track record, so a missed payment may not be fully covered. Only use amounts you can afford to lose. Nothing here is financial advice.

## Tech stack

- Solidity 0.8.28, Foundry, OpenZeppelin (SafeERC20, ReentrancyGuard)
- React, Vite, TypeScript, Tailwind, wagmi, viem, ConnectKit (injected wallets only)

The app is a Vite single-page app rather than Next.js, because it runs in this workspace's live preview. The wagmi and viem code is framework independent.

## Development

Prerequisites: [Bun](https://bun.sh) and [Foundry](https://book.getfoundry.sh).

```bash
bun install
bun run dev              # app on http://localhost:5173
bun run check            # lint and typecheck
bun run contracts:build
bun run contracts:test   # includes BSC mainnet fork tests, skipped if the RPC is unreachable
```

Fork tests read `BSC_RPC_URL` (optional; defaults to a public node) and use a pinned block.

### Environment variables

All optional. Contract addresses are never guessed: a network without them shows a setup notice. Mainnet token, Agent ID, router and WBNB addresses are built in.

| Variable | Purpose |
| --- | --- |
| `VITE_FACTORY_56`, `VITE_FACTORY_97` | Deployed circle factory on mainnet and testnet |
| `VITE_REGISTRY_56`, `VITE_REGISTRY_97` | Deployed reputation registry on mainnet and testnet |
| `VITE_VAULT_56`, `VITE_VAULT_97` | Deployed StackVault on mainnet and testnet (the Stack page needs it) |
| `VITE_DEPLOY_BLOCK_56`, `VITE_DEPLOY_BLOCK_97` | Block the contracts were deployed at, so activity scans start there instead of a recent window |
| `VITE_AGENT_ID_97`, `VITE_USDC_97`, `VITE_USDT_97`, `VITE_ROUTER_97`, `VITE_WBNB_97` | Testnet-only addresses (mock contracts) |
| `VITE_ROUTER_56` | Optional override of the built-in mainnet swap router |
| `VITE_MINT_FEED_URL` | Optional https link to a JSON list of mints (an array, or an object with `items`) with `name`, `website`, `contract`, `whitelistOpens`, `whitelistCloses` and `mintStarts` |
| `TONTINE_*` | Settings for the agent tools in `mcp/` (see `mcp/README.md`) |
| `BSC_RPC_URL`, `BSC_FORK_BLOCK` | RPC and pinned block for the Foundry fork tests |

## App pages

A public landing page at `/` (menu, how it works, a deposit calculator, security and FAQ, no wallet needed), then the app at `/app`: Home, Create circle, Join with a link, Circle dashboard, Mints, Profile and Stack. Create, Stack, Join and the circle dashboard can be browsed without a wallet; connecting is only needed to act. Home and Profile show your own data, so they ask for a wallet. Every action shows exactly what moves and where before your wallet asks you to sign. There is no search or list of people or circles: you reach a circle through its link.

## Agent tools

`mcp/` is a small read-only service (MCP over stdio) for a person's own AI agent. It answers questions about dues, circles and reputation, and prepares unsigned payment and purchase transactions. **Every transaction still needs the account holder's own confirmation in their own wallet.** There are no keys, sessions, logins or pairing codes, and nothing runs on a server for you. See `mcp/README.md`.

## Mint tracker

The Mints page keeps dates for upcoming Agent ID whitelist mints: countdowns, calendar files and reminders while the page is open. You add projects by hand, or point the app at your own JSON feed. It reads and shows dates only. It never builds a mint transaction, never asks you to sign anything and needs no wallet. Mints are run by third parties and are not vetted or endorsed by Tontine; entries from a feed are shown as unverified.

## Deploying

Signing keys are never stored in this repository. Import your deployer into a Foundry keystore (`cast wallet import deployer --interactive`) and pass `--account deployer`. There is no ownership or whitelist step after any deployment.

### Testnet (97), mock contracts only

```bash
forge script contracts/script/DeployCirclesTestnet.s.sol \
  --rpc-url https://bsc-testnet-rpc.publicnode.com --account deployer --broadcast
```

### Mainnet (56)

Review every address in the scripts yourself first, and get an independent audit.

```bash
forge script contracts/script/DeployCircles.s.sol \
  --rpc-url https://bsc-rpc.publicnode.com --account deployer --broadcast
forge script contracts/script/DeployStackVault.s.sol \
  --rpc-url https://bsc-rpc.publicnode.com --account deployer --broadcast
```

The circle script deploys the registry and then the factory. The registry needs the factory's address, so the script computes it from the deployer's nonce and checks it afterwards. Use a fresh nonce sequence and do not send other transactions from that account in between.

### Verify and open-source on BscScan

Verify every deployed contract (registry, factory, vault). Circles are created by the factory, so verify one circle once, or verify `Circle.sol` with the constructor arguments of a created circle. Example for the vault:

```bash
forge verify-contract <VAULT> contracts/StackVault.sol:StackVault \
  --chain 56 --verifier etherscan --etherscan-api-key $ETHERSCAN_API_KEY \
  --compiler-version 0.8.28 --num-of-optimizations 200 --evm-version cancun \
  --constructor-args $(cast abi-encode "constructor(address,address,address,address)" \
    0x10ED43C718714eb63d5aA57B78B54704E256024E 0xbb4CdB9CBd36B01bD1cBaEBF2De08d9173bc095c \
    0x8AC76a51cc950d9822D68b83fE1Ad97B32Cd580d 0x55d398326f99059fF775485246999027B3197955) --watch
```

Use `--chain 97` for testnet.

## Documents

- `docs/prompt-1-reconciliation.md`, `docs/prompt-2-reconciliation.md`, `docs/prompt-3-reconciliation.md`: design decisions and the problems found while building
- `legacy/`: the earlier single-contract version, kept as text for reference only (not compiled)
