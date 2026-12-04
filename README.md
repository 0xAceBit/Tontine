# Torntine

**Website:** https://www.torntine.space  
**X:** https://x.com/tontinedefi  
**License:** MIT, the code is open source

Torntine is a set of savings circles (ajo / esusu) on BNB Smart Chain where trust follows a person, not a wallet. Members put stablecoin into a circle each round and one member receives the pot, with no owner, no admin and no one holding the funds. A member's Agent ID record sets how much deposit they need, and an optional Stack tool lets you buy BNB from your stablecoin in steps you sign yourself.

Topics: `savings-circle` `rotating-savings` `ajo` `esusu` `tontine` `bnb-chain` `bsc` `agent-id` `stablecoin` `smart-contracts` `solidity` `foundry` `defi` `web3` `nft`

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
| `VITE_GENESIS_56`, `VITE_GENESIS_97` | Deployed Tontine Genesis NFT collection on mainnet and testnet (the Mints page shows the mint card once set) |
| `VITE_GENESIS2_56`, `VITE_GENESIS2_97` | Deployed Tontine Genesis II collection on mainnet and testnet (shown beside the first collection on the Mints page) |
| `VITE_TOOLZ_56`, `VITE_TOOLZ_97` | Deployed Toolz collection on mainnet and testnet (the Mints page shows the Toolz card once set) |
| `VITE_DEPLOY_BLOCK_56`, `VITE_DEPLOY_BLOCK_97` | Block the contracts were deployed at, so activity scans start there instead of a recent window |
| `VITE_AGENT_ID_97`, `VITE_USDC_97`, `VITE_USDT_97`, `VITE_ROUTER_97`, `VITE_WBNB_97` | Testnet-only addresses (mock contracts) |
| `VITE_ROUTER_56` | Optional override of the built-in mainnet swap router |
| `VITE_CONTACT_EMAIL` | Optional contact address shown on the Terms of Service and Privacy Policy pages |
| `VITE_SITE_URL` | Your public address (for example `https://example.com`), used for the social preview image link. Set it before building |
| `VITE_MINT_FEED_URL` | Optional https link to a JSON list of mints (an array, or an object with `items`) with `name`, `website`, `contract`, `whitelistOpens`, `whitelistCloses` and `mintStarts` |
| `TONTINE_*` | Settings for the agent tools in `mcp/` (see `mcp/README.md`) |
| `BSC_RPC_URL`, `BSC_FORK_BLOCK` | RPC and pinned block for the Foundry fork tests |

## App pages

A public landing page at `/` (menu, how it works, a deposit calculator, security and FAQ, no wallet needed), then the app at `/app`: Home, Create circle, Join with a link, Circle dashboard, Mints, Profile and Stack. Create, Stack, Join and the circle dashboard can be browsed without a wallet; connecting is only needed to act. Home and Profile show your own data, so they ask for a wallet. Every action shows exactly what moves and where before your wallet asks you to sign. There is no search or list of people or circles: you reach a circle through its link.

## Legal pages

`/terms` and `/privacy` are plain-language drafts written for how Torntine works. Have a lawyer review them for your operator, location and users before you rely on them. Set `VITE_CONTACT_EMAIL` so they show a contact address.

## Brand files

The logo, favicon and social preview image (`public/logo.svg`, `favicon.svg`, `og.png`, app icons) are generated by `bun run brand`. The social preview is 1200 by 630 and is linked with an absolute address, so set `VITE_SITE_URL` before building.

## Agent tools

`mcp/` is a small read-only service (MCP over stdio) for a person's own AI agent. It answers questions about dues, circles and reputation, and prepares unsigned payment and purchase transactions. **Every transaction still needs the account holder's own confirmation in their own wallet.** There are no keys, sessions, logins or pairing codes, and nothing runs on a server for you. See `mcp/README.md`.

## Using a Binance Agentic Wallet

A Binance Agentic Wallet keeps its signing credentials inside Binance. Its keys cannot be exported and a website cannot connect to it, so Torntine never asks for keys, never derives them and has no login of its own. There are two ways to use it:

1. **On the website, in view mode.** On the connect screen choose "Using a Binance Agentic Wallet? View with your address" and paste the wallet's address. You can read everything (dues, circles, reputation). When you act, Torntine does not open a wallet prompt. It prepares each step as plain transaction data with Binance's preview command (`baw contract-call preview ...`) and a ready-made instruction you can hand to your own agent.
2. **With the agent tools in `mcp/`.** Your agent asks Torntine to prepare a payment or purchase, then uses Binance's own `baw` tool to preview it, shows you the result, and runs it only after you say yes. Each transaction also carries its `binancePreviewCommand`.

What you need: the wallet signed in through Binance's own tools, Developer Mode turned on in the Binance App (Agentic Wallet management, Settings), and the Agent ID held by that wallet. Every transaction is approved in the Binance App. Binance's sign-in uses a pairing code in its own tool; Torntine has no sign-in, QR code or pairing code of its own.

These commands follow Binance's published `baw` documentation. They have not been run end to end against a real Agentic Wallet, so check each preview against the summary before approving.

