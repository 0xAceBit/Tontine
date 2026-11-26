# Prompt 1 vs what is already built

Nothing has been changed yet. This is the check-and-balance pass before the rebuild.

## 1. What exists today

- `contracts/StackyCircle.sol`: one contract holding all circles. Agent ID gate, flat bond, internal reputation, owner can pause and whitelist tokens. 168 tests, three review rounds.
- Frontend (`src/tontine/`) wired to that single contract. Deploy scripts, README, design doc.

## 2. Prompt 1 requirement by requirement

| Requirement | Today | Action |
| --- | --- | --- |
| Factory deploys one Circle per circle | Single contract | Split into `CircleFactory` and `Circle` |
| Immutable Agent ID, registry, 2 stablecoins | Owner whitelists tokens | Move to factory constructor, drop the whitelist |
| No owner after deploy | Owner can pause and whitelist | Remove both. Owner powers become none |
| Members 3 to 12 | 3 to 20 | Change constant |
| roundDuration and graceDuration | Round length only | Add grace |
| Join: Agent ID held, one seat per address, seat = join order | Done, plus one seat per Agent ID | Keep |
| Exact-amount pull, no unlimited approvals | Done, and the contract rejects non-exact approvals | Keep |
| Bond per slot = contribution x (N-1-slot) x tier | Flat contribution x (N-1) x tier | See problem A |
| Tier from a separate registry, floor 15% | Internal, floor 25% | New registry interface, see problem D |
| contribute(): Agent ID still held, within window | Window only | Add the held check |
| coverDefault(member) by anyone after grace | `closeRound` covers everyone in a round | New per-member function |
| claimPayout(): pull, recipient only, round fully funded | Pull, recipient only, no funding gate | See problem B |
| Seats not transferable | No transfer function exists | Keep |
| Views: state, per-member status, next due, bond per slot | Partial | Add |
| ReentrancyGuard, CEI, no admin withdrawal | Done | Keep |
| NatSpec and threat-model block | NatSpec only | Add block |

## 3. Problems in the spec (please decide)

### A. Per-slot bond leaves a hole (High)
With bond = c x (N-1-slot), the bond only covers misses AFTER a member is paid. It does not cover misses BEFORE their turn, and those hurt earlier recipients.

Example, 4 members, 100 each, last slot (bond 0), never pays:
- Rounds 1 to 3: each recipient receives 300 instead of 400.
- Round 4: the defaulter claims 300, having paid nothing.
- Defaulter gains 300. Each of the 3 honest members ends 100 down.

General case: a member in slot s who skips everything gains s x c at the expense of earlier recipients, even at a 100% tier. The flat bond built today closes this, because it covers every round either side of the turn.

### B. "Round fully funded" can deadlock (High)
If claim requires a full pot and a defaulter's bond is too small to cover, nobody can ever claim that round. With no admin path the contributions are stuck. Needs either a partial claim after cover, or a dissolution path that refunds contributions.

### C. Registry and factory depend on each other (Medium)
The factory takes the registry address, and the registry must only accept calls from circles the factory made. Options: precompute the factory address in the deploy script and pass it to the registry (no setter, recommended), or give the registry a one-time setter (an extra power to document).

### D. Tier by completed circles alone can be farmed (Medium)
A member could finish small circles and use the discount in a large one. Today's build avoids this by only counting earlier clean circles of the same size or larger, in the same token. The registry call needs token and contribution for that.

### E. Grace versus "only within the round window" (Low)
If contributions end when the window ends, grace is just a wait before cover. Normally grace is a late-payment window: contributions accepted until window end plus grace, cover allowed after.

### F. Registry key (Low)
The Agent ID contract cannot return a token id from an address. Keying by token id means `join(agentTokenId)` with an ownership check (today). Keying by wallet means `join()` with no argument, which is simpler, and relies on the ID being non-transferable.

## 4. Smaller items I will apply by default

- Tier table, set at deploy, by clean circles finished: 100%, 75%, 50%, 30%, 15% (floor).
- Remaining bond is returned to every member when the circle finishes, including members who defaulted (their covered amounts are already spent).
- Circles are deployed with `new` (no proxy) for easier BscScan verification.
- Bond cover is accounting inside the contract. No tokens move until the owner of the funds withdraws. I will say so in the README and NatSpec, so no one reads it as a transfer without the member's signature.
- Frontend, scripts and README are updated after the contracts, once you add the later prompts. The old single contract stays as reference until the new set passes tests.
