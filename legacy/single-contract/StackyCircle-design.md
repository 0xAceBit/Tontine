# StackyCircle: Design Doc

## 1. Metadata

- Status: Draft (awaiting your confirmation)
- Target chain: BNB Smart Chain, mainnet (56) and testnet (97, mock tokens only)
- Language / toolchain: Solidity 0.8.28, Foundry, OpenZeppelin 5.x (`SafeERC20`, `ReentrancyGuard`, `Ownable2Step`)
- Contract: `contracts/StackyCircle.sol` (single contract, immutable, no proxy)
- Test-only: `MockAgentId`, `MockStable` (18 decimals), never deployed to mainnet
- Reviews: [ ] Design  [ ] Security  [ ] Compliance (hackathon rules)

## 2. Action Items (living)

- Awaiting: DCA router and WBNB addresses (module is frontend-only, see 3.2).
- Awaiting: your confirmation of the tier table (section 10.3) and the parameters (section 10.1).

## 3. Goals / Non-Goals

### 3.1 Goals
- A rotating savings circle: `n` members each contribute `c` per round, one member receives the pot per round.
- Trust anchored to the person: Agent ID is the membership gate, the reputation key, and the input to bond sizing.
- Funds only ever move on the signing user's own transaction.

### 3.2 Non-Goals
- No scheduled or automated pulls. No keeper, no allowance-based auto-debit.
- No DCA contract. The BNB stacking module is frontend-only: the user signs an exact-amount approval and one router swap. Nothing custodial to attack, nothing for an owner to touch.
- No wallet or name directory. No stored names or handles. Invites are link or code only.
- No upgradeability, no admin withdrawal, no fee.
- No guarantee against loss. Bonds can be discounted by reputation, so a coordinated default can leave a recipient short (section 15).

## 4. Requirements

### 4.1 Functional
- F1. Anyone can create a circle with token, contribution, size, round length, join deadline, optional invite hash.
- F2. A member joins only if they hold an Agent ID, passing its token id, and post a bond sized by that Agent ID's reputation.
- F3. The circle starts the moment the last seat is taken. Payout order is join order.
- F4. Each round, each member contributes exactly `c`. After the round ends, the round's recipient claims the pot.
- F5. A missed contribution is covered from that member's bond and recorded against their Agent ID.
- F6. After the last round closes, each member withdraws their remaining bond.
- F7. Before the start, a member can leave and get their bond back.

### 4.2 Security (testable assertions)
- S1. No function transfers tokens out except to `msg.sender` for that caller's own refund, bond or pot.
- S2. No function pulls tokens from an address other than `msg.sender`.
- S3. Each pull equals exactly the amount the UI approved (`expectedBond` check for bonds, `contribution` for rounds). Allowance left after a tx is 0.
- S4. Owner cannot move, freeze, or redirect any user funds. Owner can only pause new circles and new joins, and edit the token whitelist for new circles.
- S5. `sum(bonds) + sum(unclaimed pots)` per token never exceeds the contract's token balance.
- S6. Every exit path (leave, contribute, close, claim, withdraw) works while paused.
- S7. An Agent ID and a wallet can each occupy at most one seat per circle.

## 5. Terminology & Actors

- Circle: one savings group. Round: one payout period. Pot: `n * c` for a round.
- Agent ID: ERC-721 at `0x60b9262456de011f7d15a54cdd8c48baaa8b022f` (BSC mainnet). Facts verified by reading the chain: name "SPACE ID Agent ID", symbol `AI`, not enumerable, no `totalSupply`, token id = `keccak256(handle)`, standard `balanceOf` and `ownerOf`, `Ownable2Step`, signer-gated minting.
- Bond: tokens a member locks at join, used only to cover that member's missed contributions.

| Actor | On-chain | Trust | Can do |
| --- | --- | --- | --- |
| Member | wallet holding an Agent ID | untrusted | create, join, leave (pre-start), contribute, close rounds, claim, withdraw bond |
| Anyone | any wallet | untrusted | `closeRound` (accounting only, no token transfer) |
| Owner | `0x02abaB11438067Ee6BfB0FB72E24fD0A2935c9E8` | semi-trusted | pause new circles and joins, whitelist tokens for new circles |
| Agent ID contract | external | trusted for identity only | answers `balanceOf`, `ownerOf` |
| Whitelisted token | external | trusted standard ERC-20 | USDT, USDC on BSC |