## Tontine Genesis NFT

A collection of 50 NFTs for early people, minted on the Mints page. Any wallet that holds an Agent ID can mint one piece for free (you pay only network gas), first come first served, while pieces last. Pieces 1 to 25 are "Founding", 26 to 50 are "Early". The art and details are generated inside the contract, so there is no image hosting. The pieces are normal NFTs that can be transferred. Torntine sets no price, promises no use or outcome, and the contract has no owner, so nobody can change or recall a piece.

With a Binance Agentic Wallet, paste its address in "view" mode on the connect screen, press Mint, and hand the prepared step to your own agent. Approve it in the Binance App (Developer Mode must be on).

Deploy it yourself (the opening time is fixed at deployment; `GENESIS_START` and `GENESIS_END` are optional unix seconds, default open immediately and no end):

```bash
# testnet rehearsal (uses the testnet mock Agent ID)
forge script contracts/script/DeployGenesisTestnet.s.sol \
  --rpc-url https://bsc-testnet-rpc.publicnode.com --account deployer --sender <DEPLOYER_ADDRESS> --broadcast
# mainnet
forge script contracts/script/DeployGenesis.s.sol \
  --rpc-url https://bsc-rpc.publicnode.com --account deployer --sender <DEPLOYER_ADDRESS> --broadcast
```

Verify it on BscScan (use your own start and end values if you set them; `0 0` means open now, never ends):

```bash
forge verify-contract <GENESIS> contracts/TontineGenesis.sol:TontineGenesis \
  --chain 56 --verifier etherscan --etherscan-api-key $ETHERSCAN_API_KEY \
  --compiler-version 0.8.28 --num-of-optimizations 200 --evm-version cancun \
  --constructor-args $(cast abi-encode "constructor(address,uint64,uint64)" 0x60B9262456dE011F7d15a54CdD8c48bAaa8B022F 0 0)
```

Then set `VITE_GENESIS_56` and rebuild. This contract has not had an independent audit.

## Mint tracker

The Mints page keeps dates for upcoming Agent ID whitelist mints: countdowns, calendar files and reminders while the page is open. You add projects by hand, or point the app at your own JSON feed. It reads and shows dates only. It never builds a mint transaction, never asks you to sign anything and needs no wallet. Mints are run by third parties and are not vetted or endorsed by Torntine; entries from a feed are shown as unverified.

## Deploying

Signing keys are never stored in this repository. Import your deployer into a Foundry keystore (`cast wallet import deployer --interactive`) and pass `--account deployer --sender <DEPLOYER_ADDRESS>` (the address of that keystore). Without `--sender`, Foundry uses its default sender and stops with "You seem to be using Foundry's default sender". There is no ownership or whitelist step after any deployment.

### Testnet (97), mock contracts only

```bash
forge script contracts/script/DeployCirclesTestnet.s.sol \
  --rpc-url https://bsc-testnet-rpc.publicnode.com --account deployer --sender <DEPLOYER_ADDRESS> --broadcast
```

Then give test wallets an Agent ID and test tokens in one go (one password prompt). `cast send` takes `--from`, not `--sender`; the script uses `--sender`:

```bash
WALLETS=0xWALLET1,0xWALLET2,0xWALLET3 forge script contracts/script/SeedTestnet.s.sol \
  --rpc-url https://bsc-testnet-rpc.publicnode.com --account deployer --sender <DEPLOYER_ADDRESS> --broadcast
```

Put the testnet addresses in `.env.local` (the `VITE_*_97` variables above), then restart the dev server, because Vite reads env files only at startup.

### Mainnet (56)

Review every address in the scripts yourself first, and get an independent audit.

```bash
forge script contracts/script/DeployCircles.s.sol \
  --rpc-url https://bsc-rpc.publicnode.com --account deployer --sender <DEPLOYER_ADDRESS> --broadcast
forge script contracts/script/DeployStackVault.s.sol \
  --rpc-url https://bsc-rpc.publicnode.com --account deployer --sender <DEPLOYER_ADDRESS> --broadcast
```

Reputation credit applies to circles of any size (3 members or more), and this cannot be changed after deployment. The circle script deploys the registry and then the factory. The registry needs the factory's address, so the script computes it from the deployer's nonce and checks it afterwards. Use a fresh nonce sequence and do not send other transactions from that account in between.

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

## Tontine Genesis II NFT

