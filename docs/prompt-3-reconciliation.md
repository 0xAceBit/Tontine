# Prompt 3 vs what is already built

## State of the build
- `CircleFactory`, `Circle`, `ReputationRegistry` (address-keyed, repayment path): written, reviewed, 256 tests green. Deploy scripts `DeployCircles` and `DeployCirclesTestnet` are written.
- Frontend, README and AGENTS.md still describe the old single contract. They are updated after the vault, once the circle and vault APIs are final.
- No vault exists yet. The earlier Stack BNB page swaps directly through the router from the browser, with no contract.

## Router
Not yet supplied by you. Earlier I read this one onchain and did not use it: `0x10ED43C718714eb63d5aA57B78B54704E256024E`. Its `WETH()` equals the WBNB you gave (`0xbb4C…095c`), its factory is `0xcA143Ce32Fe78f1f7019d7d551a6402fC5350c73`, and USDT/WBNB and USDC/WBNB quote fine. It stays a constructor argument either way.

## Problems in the spec
1. **contributeAndStack cannot be a vault function (High).** `Circle.contribute()` credits and pulls from `msg.sender`. If the vault calls it, the vault is the caller, not the member, so it reverts with NotMember. Making it work means either adding a pay-on-behalf function to Circle (reopens the audited contract, and the vault would briefly hold the user's money) or using a wallet that batches two calls. It also conflicts with "never touches circle funds".
2. **minOut from getAmountsOut inside the same transaction does not stop sandwiching (High).** A sandwicher moves the pool first, then your swap reads the already-moved price. The real protection is a minimum computed off-chain when you sign. The contract should take the minimum from the caller and also enforce the quote-based floor.
3. **"User cap" for slippage has no parameter (Medium).** `createPlan` has no field for it.
4. **Token choice (Low).** `createPlan(token, ...)` could accept any token. I will restrict it to the two allowlisted stablecoins (constructor arguments, 18 decimals, same as the factory).
5. **Fork tests (Info).** They need a pinned block and a public RPC. Latest block read just now: 135233435. I will pin an earlier block.

## Defaults I will apply
- No owner, no keeper, no admin. Router, WBNB and both stablecoins are immutable constructor arguments, checked for code and for `router.WETH() == wbnb`.
- `createPlan` pulls exactly `totalBudget` (exact allowance enforced, balance-delta check, allowance zero afterwards).
- `stack` approves the router for exactly `perBuyAmount`, swaps with `swapExactTokensForETH` along [stable, WBNB], sends BNB straight to the plan owner, and resets the router allowance to 0 in the same call.
- `withdrawRemaining` is owner-only, any time, to the owner only. A `topUp` is not added unless you ask.