## 6. Language / Runtime

Solidity 0.8.28 (checked math, custom errors), Cancun EVM per the project config. BSC accepts this bytecode. Verify on BscScan with the same compiler settings.

## 7. Transaction & Execution Model

Atomic. Checks, then effects, then token interaction, with `nonReentrant` on every function that moves tokens. The only external calls are the whitelisted ERC-20 (via `SafeERC20`) and the Agent ID view calls.

## 8. Chain Standards & Interfaces

- ERC-721 read-only via a minimal interface (`balanceOf`, `ownerOf`). The contract does not rely on the Agent ID being non-transferable (S7 and section 10.2 hold either way).
- ERC-20. USDT and USDC on BSC are 18 decimals (confirmed onchain). The contract is decimal-agnostic: amounts are base units. The UI reads `decimals()`.
- No permit (BSC USDT does not support it). No EIP-712.

## 9. Architecture Overview

```mermaid
sequenceDiagram
  participant M as Member
  participant C as StackyCircle
  participant A as Agent ID
  M->>C: createCircle(...)
  M->>C: approve(bond) on token, then join(id, agentId, code, expectedBond)
  C->>A: balanceOf, ownerOf
  C-->>M: Joined (pulls exactly bond)
  Note over C: last seat taken -> startTime set
  M->>C: approve(c), contribute(id)
  M->>C: claim(id, round) after round ends (recipient only)
  C-->>M: pot (to msg.sender)
  M->>C: withdrawBond(id) after final round
```

### Flow of funds

| Step | Who moves what | Invariant |
| --- | --- | --- |
| join | member -> contract: exactly `bond` | allowance consumed = bond; bond recorded |
| leave (pre-start) | contract -> member: their bond | only to `msg.sender` |
| contribute | member -> contract: exactly `c` | one per member per round; adds `c` to round pot |
| closeRound | accounting only | each missed `c` moves from bond to pot, bounded by remaining bond |
| claim | contract -> recipient: round pot | recipient only, once, round closed |
| withdrawBond | contract -> member: remaining bond | after all rounds closed, once |

Resting-state invariant: contract balance per token >= bonds + unclaimed pots. The contract holds funds at rest (custody); nobody but the entitled member can withdraw them.

Dependencies: Agent ID contract, whitelisted ERC-20s, BSC block timestamps (tolerance: round lengths are at least 1 day, so minute-level validator skew is irrelevant).

## 10. Contract Design

### 10.1 Parameters and bounds (constants)
- Size `n`: 3 to 20 (bounds every loop).
- Round length: 1 day to 90 days.
- Join deadline: at most 30 days from creation.
- Reputation credit counts only for circles with `n >= 5`.

### 10.2 Agent ID gate and key
`join` takes `agentId` from the caller. The contract requires `balanceOf(msg.sender) > 0` and `ownerOf(agentId) == msg.sender`. Reputation, seat uniqueness and bond sizing all key off `agentId`, not the wallet. The UI derives the id as `keccak256(handleOf(address))` (read-only), the contract only needs the standard calls. A wallet holding several IDs still fills one seat.

### 10.3 Reputation and bond sizing
Per `agentId`: `defaults` (circles with at least one default), `completed` (informational count), and per token the three largest contributions of circles it finished cleanly (size >= 5). Bond = `ceil(c * (n - 1) * bps / 10000)`. `k` is how many of those three entries are `>= c` for the same token, so history only discounts circles of the same size or smaller (this stops farming small circles and then using the discount on a large one):

| State | bps |
| --- | --- |
| any default recorded | 10000 |
| k = 0 | 10000 |
| k = 1 | 7500 |
| k = 2 | 5000 |
| k = 3 | 2500 (floor) |

Residual risk: a discounted member who defaults can leave later recipients short, and friends can still farm history together at equal size at the cost of time and locked funds.

`(n - 1) * c` is the most a member can owe others: if they take the pot and then miss every other round, the bond covers each missed `c`. In their own round, a miss only reduces their own pot. Constants are immutable and the owner cannot change them.

### 10.4 Roles
| Role | Holder | Permissions | Why |
| --- | --- | --- | --- |
| owner | `0x02ab...c9E8`, `Ownable2Step`, `renounceOwnership` disabled | `setPaused`, `setTokenAllowed` | spam and bad-token control, nothing else |

