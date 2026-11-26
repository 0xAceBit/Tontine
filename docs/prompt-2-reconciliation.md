# Prompt 2 vs what is already built

## Verified today (read-only simulation on BSC mainnet)
Transfers, approvals and `setApprovalForAll` on the Agent ID contract all revert with `Soulbound()`. So the Agent ID cannot be moved between wallets by its holder. That makes keying reputation by wallet address safe, and it removes the earlier worry that a person could pass an ID between wallets.

## What changes
| Prompt 2 | Built in prompt 1 | Action |
| --- | --- | --- |
| Keyed by address | Keyed by Agent ID token id | Re-key. `join()` takes no argument again. The per-Agent-ID seat map goes (one seat per wallet is enough because IDs are soulbound). The app no longer needs to read the handle at all |
| State: completedCircles, onTimeContributions, defaults, activeDefault | completed, defaults, top-5 contribution list | New packed record. The top-K list goes (it was a loop) |
| Tier from a documented table | Table indexed by same-or-larger history | Table indexed by completedCircles, packed into one word so the lookup is loop-free |
| Only factory-registered circles write | Same | Keep |
| Unresolved default blocks joining, enforced in `Circle.join` | Not present | Add a registry read in `join`, and writes to set and clear the flag |
| score(address), stats(address) pure reads | reputation(), topClean() | Replace |
| No admin, events for every change | Same | Keep |
| Loop-free, bounded | Top-K insertion loop | Satisfied by the new design |

## Gaps in the spec (decisions needed)
1. **"Resolved" is not defined.** A default in this system is covered from the member's own bond, so at a 100% bond nobody is ever short. A shortfall only appears when a discounted member runs out of bond.
2. **What a default does to the tier.** The table has no input for defaults.
3. **Farming protection.** The old registry only counted earlier clean circles of the same or larger contribution. A plain completedCircles count lets someone finish small circles and use the discount in a large one. Fixing it needs one extra field.
4. **"On time" and "score" are not defined.**

## Also folded in from last turn
Full `forge test`, gas report read, ABI check for admin functions, test clean-up, and a new deploy script. The old tests that depend on token-id keying are rewritten.
