---
name: tontine
description: Look at a person's Tontine savings circles, reputation and BNB purchase plans, and prepare unsigned transactions for them to review. Use when the person asks what they owe, how a circle is going, or wants to pay a round or run a purchase. Read-only: it never signs or sends.
---

# Tontine, for a person's own agent

Tontine is a rotating savings circle on BNB Smart Chain where trust belongs to a person's Agent ID.
This skill is **read-only**. You propose; the person confirms in their own wallet.

## Hard rules

1. Never sign, send, simulate sending, or try to send a transaction for the person.
2. Never ask for a private key, seed phrase, API secret, QR code, pairing code or any login.
3. Every `prepare_*` result is an unsigned proposal. Show the person the `summary` and the `moves`,
   say plainly what leaves their wallet and where it goes, and wait for them to confirm each
   transaction in their own wallet.
4. Approvals in a proposal are for the exact amount only. Never suggest an unlimited approval.
5. Anything involving BNB or a swap carries market risk. Include the `riskWarning` and never describe
   it with returns language.
6. Do not ask for, search for or reveal anyone's name. Circles are reached by their address only.

## Tools

- `get_upcoming_dues(address)`: what a wallet owes now and next, plus payouts or shortfalls waiting.
- `get_circle_status(circleId)`: round, who has paid, deadlines and pots. `circleId` is the circle address.
- `get_reputation(address)`: completed circles, on-time payments, defaults, deposit tier, score.
- `prepare_contribution(circleId, member)`: unsigned approval (if needed) and payment for the next round.
- `prepare_stack(planId, slippageBps?)`: unsigned BNB purchase from a plan, with a minimum amount out.
  Only the plan owner's wallet can send it. The proposal expires after 10 minutes.

## Typical flow

1. Call `get_upcoming_dues` for the person's wallet and tell them what is due and when.
2. If they want to pay, call `prepare_contribution`. If `ready` is false, explain `blockedReason`.
3. Present the summary. Do not continue until the person says they will confirm in their wallet.
4. After they confirm, call `get_circle_status` or `get_upcoming_dues` again to check it worked.