### 10.5 Storage
- `circles[id]`: token, size, roundDuration, joinDeadline, startTime, joined, closedRounds, contribution, inviteHash (packed).
- `members[id]`: `address[]`, in join order (swap-and-pop on pre-start leave).
- `seat[id][addr]`: slot+1, agentId, bond (uint128), defaulted, bondWithdrawn.
- `agentSeat[id][agentId]`: bool, enforces S7.
- `rounds[id][r]`: pot (uint128), paidBitmap (uint32), closed, claimed.
- `reputation[agentId]`: completed (uint32), defaults (uint32).
- `allowedToken[token]`, `paused`, `nextCircleId`.

### 10.6 Writes
| Function | Caller | Does | Reverts when |
| --- | --- | --- | --- |
| `createCircle(token, contribution, size, roundDuration, joinDeadline, inviteHash)` | anyone (not while paused) | stores circle, emits `CircleCreated`. No funds | token not whitelisted, bounds violated |
| `join(id, agentId, code, expectedBond)` | Agent ID holder (not while paused) | checks gate and invite, pulls exactly bond, records seat, starts circle if full | no Agent ID, not owner of id, seat taken, invite wrong, deadline passed, bond differs from `expectedBond`, circle full or started |
| `leave(id)` | member, before start | refunds bond to caller, frees seat | circle started, not a member |
| `contribute(id)` | member | during current round, pulls exactly `c`, sets paid bit | not started, finished, not member, already paid |
| `closeRound(id, r)` | anyone | after round end or when all paid: covers misses from bonds, records defaults, closes. On the last round, finalizes reputation | round not over, already closed, round not yet reached |
| `claim(id, r)` | recipient of round r | closes the round if needed, transfers pot to caller | caller not recipient, already claimed, round not over |
| `withdrawBond(id)` | member | after all rounds closed, transfers remaining bond to caller | not all closed, already withdrawn, nothing to withdraw |
| `setPaused(bool)` | owner | pauses `createCircle` and `join` only | not owner |
| `setTokenAllowed(token, bool)` | owner | affects new circles only | not owner |

Token pulls use a balance-delta check and revert if received != requested (fee-on-transfer protection).

### 10.7 Events
`CircleCreated(id, creator, token, contribution, size, roundDuration, joinDeadline)`, `Joined(id, member, agentId, bond)`, `Left(id, member)`, `Started(id, startTime)`, `Contributed(id, round, member)`, `Defaulted(id, round, member, covered)`, `RoundClosed(id, round, pot)`, `Claimed(id, round, recipient, amount)`, `BondWithdrawn(id, member, amount)`, `ReputationUpdated(agentId, completed, defaults)`, `Paused(bool)`, `TokenAllowed(token, bool)`. No names or handles are ever emitted or stored.

## 11. Specification

Principles: (1) a transfer out always goes to the signer of that transaction; (2) a transfer in is always exactly what that signer approved; (3) the owner never touches balances.

## 12. Deployment & Initialization

Constructor args: `agentId` address, `initialOwner`. Token whitelist is set after deploy by the owner (USDT, USDC). Deploy from your own key via `forge script`, then `forge verify-contract` on BscScan. The built-in deploy tool here does not cover BSC, so deployment and mainnet broadcast are yours. Mainnet deploy scripts will be written only after you confirm the mainnet notice from earlier.

Mainnet parameters (documentation only, nothing is deployed): USDT `0x55d398326f99059ff775485246999027b3197955`, USDC `0x8ac76a51cc950d9822d68b83fe1ad97b32cd580d`, owner `0x02abaB11438067Ee6BfB0FB72E24fD0A2935c9E8`. Note the first of your two addresses is USDT and the second is USDC (confirmed by reading `symbol()`).

## 13. Upgradeability

None. Migration = new contract at a new address; existing circles finish on the old one, since every exit works without the owner.

## 14. Key Management

Owner is the only key. Recommended: a multisig. Two-step transfer. Renounce disabled.

## 15. Security Considerations

