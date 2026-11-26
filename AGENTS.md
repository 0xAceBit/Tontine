# Tontine

Project memory for agents and developers.

## What this app does

Rotating savings circles on BNB Smart Chain (mainnet 56, testnet 97) with trust anchored to an Agent ID, plus an optional StackVault that converts the user's own stablecoin to BNB in steps they sign.

## Hard rules (hackathon disqualifiers)

- Never move funds without that user's own signed transaction. No scheduled pulls, keepers or auto-transfers.
- Approvals exact-amount only. The contracts enforce it onchain.
- No admin withdrawal and no owner powers of any kind (documented in README and NatSpec).
- Contracts verified and open-sourced on BscScan.
- No directory or search of wallets by name. Invites by link or code only. Never display Agent ID handles.
- No returns language ("earn", "passive income", "profit", "yield"). Risk warning on every page involving BNB or swaps.
- No private keys, seed phrases, API secrets, QR-login flows.
- Never use "Binance" or "BNB" in project, token or domain names.

## Layout

- `contracts/Circle.sol`, `CircleFactory.sol`, `ReputationRegistry.sol`, `interfaces/IReputationRegistry.sol`: the circle system. No owner anywhere.
- `contracts/StackVault.sol`: standalone vault. Never touches circle funds.
- `contracts/mocks/` (test only), `contracts/test/v2/` (circles, 256 tests), `contracts/test/v3/` (vault, unit plus BSC fork tests, pinned block).
- `contracts/script/DeployCircles.s.sol`, `DeployStackVault.s.sol`, `DeployCirclesTestnet.s.sol`.
- `legacy/`: old single contract as `.ref` text. Not compiled. 
- `docs/prompt-N-reconciliation.md`: decisions made at each prompt.

## Decisions so far

- Flat bond: contribution x (N-1) x tier factor (floor 15%) for every slot.
- Contributions accepted until round end plus grace. Coverage of a miss is internal accounting from the member's own bond; a member's own-round miss never spends the bond.
- Partial payouts allowed (recipient claims what is funded). Shortfall repayment path: member pays exactly the owed amount, short recipients claim top-ups.
- Registry keyed by wallet address. The Agent ID is soulbound (transfers revert `Soulbound()`, verified by simulation). Any default means a full bond forever. Discount only up to the largest clean circle (largestCleanContribution). score = completed x 100, capped at 1000, 0 while a default is active.
- Reputation writes from circles are best-effort with a gas guard and a permissionless retry (`syncReputation`).
- StackVault refunds: `receive()` credits the direct sender's BNB (`bnbCredit`), `refundBnb()` pays it back to the caller; `depositToken(token, amount)` (USDC/USDT only, exact allowance) credits `tokenCredit`, `refundToken(token)` pays it back. Plain token transfers and forced BNB are unrecoverable by design (no sender attribution; a first-caller sweep would let bots take mistaken funds). Credits never touch plan funds. The UI needs a refund button wired to `refundBnb` and `refundToken`. Contract callers need >2300 gas (a `transfer` from a contract reverts safely).
- StackVault: exact deposit, stack by the plan owner only, caller-supplied `minAmountOut` plus quote floor, plan-level `maxSlippageBps` (ceiling 500), deadline parameter, no top-up. The contributeAndStack helper was left out on purpose (the circle only accepts contributions from the member's own wallet); the app sequences two signed transactions, or one batched call if the wallet supports it.
- The in-transaction quote does not stop sandwiching: the fork test showed a 30% loss with minAmountOut = 0. The app must always pass a minimum from a fresh off-chain quote.

## Facts verified onchain (read only)

- Agent ID `0x60B9262456dE011F7d15a54CdD8c48bAaa8B022F`: soulbound ERC-721, not enumerable, token id = keccak256(handle).
- USDT `0x55d398326f99059fF775485246999027B3197955`, USDC `0x8AC76a51cc950d9822D68b83fE1Ad97B32Cd580d`, both 18 decimals.
- WBNB `0xbb4CdB9CBd36B01bD1cBaEBF2De08d9173bc095c`. PancakeSwap V2 router (confirmed by the owner) `0x10ED43C718714eb63d5aA57B78B54704E256024E`.
- BSC accepts Cancun opcodes. `makeAddr` addresses can carry EIP-7702 code on BSC, so fork tests use derived addresses.

## Pending

- App name is Tontine (renamed from StackY; contract `StackVault` keeps its name, the legacy `StackyCircle` history is left as is). Dark editorial theme throughout, reveal-on-scroll in `src/app/motion.tsx`, Mints tracker page `/mints` (no wallet, no transactions, optional `VITE_MINT_FEED_URL`).
- `mcp/`: read-only agent tools over stdio (get_upcoming_dues, get_circle_status, get_reputation, prepare_contribution, prepare_stack). No signer, no sessions; `bun run mcp:test` runs an end-to-end test on a local anvil chain. Proposals are unsigned and need the person's own confirmation.
- Frontend done in `src/app/` (Vite + React + wagmi + viem, pages: Home, Create, Join, Circle, Profile, Stack). Not yet exercised against deployed contracts. Moving to Next.js later means moving these files into an app folder. Refund card for the vault lives on the Stack page.
- Deployed addresses go here once deployed (none yet). Deploying and BscScan verification are done by the owner, not by Arc Studio.
- Independent third-party audit before mainnet.
