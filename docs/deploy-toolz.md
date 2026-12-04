# Deploy Toolz, step by step

Toolz is a 66-piece free mint for wallets that use Torntine. The picture is stored inside the contract, so there is no image hosting. The contract has no owner, so nothing happens after deployment except verifying it and switching the website on.

Everything below runs on your own computer with your own wallet. Mainnet transactions use real funds and cannot be undone.

## 0. What you need

- Bun and Foundry installed, and this repository cloned (`bun install` done once).
- A Foundry keystore for the deployer: `cast wallet import deployer --interactive`, then note the address as `<DEPLOYER_ADDRESS>`.
- A little BNB for gas on the network you deploy to (testnet: test BNB).
- A BscScan API key in `ETHERSCAN_API_KEY` (for verifying).
- Your original Toolz artwork (the golden spiral and cauldron picture).

## 1. The picture (already included)

The branch already contains finished artwork: `assets/toolz.webp` (512 px, under 24,000 bytes, so it fits one onchain chunk), drawn from `assets/toolz-art.svg`. Open `assets/toolz-preview.html` in a browser to look at the exact bytes that will go onchain. They are stored forever.

To use your own artwork instead, save it as `assets/toolz-original.png` and run `bun run toolz:image`. To redraw the included artwork, run `bun run toolz:art && bun run toolz:image assets/toolz-art.svg`.

Write down the fingerprint to compare after deployment:

```bash
cast keccak 0x$(od -An -v -tx1 assets/toolz.webp | tr -d " \n")
```

Commit `assets/toolz.webp` so anyone can reproduce your deployment.

## 2. Run the tests

```bash
forge test --match-path "contracts/test/v7/*"
```

All tests should pass, including the one that stores your real picture and reads it back.

## 3. Rehearse on testnet (97)

The testnet has the mock circle factory but no Stack vault, so pass any deployed contract that has code as `TOOLZ_VAULT` (a testnet vault you deployed is best).

```bash
export TOOLZ_VAULT=<TESTNET_VAULT_ADDRESS>
forge script contracts/script/DeployToolzTestnet.s.sol \
  --rpc-url https://bsc-testnet-rpc.publicnode.com --account deployer --sender <DEPLOYER_ADDRESS> --broadcast
```

Copy the printed `Toolz (testnet)` address. In `.env.local` set `VITE_TOOLZ_97=<that address>`, restart `bun run dev` (Vite reads env files only at startup) and open the Mints page. Check that the picture shows, that a wallet in a testnet circle can mint, and that a second mint from the same wallet is refused.

## 4. Deploy on mainnet (56)

Review `contracts/script/DeployToolz.s.sol`: it fixes the live CircleFactory `0x36A9BcF687899a82BAe5DE66F0F9e985349fE637` and StackVault `0xDc54783B854A029F7E3a8e78C48b799D6a4Cd3c8`, and it refuses to run on any other chain.

Optional settings (fixed forever): `TOOLZ_START` and `TOOLZ_END` as unix seconds. The default is open immediately with no end.

```bash
forge script contracts/script/DeployToolz.s.sol \
  --rpc-url https://bsc-rpc.publicnode.com --account deployer --sender <DEPLOYER_ADDRESS> --broadcast
```

The script prints the address, the image size and the number of image chunks (1 for a picture of 24,000 bytes or less). Deployment is one transaction and costs a few million gas because the picture is written into the chain.

## 5. Check the deployment

On BscScan open the new address and use Read Contract, or use `cast`:

```bash
cast call <TOOLZ> "MAX_SUPPLY()(uint256)" --rpc-url https://bsc-rpc.publicnode.com        # 66
cast call <TOOLZ> "FACTORY()(address)" --rpc-url https://bsc-rpc.publicnode.com           # the factory above
cast call <TOOLZ> "VAULT()(address)" --rpc-url https://bsc-rpc.publicnode.com             # the vault above
cast call <TOOLZ> "IMAGE_HASH()(bytes32)" --rpc-url https://bsc-rpc.publicnode.com        # equals your fingerprint from step 1
cast call <TOOLZ> "totalMinted()(uint256)" --rpc-url https://bsc-rpc.publicnode.com       # 0
```

## 6. Verify on BscScan

```bash
forge verify-contract <TOOLZ> contracts/Toolz.sol:Toolz --chain 56 --verifier etherscan \
  --etherscan-api-key $ETHERSCAN_API_KEY --compiler-version 0.8.28 --num-of-optimizations 200 --evm-version cancun \
  --guess-constructor-args --watch
```

If guessing fails, give the arguments yourself (they include the picture):

```bash
cast abi-encode "constructor(address,address,uint64,uint64,string,bytes)" \
  0x36A9BcF687899a82BAe5DE66F0F9e985349fE637 0xDc54783B854A029F7E3a8e78C48b799D6a4Cd3c8 0 0 image/webp \
  0x$(od -An -v -tx1 assets/toolz.webp | tr -d " \n") > /tmp/toolz-args.txt
forge verify-contract <TOOLZ> contracts/Toolz.sol:Toolz --chain 56 --verifier etherscan \
  --etherscan-api-key $ETHERSCAN_API_KEY --compiler-version 0.8.28 --num-of-optimizations 200 --evm-version cancun \
  --constructor-args-path /tmp/toolz-args.txt --watch
```

Use your own start and end values instead of `0 0` if you set them. The small data contracts that hold the picture are created by Toolz itself and do not need verifying.

## 7. Switch the website on

Add `VITE_TOOLZ_56=<TOOLZ>` to `.env.local` (and to your host's environment settings), rebuild and redeploy the site. The Toolz card then appears on the Mints page beside the two Genesis cards.

## 8. Make your own first mint

Mint your own piece with a wallet that is in a circle or owns a Stack plan, and confirm the picture and "Earned by" show correctly on BscScan and in your wallet. Then record the address in `AGENTS.md` and `README.md`.

## Using Toolz as a key for premium features

For the planned premium features and AI tools, the app or an agent can call `hasAccess(address)` on the Toolz contract. It is true while the wallet holds a piece. Access follows whoever holds the piece, so a sold or transferred piece moves access with it. Treat it as a planned, not guaranteed, benefit.

## Known limits (also in the contract's header comment)

- The bar is low on purpose, as with Genesis II. Anyone can make a cheap Stack plan or a small circle, so the 66 pieces can be taken by many wallets owned by one person.
- Circle proof is current membership. Someone who only opened a circle without joining it, or who has since left every circle, cannot mint through the circle route. Owning a Stack plan is the other route.
- Eligibility is checked once, at mint time.
- The picture, the supply and the rules cannot be changed after deployment. A mistake is fixed by deploying a new collection.
- This contract has had an automated review and tests only. Get an independent audit before relying on it.
