# Prompt 4: BSC fork test results

Fork tests live in `contracts/test/v4/`. They fork BNB Smart Chain mainnet at a pinned block and use
the real USDT, USDC, Agent ID and PancakeSwap V2 router. They skip cleanly if the RPC is unreachable.

Run one file at a time (fork RPC calls are slow):

```bash
timeout 240 forge test --match-path contracts/test/v4/V4.Happy.t.sol
```

## Coverage

| File | Tests | What it proves |
| --- | --- | --- |
| `V4.AgentId.t.sol` | 7 | Wallets without an Agent ID cannot join or contribute (real contract and `vm.mockCall` on `balanceOf`); losing the ID mid-circle blocks contributing but not claiming or withdrawing |
| `V4.Happy.t.sol` | 7 | Full 4-member circles for USDC and for USDT, balances reconcile to the wei, grace-window payments accepted without on-time credit |
| `V4.Bond.t.sol` | 7 | Flat bond across slots, 100/75/50/30/15% tier progression, largest-clean-contribution cap |
| `V4.Default.t.sol` | 6 | (a) default covered by the member's own bond: recipient fully paid, default recorded, full bond forever, joining NOT blocked. (b) shortfall: partial payout, joining blocked until `repayShortfall`, top-ups claimed |
| `V4.Allowance.t.sol` | 11 | Oversized, unlimited, undersized and zero approvals revert for join, contribute, repayShortfall, createPlan and depositToken; fee-on-transfer tokens rejected; factory rejects other tokens |
| `V4.Invariant.t.sol` | 7 | Tokens in = tokens out + balances held; wind-down leaves the circle at exactly 0 |
| `V4.ReentrancyToken.t.sol` | 8 | Hostile token cannot re-enter claimPayout, claimTopUp, contribute, join, leave, repayShortfall, withdrawBond |
| `V4.ReentrancyRegistry.t.sol` | 8 | Hostile or gas-burning registry cannot re-enter or block coverDefault, claimPayout, finalize or exits; low gas cannot skip a required notice |
| `V4.Registry.t.sol` | 18 | Write permissions, events for every change, tier and score boundaries, no admin functions |
| `V4.Vault.t.sol` | 19 | Real-router stacking, slippage, interval, ownership, refunds, circle-plus-vault coexistence |
| `V4.Gas.t.sol` | 19 | Gas measurements below |

## Gas (callee gas, cold storage, real tokens; add about 21k per transaction)

| Call | USDC | USDT |
| --- | --- | --- |
| join | first 136,812; later about 103k to 114k | first 129,082; later about 95k to 106k |
| contribute | first 124,414; later about 77k to 86k | first 116,684; later about 70k to 78k |
| claimPayout (funded) | 38,217 | 33,449 |
| claimPayout settling every miss, 12 members | about 2.40M | about 2.40M |
| coverDefault | average 35k to 44k, max 99k | same |
| finalize (clean) | 98,657 (4 members), 263,041 (12) | same |
| withdrawBond | 32,893 | 28,125 |
| StackVault createPlan | first 149,463 | first 141,779 |
| StackVault stack | first 187,836 | first 178,573 |

## Notes

- One test-side fix during this run: `test_LowGasCannotSkipRequiredNotice` used an exact-match revert
  check, but the error carries arguments, so it now uses a partial match on the same error. No assertion
  was weakened and no contract source was changed.
- No contract bugs were found by the fork suite.
- The rule you confirmed is enforced: only an unpaid shortfall blocks joining. A default fully covered by
  the member's own bond means a full bond forever but does not block.