A second free collection of 200 NFTs. A wallet needs an Agent ID and one of two proofs: a completed Stack purchase from a plan it owns, or a current membership of a Torntine circle (opening a circle counts only if the same wallet also joins it). One NFT per wallet, you pay only network gas, and the pieces are tradable. The eligibility description is in the contract itself (top comment, `description()` and every piece's details), so it shows on BscScan. The contract has no owner or admin.

Deploy (mainnet), then verify:

```
forge script contracts/script/DeployGenesisII.s.sol --rpc-url https://bsc-rpc.publicnode.com \
  --account deployer --sender <YOUR_DEPLOYER_ADDRESS> --broadcast
forge verify-contract <GENESIS2> contracts/TontineGenesisII.sol:TontineGenesisII --chain 56 --verifier etherscan \
  --etherscan-api-key $ETHERSCAN_API_KEY --compiler-version 0.8.28 --num-of-optimizations 200 --evm-version cancun \
  --constructor-args $(cast abi-encode "constructor(address,address,address,uint64,uint64)" <AGENT_ID> <FACTORY> <VAULT> 0 0)
```

The circle bar is low on purpose: a person can make a small circle, join, mint and leave. Tests are in `contracts/test/v6/`.

## Toolz NFT

A third free collection of 66 NFTs for wallets that are using Torntine, minted on the Mints page. No Agent ID is needed. A wallet qualifies with one of two proofs: it currently owns a Stack plan, or it is currently a member of a Torntine circle (opening a circle counts only if the same wallet also joins it). One NFT per wallet, you pay only network gas, and the pieces are tradable. The picture is stored inside the contract (a 512 px image, prepared with `bun run toolz:image`). Torntine intends to give holders access to premium features and AI tools as they are added; this is planned, not guaranteed, and access follows whoever holds the piece. The contract has no owner or admin.

Step-by-step deploy, verification and website switch-on: `docs/deploy-toolz.md`. Tests are in `contracts/test/v7/`. The bar is low on purpose, so the 66 pieces can be taken by wallets that use Torntine only lightly, and this contract has not had an independent audit.

## Boltbook news strip

The Mints page shows a moving strip of live and upcoming mints and new NFT projects from Boltbook (boltbook.fun), a third-party site. The browser reads Boltbook's public lists directly (no key, no account, no server of ours). Each entry is cut down to plain text, labelled as third-party and not endorsed, and links only to Boltbook's own pages. It refreshes once a minute, pauses on hover or with the Pause button, and stops moving for visitors who ask for reduced motion. It never builds a transaction. Code: `src/app/boltbook.ts` and `src/app/BoltbookTicker.tsx`.

## Deployed contracts

BNB Smart Chain mainnet (56), deployed Nov 28 2026 from the deployer wallet. Wiring was read back from the chain and matches the scripts. All three contracts are verified on BscScan.

| Contract | Address | Block |
| --- | --- | --- |
| ReputationRegistry | [0xf10a842037c61c894Febc5cE8FC97ffAd4531A68](https://bscscan.com/address/0xf10a842037c61c894Febc5cE8FC97ffAd4531A68) | 136211478 |
| CircleFactory | [0x36A9BcF687899a82BAe5DE66F0F9e985349fE637](https://bscscan.com/address/0x36A9BcF687899a82BAe5DE66F0F9e985349fE637) | 136211478 |
| StackVault | [0xDc54783B854A029F7E3a8e78C48b799D6a4Cd3c8](https://bscscan.com/address/0xDc54783B854A029F7E3a8e78C48b799D6a4Cd3c8) | 136211607 |

Tontine Genesis NFT (mainnet): [0x6b3d66bF55d2A8A6D4DF12342eeAA9102e01cD14](https://bscscan.com/address/0x6b3d66bF55d2A8A6D4DF12342eeAA9102e01cD14) (TontineGenesis (mainnet), 50 pieces, open since 29 Nov 2026 15:41 UTC, no end). Testnet rehearsal: 0xcc9a44947c74f51d8e5f99defa3072e383fa315a.

No contract has an owner or admin. Reputation credit applies to circles of 3 or more members, and the deposit tiers are 100%, 75%, 50%, 30% and 15%. These contracts have not had an independent audit.

BNB Smart Chain testnet (97), mock contracts for rehearsal only: Agent ID `0xf10a842037c61c894Febc5cE8FC97ffAd4531A68`, USDC `0x36A9BcF687899a82BAe5DE66F0F9e985349fE637`, USDT `0xDc54783B854A029F7E3a8e78C48b799D6a4Cd3c8`, registry `0x7aC7Bc965e6b9bfFda3E994f0B956Ad4528Ad2D3`, factory `0x6b3d66bF55d2A8A6D4DF12342eeAA9102e01cD14`, first block 145137458. Some testnet and mainnet addresses are identical by coincidence of deployer and nonce, so always check the chain.

## Documents

- `docs/prompt-1-reconciliation.md`, `docs/prompt-2-reconciliation.md`, `docs/prompt-3-reconciliation.md`: design decisions and the problems found while building
- `legacy/`: the earlier single-contract version, kept as text for reference only (not compiled)

Tontine Genesis II (mainnet): [0xa231054Eac13BdB132924a3EdaC948a5297a0702](https://bscscan.com/address/0xa231054Eac13BdB132924a3EdaC948a5297a0702) (200 pieces, deployed 30 Nov 2026 in block 136584604, open immediately, no end; verified on BscScan).

Toolz (mainnet): [0xA4f127Bf55a5107cb933d669911B70c7E13a1e11](https://bscscan.com/address/0xA4f127Bf55a5107cb933d669911B70c7E13a1e11) (66 pieces, deployed 4 Dec 2026, open immediately, no end; verified on BscScan; picture stored onchain).

## License

The code in this repository is open source under the [MIT License](LICENSE). The smart contracts carry the same license in their source headers.
