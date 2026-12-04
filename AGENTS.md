# Torntine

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

- App name is Torntine (renamed from StackY; contract `StackVault` keeps its name, the legacy `StackyCircle` history is left as is). Dark editorial theme throughout, reveal-on-scroll in `src/app/motion.tsx`, Mints tracker page `/mints` (no wallet, no transactions, optional `VITE_MINT_FEED_URL`).
- `mcp/`: read-only agent tools over stdio (get_upcoming_dues, get_circle_status, get_reputation, prepare_contribution, prepare_stack). No signer, no sessions; `bun run mcp:test` runs an end-to-end test on a local anvil chain. Proposals are unsigned and need the person's own confirmation.
- Frontend done in `src/app/` (Vite + React + wagmi + viem, pages: Home, Create, Join, Circle, Profile, Stack). Not yet exercised against deployed contracts. Moving to Next.js later means moving these files into an app folder. Refund card for the vault lives on the Stack page.
- Deployed addresses go here once deployed (none yet). Deploying and BscScan verification are done by the owner, not by Arc Studio.
- Independent third-party audit before mainnet.

## Mainnet contracts (chain 56, deployed Nov 28 2026)
- ReputationRegistry 0xf10a842037c61c894Febc5cE8FC97ffAd4531A68 (block 136211478)
- CircleFactory 0x36A9BcF687899a82BAe5DE66F0F9e985349fE637 (block 136211478)
- StackVault 0xDc54783B854A029F7E3a8e78C48b799D6a4Cd3c8 (block 136211607)
- Settings: minimum circle size for credit 3; tiers 10000/7500/5000/3000/1500 bps. No owner, no admin.
- Local `.env.local` carries the VITE_*_56 and VITE_*_97 addresses. The public site was NOT rebuilt with the mainnet addresses yet (waiting for the testnet rehearsal).

## Binance Agentic Wallet support
- Keys cannot be exported and a website cannot connect to an Agentic Wallet. The app has a view-only mode (paste an address, stored in session storage only) and hands each action to the user's own agent as plain calldata plus a `baw contract-call preview` command (`src/app/viewer.ts`, `writer.ts`, `Handoff.tsx`). No key derivation, login, QR or pairing code in this project.
- `mcp/` prepare tools add `binancePreviewCommand` and an `agenticWalletNote`.

## Tontine Genesis NFT
- `contracts/TontineGenesis.sol`: 50 pieces (1-25 Founding, 26-50 Early), free mint (gas only), Agent ID holders, one per wallet via `mintedId`, tradable, art on chain, no owner or admin. Deployed on mainnet at 0x6b3d66bF55d2A8A6D4DF12342eeAA9102e01cD14 (29 Nov 2026, opened immediately, no end; verification submitted) and on testnet at 0xcc9a44947c74f51d8e5f99defa3072e383fa315a. `VITE_GENESIS_56` / `VITE_GENESIS_97` are in `.env.local`; the Mints page card (`src/app/Genesis.tsx`) uses them.
- Tests: `contracts/test/v5/`. Deploy scripts: `DeployGenesis.s.sol`, `DeployGenesisTestnet.s.sol`.

## Tontine Genesis II NFT
- `contracts/TontineGenesisII.sol`: 200 pieces, free mint (gas only), Agent ID holders, one per wallet via `mintedId`, tradable, art on chain, no owner or admin. Proof based: `mintWithCircle(circle)` (current member of a factory circle) or `mintWithPlan(planId)` (owner of a StackVault plan with a completed purchase). The eligibility text is in the contract NatSpec, `description()` and all metadata.
- Deployed on mainnet at 0xa231054Eac13BdB132924a3EdaC948a5297a0702 (30 Nov 2026, block 136584604, opened immediately, no end). `VITE_GENESIS2_56` is in `.env.local`; the card is `src/app/GenesisII.tsx`, shown beside `Genesis.tsx` on `/mints`.
- Tests: `contracts/test/v6/`. Deploy scripts: `DeployGenesisII.s.sol`, `DeployGenesisIITestnet.s.sol` (needs `GENESIS_VAULT`).

## Toolz NFT
- `contracts/Toolz.sol`: 66 pieces, free mint (gas only), name Toolz, symbol TOOLZ. No Agent ID gate. Proof based: `mintWithCircle(circle)` (current member of a factory circle) or `mintWithPlan(planId)` (owner of ANY StackVault plan, no purchase needed). One per wallet via `mintedId`, tradable, no owner or admin. The picture is stored onchain: the constructor takes the image bytes plus mime and writes them as runtime code of data contracts (`ToolzImageChunk`, 24000 bytes each, max 32000 total). `hasAccess(address)` = holds a piece, for the planned premium features and AI tools (planned, not guaranteed; follows the holder).
- Image: `bun run toolz:image` turns `assets/toolz-original.png` into `assets/toolz.webp` (512 px, at most 24000 bytes). Deploy scripts read `assets/toolz.webp` (`fs_permissions` in `foundry.toml`). The attachment never reached the sandbox, so the included `assets/toolz.webp` is generated artwork (`bun run toolz:art`, from `assets/toolz-art.svg`); the owner can replace it with their own picture before deploying.
- Deploy scripts: `DeployToolz.s.sol`, `DeployToolzTestnet.s.sol` (needs `TOOLZ_VAULT`). Guide: `docs/deploy-toolz.md`. Tests: `contracts/test/v7/`. Card: `src/app/Toolz.tsx`, env `VITE_TOOLZ_56` / `VITE_TOOLZ_97`.
- Reviewed with automated security review and Slither (no High or Medium findings). Known, accepted: eligibility is current membership or plan ownership only (creators who never joined, and former members, cannot use the circle route); low bar is farmable. Deployed on mainnet at 0xA4f127Bf55a5107cb933d669911B70c7E13a1e11 (4 Dec 2026, opened immediately, no end, verified on BscScan, IMAGE_HASH 0x0ddccb51…c724b). `VITE_TOOLZ_56` goes in `.env.local` and in the host's environment settings.

## Brand and Boltbook strip
- The product name is Torntine (it matches the live domain torntine.space). The two NFT collections keep their immutable on-chain names, Tontine Genesis and Tontine Genesis II, so the Mints cards show those exact names. Env variable names (TONTINE_*) and saved-data keys (tontine:*) were not renamed.
- `src/app/boltbook.ts` + `BoltbookTicker.tsx`: moving news strip on /mints fed by Boltbook's public read API (`/api/v1/alpha/calendar?kind=mint` and `/api/v1/alpha?limit=30`), shown between the Genesis cards and the third-party warning. Text only, links only to boltbook.fun.