| Vulnerability | Applicable? | Mitigation |
| --- | --- | --- |
| Reentrancy | Yes (token calls) | CEI + `nonReentrant` on all movers |
| Access control | Yes | owner only for pause and whitelist; user functions gated by seat or recipient |
| Overflow | Checked 0.8 | `uint128` casts guarded; no `unchecked` except loop counters |
| Unchecked returns / odd tokens | Yes | `SafeERC20`, whitelist, balance-delta check |
| Fee-on-transfer / rebasing | Yes | revert if received != amount |
| Signature replay | N/A | no signatures |
| Front-running | Partly | invite code is revealed in the join tx. A sniper needs an Agent ID and a full bond, and can only take a seat. Documented |
| Oracle / flash loan | N/A | no prices |
| DoS | Yes | pull payouts; loops bounded by `n <= 20` |
| Delegatecall / proxy | N/A | none |
| Timestamp | Yes | day-scale windows |
| Approval persistence | Yes | UI approves exact amounts; `expectedBond` makes consumption exact |
| Centralization | Yes | owner cannot touch funds; see 16 |
| Sybil reputation farming | Yes | one Agent ID per human limits it; credit only for `n >= 5`; max discount 75% |
| Agent ID transferability unknown | Yes | uniqueness per wallet and per id; reputation moves with the id; no safety property depends on soulbound behavior |
| Under-collateralized circle | Yes (residual) | discounted bonds mean a coordinated default can leave a recipient short. The UI states this |

## 16. Trust Model & Threat Analysis

| Actor | Worst case if compromised | Mitigation | Detection |
| --- | --- | --- | --- |
| Owner key | Pause new circles and joins; whitelist a malicious token for new circles | Multisig; existing circles unaffected; users see the token before joining | `Paused`, `TokenAllowed` events |
| Agent ID owner | Can change which wallets hold IDs (mint signer) | Out of scope, external; contract limits harm to one seat per id | n/a |
| Whitelisted token issuer | Freeze or blacklist | Out of our control, disclosed | n/a |

## 17. Emergency Response

`setPaused` stops creation and joins only. Contributions, closing, claims and withdrawals keep working so nobody is locked in. No rescue function exists by design (it would be an admin withdrawal).

## 18. Failure Scenarios

- Member stops paying: bond covers each missed `c` until empty, then the pot is short for later recipients. Reputation hit.
- Recipient never claims: pot stays claimable forever, no one else can take it.
- Circle never fills: past the join deadline, members `leave` and recover bonds.
- Token reverts or blacklists a member: only that member's call fails; other members' flows continue.

## 19. Priorities & Tradeoffs

| Decision | Rejected | Why |
| --- | --- | --- |
| Pull-based claims | Auto-send pot on close | Hard rule: no transfers without the recipient's own tx; also avoids DoS |
| Bond covers misses internally | Admin/keeper slashing | No privileged party; accounting only, no token moves until the owner of the funds withdraws |
| Flat bond independent of seat | Seat-based bond | Simpler, safe against early-default patterns; later seats are over-collateralized |
| Join order = payout order | Random order | No safe randomness on-chain |
| Frontend-only DCA | DCA contract with plans | Scheduled pulls are banned; a contract adds risk with no benefit |
| Caller-supplied `agentId` verified by `ownerOf` | Requiring enumerable or `handleOf` | The contract only needs the standard ERC-721 calls |

## 20. Testing Strategy

`forge test`: happy path (full circle), every revert, exact-allowance consumption (allowance 0 after join and contribute), default and bond coverage, tier changes, pause blocks only create and join, whitelist, fuzz on bond math and pot totals, invariant: contract balance >= bonds + unclaimed pots, owner can't move funds (no such function), reentrancy via a hostile token. Then a security review, static analysis, and fork tests against BSC mainnet state (read-only) once you confirm mainnet work.

## 21. Third-party Libraries

OpenZeppelin `SafeERC20`, `ReentrancyGuard`, `Ownable2Step` (already a dependency, widely reviewed). Nothing else.

## 22. Monitoring

Alert on `Paused`, `TokenAllowed`, `Defaulted`. Everything else is informational.

## 23. Worked Example

5 members, `c = 100` USDT, round = 7 days. New Agent IDs bond `100 * 4 = 400`. Each approves 400, joins. Round 0: each approves 100, contributes. Day 7: member 0 claims 500. Member 3 missed round 1: `closeRound` moves 100 from their bond to the pot, records a default, and their next bond is 100% again.
