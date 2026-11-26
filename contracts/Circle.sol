// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/*
 * THREAT MODEL
 * - Member: may join once per wallet, leave before start, pay their next
 *   contribution, repayShortfall, claimPayout, claimTopUp, and withdraw their own
 *   remaining bond after finalization. Cannot transfer a seat, debit another
 *   wallet, choose another payout recipient, or change configuration.
 * - Creator: may create a circle; has no special power after creation and must
 *   join and follow exactly the same rules as every other member.
 * - Anyone: may coverDefault, finalize, and syncReputation, without moving tokens.
 *   Nonmembers cannot contribute, repay, claim, leave, or withdraw member funds.
 * - Registry: wallet keyed; hard reads for bondFactorBps and hasActiveDefault
 *   can prevent joins, never exits. Writes are best-effort, gas-capped, and
 *   retryable in order. Every pending-notice attempt requires
 *   REPUTATION_WRITE_GAS * 64 / 63 + 30000 gas or InsufficientGas reverts.
 *   Registry faults cannot veto settlement or exits; callers cannot starve
 *   required notices to silently skip them. On-time writes affect only the
 *   paying caller and are best-effort without a gas guard or retry queue.
 * - Agent ID contract: balanceOf reads only. IDs are verified soulbound onchain
 *   (transfers revert Soulbound()), so wallet = person and one seat per wallet
 *   suffices. Identity read failures may prevent joins/contributions, not exits,
 *   shortfall repayment, or top-up claims.
 * - Token issuer: can freeze transfers; issuer freezes and rebases are out of
 *   scope. Only standard, non-rebasing stablecoins with exact transfers are
 *   supported. Incoming fee-on-transfer behavior is rejected. The factory's
 *   two stablecoins both use 18 decimals for registry raw-unit comparisons.
 * - Nobody has any admin power: no owner, pause, whitelist setter, upgrade,
 *   rescue, forced pull, or alternate-recipient withdrawal exists.
 * Bond cover is accounting of deposited funds and moves no tokens. Own-round
 * misses never spend bonds or create shortfalls. A shortfall exists only after
 * bond exhaustion, so no remaining bond withdrawal needs withholding.
 * Discounted tiers can leave a recipient short; partial claims are intentional.
 * Repayments fund separate recipient top-ups, including after a pot was claimed.
 * Invite codes become public when used and are not protection against sniping.
 */

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IReputationRegistry} from "./interfaces/IReputationRegistry.sol";

/// @title IAgentId
/// @notice Minimal balance read for verified soulbound Agent IDs; no token-ID lookup is needed.
interface IAgentId {
    /// @notice Returns how many soulbound Agent IDs an account currently holds.
    function balanceOf(address account) external view returns (uint256);
}

/// @title Circle
/// @notice One immutable, noncustodially administered rotating savings circle.
/// @dev Amounts are token base units. Rounds overlap through grace; seats pay in order.
/// All outgoing transfers go to msg.sender and all pulls debit only msg.sender.
/// Wallet-keyed reputation assumes Agent IDs are soulbound, so one wallet seat suffices.
/// A shortfall implies bond exhaustion; withdrawals need no shortfall withholding.
/// Configuration is permanent; migration means deploying a new circle.
/// @custom:upgrade-strategy Non-upgradeable. No proxy, no admin, no replaceable dependencies.
contract Circle is ReentrancyGuard {
    using SafeERC20 for IERC20;

    /// @notice Immutable constructor configuration; creator is emitted, not stored.
    struct Config {
        address agentId;
        address registry;
        address token;
        uint128 contribution;
        uint8 memberCount;
        uint32 roundDuration;
        uint32 graceDuration;
        bytes32 inviteHash;
        address creator;
    }

    /// @notice Two-slot seat accounting; slotPlusOne == 0 denotes absence.
    /// @dev shortfallOpen tracks a local unresolved episode, even while its notice is pending.
    struct Seat {
        uint128 bond;
        uint8 slotPlusOne;
        uint8 nextRound;
        bool defaulted;
        bool bondWithdrawn;
        bool shortfallOpen;
        uint8 pendingNotices;
        uint128 owed;
    }

    /// @notice Three-slot historical pot, shortfall, and separately claimable repayment accounting.
    /// @dev shortfall is historical and is not reduced by repayments or top-up claims.
    struct Round {
        uint128 pot;
        uint128 shortfall;
        uint128 topUpFunded;
        uint128 topUpPaid;
        uint16 paidBitmap;
        bool claimed;
    }

    /// @notice UI configuration and schedule snapshot.
    struct State {
        bool started;
        bool finalized;
        uint8 joined;
        uint8 memberCount;
        uint40 startTime;
        uint8 currentRound;
        uint128 contribution;
        uint32 roundDuration;
        uint32 graceDuration;
        address token;
        bool inviteOnly;
    }

    /// @notice UI seat snapshot; isMember disambiguates an absent seat's zeros.
    struct MemberStatus {
        bool isMember;
        uint8 slot;
        uint128 bond;
        uint8 nextRound;
        bool defaulted;
        bool bondWithdrawn;
        bool payoutClaimed;
        uint128 owed;
        bool shortfallOpen;
        uint8 pendingNotices;
    }

    /// @notice UI round accounting and absolute schedule, including historical repayment totals.
    struct RoundInfo {
        uint128 pot;
        uint16 paidBitmap;
        bool claimed;
        uint40 opensAt;
        uint40 deadline;
        uint128 shortfall;
        uint128 topUpFunded;
        uint128 topUpPaid;
    }

    /// @notice Configuration, address, or pot-size bounds are invalid.
    error InvalidParameters();
    /// @notice An invite circle must be joined using its code.
    error InviteRequired();
    /// @notice The code does not match a nonzero invite hash.
    error InvalidInvite();
    /// @notice The circle has started or all seats are occupied.
    error EnrollmentClosed();
    /// @notice The wallet already occupies a seat.
    error SeatTaken();
    /// @notice The joining caller holds no Agent ID.
    error NoAgentId();
    /// @notice The joining wallet has an unresolved registry shortfall.
    error ActiveDefault();
    /// @notice The caller is not a member.
    error NotMember();
    /// @notice A contributing member no longer holds any Agent ID.
    error AgentIdNotHeld();
    /// @notice This seat has paid or been covered for every round.
    error NothingDue();
    /// @notice The circle has not started.
    error NotStarted();
    /// @notice The member has no outstanding shortfall to repay.
    error NothingOwed();
    /// @notice No funded top-up remains for this recipient.
    error NothingToClaim();
    /// @notice The next unpaid round has not opened.
    error RoundNotOpen();
    /// @notice The missed round must be covered before another payment.
    error RoundOverdue();
    /// @notice The missed round's deadline, including grace, has not passed.
    error GraceNotOver();
    /// @notice The caller's payout has already been claimed.
    error AlreadyClaimed();
    /// @notice The pot is neither fully paid nor past its deadline.
    error RoundNotFunded();
    /// @notice The circle cannot yet finalize.
    error NotFinished();
    /// @notice The caller already withdrew their remaining collateral.
    error BondAlreadyWithdrawn();
    /// @notice No collateral remains to withdraw.
    error NothingToWithdraw();
    /// @notice The supplied round or slot is outside the configured membership.
    error InvalidRound();
    /// @notice Allowance must equal the required amount before a pull, then zero.
    error AllowanceNotExact(uint256 required, uint256 actual);
    /// @notice The contract did not receive exactly the pulled amount.
    error InexactTransfer();
    /// @notice The chain timestamp cannot be safely represented with this schedule.
    error TimestampOverflow();
    /// @notice A reputation write lacks its EIP-150 gas allowance and post-call margin.
    /// @param required Minimum gas required before attempting the write.
    /// @param available Gas remaining when the pre-call check was performed.
    error InsufficientGas(uint256 required, uint256 available);

    /// @notice Configuration was fixed; the creator receives no privilege.
    event CircleInitialized(address indexed creator);
    /// @notice A wallet posted its flat bond and took the given seat.
    event Joined(address indexed member, uint8 slot, uint128 bond);
    /// @notice A pre-start member left and received their entire bond.
    event Left(address indexed member, uint128 bond);
    /// @notice The last seat was filled and the fixed schedule began.
    event Started(uint40 startTime);
    /// @notice A member paid one contribution for the indicated round.
    event Contributed(address indexed member, uint8 indexed round, uint128 amount);
    /// @notice A miss was settled by internal bond accounting, possibly for zero.
    event DefaultCovered(address indexed member, uint8 indexed round, uint128 covered);
    /// @notice The caller claimed their pot, including a partial or empty pot.
    event Claimed(address indexed member, uint8 indexed round, uint128 amount);
    /// @notice All payment obligations were settled and clean credit was queued or delivered.
    event Finalized();
    /// @notice The caller withdrew their remaining bond after finalization.
    event BondWithdrawn(address indexed member, uint128 amount);
    /// @notice The member fully repaid their currently outstanding shortfalls.
    event ShortfallRepaid(address indexed member, uint128 amount);
    /// @notice The recipient claimed repayments allocated to their payout round.
    event TopUpClaimed(address indexed member, uint8 indexed round, uint128 amount);
    /// @notice A queued notice succeeded; bit is its mask value (1, 2, 4, or 8).
    event ReputationNoticeDelivered(address indexed member, uint8 bit);

    /// @notice Minimum membership.
    uint8 public constant MIN_MEMBERS = 3;
    /// @notice Maximum membership, bounding aggregate settlement to 144 covers.
    uint8 public constant MAX_MEMBERS = 12;
    /// @notice Shortest round duration.
    uint32 public constant MIN_ROUND_DURATION = 1 days;
    /// @notice Longest round duration.
    uint32 public constant MAX_ROUND_DURATION = 90 days;
    /// @notice Absolute grace-duration ceiling.
    uint32 public constant MAX_GRACE_DURATION = 7 days;
    /// @notice Smallest accepted registry factor in basis points.
    uint16 public constant MIN_BOND_FACTOR_BPS = 1500;
    /// @notice Largest accepted registry factor in basis points.
    uint16 public constant MAX_BOND_FACTOR_BPS = 10000;
    /// @notice Gas ceiling per best-effort reputation write, excluding call overhead.
    uint256 public constant REPUTATION_WRITE_GAS = 150000;
    /// @notice nextDue status: the next obligation can be paid now.
    uint8 public constant CAN_PAY = 0;
    /// @notice nextDue status: the circle or the next round has not started.
    uint8 public constant NOT_OPEN_YET = 1;
    /// @notice nextDue status: the next obligation must first be covered.
    uint8 public constant OVERDUE_NEEDS_COVER = 2;
    /// @notice nextDue status: this member has no remaining payment obligations.
    uint8 public constant ALL_SETTLED = 3;
    /// @notice Pending bit 0: first default in this circle.
    uint8 private constant _DEFAULT = 1;
    /// @notice Pending bit 1: unresolved shortfall episode opened.
    uint8 private constant _SHORTFALL_OPEN = 2;
    /// @notice Pending bit 2: outstanding shortfall fully repaid.
    uint8 private constant _SHORTFALL_RESOLVED = 4;
    /// @notice Pending bit 3: clean circle completed.
    uint8 private constant _COMPLETION = 8;

    /// @notice Immutable soulbound identity contract, used only for balance reads.
    IAgentId public immutable agentId;
    /// @notice Immutable wallet-keyed reputation dependency; writes cannot veto settlement.
    IReputationRegistry public immutable registry;
    /// @notice Immutable contribution and collateral token.
    IERC20 public immutable token;
    /// @notice Per-member, per-round contribution in token base units.
    uint128 public immutable contribution;
    /// @notice Number of seats and rounds.
    uint8 public immutable memberCount;
    /// @notice Fixed interval between round openings.
    uint32 public immutable roundDuration;
    /// @notice Additional payment window after each round's scheduled end.
    uint32 public immutable graceDuration;
    /// @notice Code hash; zero identifies an open circle.
    bytes32 public immutable inviteHash;
    /// @notice Whether the last seat has been taken.
    bool public started;
    /// @notice Whether all obligations are settled and completion notices have been queued.
    bool public finalized;
    /// @notice Schedule origin, fixed when the final seat is taken.
    uint40 public startTime;

    /// @notice Join-ordered seats, bounded by memberCount <= 12.
    address[] private _members;
    /// @notice Wallet-keyed seat accounting; soulbound identities need no token-ID mapping.
    mapping(address => Seat) private _seats;
    /// @notice Round accounting, indexed only within memberCount.
    mapping(uint256 => Round) private _rounds;
    /// @notice Unrepaid amounts allocated to each member's missed non-own rounds.
    mapping(address => mapping(uint256 => uint128)) private _memberShortfall;

    /// @notice Fixes all configuration and validates membership, timing, and pot bounds.
    /// @dev No registration occurs here: the factory registers the completed deployment.
    constructor(Config memory config) {
        if (config.agentId == address(0) || config.registry == address(0) || config.token == address(0)
            || config.agentId.code.length == 0 || config.registry.code.length == 0 || config.token.code.length == 0
            || config.memberCount < MIN_MEMBERS || config.memberCount > MAX_MEMBERS
            || config.roundDuration < MIN_ROUND_DURATION || config.roundDuration > MAX_ROUND_DURATION
            || config.graceDuration > config.roundDuration || config.graceDuration > MAX_GRACE_DURATION
            || config.contribution == 0 || uint256(config.contribution) * config.memberCount > type(uint128).max) {
            revert InvalidParameters();
        }
        agentId = IAgentId(config.agentId);
        registry = IReputationRegistry(config.registry);
        token = IERC20(config.token);
        contribution = config.contribution;
        memberCount = config.memberCount;
        roundDuration = config.roundDuration;
        graceDuration = config.graceDuration;
        inviteHash = config.inviteHash;
        emit CircleInitialized(config.creator);
    }

    /// @notice Takes an open-circle seat, pulling exactly the current required bond.
    function join() external nonReentrant {
        if (inviteHash != bytes32(0)) revert InviteRequired();
        _join();
    }

    /// @notice Takes an invite-circle seat using a matching bytes32 preimage.
    function joinWithCode(bytes32 code) external nonReentrant {
        if (inviteHash == bytes32(0) || keccak256(abi.encodePacked(code)) != inviteHash) revert InvalidInvite();
        _join();
    }

    /// @notice Refunds the caller's entire pre-start bond, preserving remaining members' join order.
    /// @dev Shifts each later member one seat left; work is bounded by 12 members.
    function leave() external nonReentrant {
        if (started) revert EnrollmentClosed();
        Seat storage seat = _member(msg.sender);
        uint128 amount = seat.bond;
        uint256 slot = seat.slotPlusOne - 1;
        uint256 last = _members.length - 1;
        for (uint256 i = slot; i < last; ++i) {
            address moved = _members[i + 1];
            _members[i] = moved;
            --_seats[moved].slotPlusOne;
        }
        _members.pop();
        delete _seats[msg.sender];
        emit Left(msg.sender, amount);
        token.safeTransfer(msg.sender, amount);
    }

    /// @notice Pays the caller's next obligation, in order, through its grace deadline.
    /// @dev The caller must still hold a soulbound Agent ID. Only payment by the scheduled
    /// round end earns best-effort on-time credit; grace-period payments earn none.
    function contribute() external nonReentrant {
        Seat storage seat = _member(msg.sender);
        if (agentId.balanceOf(msg.sender) == 0) revert AgentIdNotHeld();
        uint8 r = seat.nextRound;
        if (r >= memberCount) revert NothingDue();
        if (!started) revert NotStarted();
        if (block.timestamp < _opensAt(r)) revert RoundNotOpen();
        if (block.timestamp > _deadline(r)) revert RoundOverdue();
        Round storage round = _rounds[r];
        round.paidBitmap |= uint16(1) << (seat.slotPlusOne - 1);
        round.pot += contribution;
        ++seat.nextRound;
        emit Contributed(msg.sender, r, contribution);
        _pull(contribution);
        if (block.timestamp <= uint256(startTime) + (uint256(r) + 1) * roundDuration) {
            try registry.recordOnTime{gas: REPUTATION_WRITE_GAS}(msg.sender) {} catch {}
        }
    }

    /// @notice Settles one member's next overdue obligation without transferring tokens.
    function coverDefault(address member) external nonReentrant {
        Seat storage seat = _member(member);
        uint8 r = seat.nextRound;
        if (r >= memberCount) revert NothingDue();
        if (!started) revert NotStarted();
        if (block.timestamp <= _deadline(r)) revert GraceNotOver();
        _cover(member, r);
    }

    /// @notice Retries a member's pending reputation notices in order without moving tokens.
    /// @dev Anyone may supply the gas; membership and per-attempt gas checks cannot be bypassed.
    function syncReputation(address member) external nonReentrant {
        _member(member);
        _requireReputationGas();
        _notify(member);
    }

    /// @notice Repays all of the caller's current shortfalls with an exact-allowance pull.
    /// @dev No Agent ID, finalization, or deadline is required. Work is bounded by 12 rounds.
    /// Repayments allocate separate recipient top-ups; they do not change historical pots.
    function repayShortfall() external nonReentrant {
        Seat storage seat = _member(msg.sender);
        if (!started) revert NotStarted();
        uint128 amount = seat.owed;
        if (amount == 0) revert NothingOwed();
        seat.owed = 0;
        for (uint256 r; r < memberCount; ++r) {
            uint128 topUp = _memberShortfall[msg.sender][r];
            if (topUp != 0) {
                _memberShortfall[msg.sender][r] = 0;
                _rounds[r].topUpFunded += topUp;
            }
        }
        if (seat.shortfallOpen) {
            seat.shortfallOpen = false;
            seat.pendingNotices |= _SHORTFALL_RESOLVED;
        }
        emit ShortfallRepaid(msg.sender, amount);
        _pull(amount);
        _requireReputationGas();
        _notify(msg.sender);
    }

    /// @notice Claims only funded, unclaimed repayments for the caller's assigned round.
    /// @dev Independent of identity, the original payout claim, and finalization.
    function claimTopUp() external nonReentrant {
        Seat storage seat = _member(msg.sender);
        uint8 r = seat.slotPlusOne - 1;
        Round storage round = _rounds[r];
        uint128 amount = round.topUpFunded - round.topUpPaid;
        if (amount == 0) revert NothingToClaim();
        round.topUpPaid += amount;
        emit TopUpClaimed(msg.sender, r, amount);
        token.safeTransfer(msg.sender, amount);
    }

    /// @notice Claims only the caller's assigned pot once fully paid or past deadline.
    /// @dev Overdue pots may be partial. A zero pot is still irrevocably claimed.
    function claimPayout() external nonReentrant {
        Seat storage seat = _member(msg.sender);
        if (!started) revert NotStarted();
        uint8 r = seat.slotPlusOne - 1;
        Round storage round = _rounds[r];
        if (round.claimed) revert AlreadyClaimed();
        if (block.timestamp > _deadline(r)) {
            _settleThrough(r);
        } else if (round.paidBitmap != (uint16(1) << memberCount) - 1) {
            revert RoundNotFunded();
        }
        uint128 amount = round.pot;
        round.claimed = true;
        emit Claimed(msg.sender, r, amount);
        if (amount != 0) token.safeTransfer(msg.sender, amount);
    }

    /// @notice Attempts finalization; returns without effect until eligible or if already finalized.
    function finalize() external nonReentrant {
        _tryFinalize();
    }

    /// @notice Withdraws only the caller's remaining bond, independent of identity and other claims.
    /// @dev Defaulters also recover any unconsumed remainder. Shortfalls arise only after
    /// bond exhaustion, so no bond withdrawal needs to be withheld against a shortfall.
    function withdrawBond() external nonReentrant {
        Seat storage seat = _member(msg.sender);
        _tryFinalize();
        if (!finalized) revert NotFinished();
        if (seat.bondWithdrawn) revert BondAlreadyWithdrawn();
        uint128 amount = seat.bond;
        if (amount == 0) revert NothingToWithdraw();
        seat.bond = 0;
        seat.bondWithdrawn = true;
        emit BondWithdrawn(msg.sender, amount);
        token.safeTransfer(msg.sender, amount);
    }

    /// @notice Returns current configuration and schedule progress, capped at N rounds.
    function state() external view returns (State memory result) {
        uint256 current = started ? (block.timestamp - startTime) / roundDuration : 0;
        if (current > memberCount) current = memberCount;
        result = State(started, finalized, uint8(_members.length), memberCount, startTime,
            uint8(current), contribution, roundDuration, graceDuration, address(token), inviteHash != bytes32(0));
    }

    /// @notice Returns remaining members in join order, which determines payout order.
    /// @dev Leaving preserves relative order before start; order is fixed after start.
    function getMembers() external view returns (address[] memory) {
        return _members;
    }

    /// @notice Returns a seat snapshot, or an all-zero struct for a nonmember.
    function memberStatus(address member) external view returns (MemberStatus memory result) {
        Seat storage seat = _seats[member];
        if (seat.slotPlusOne == 0) return result;
        uint8 slot = seat.slotPlusOne - 1;
        result = MemberStatus(true, slot, seat.bond, seat.nextRound, seat.defaulted,
            seat.bondWithdrawn, _rounds[slot].claimed, seat.owed, seat.shortfallOpen, seat.pendingNotices);
    }

    /// @notice Returns funded, unclaimed top-ups for a member's assigned payout round.
    function topUpDue(address member) external view returns (uint256) {
        Seat storage seat = _member(member);
        Round storage round = _rounds[seat.slotPlusOne - 1];
        return round.topUpFunded - round.topUpPaid;
    }

    /// @notice Returns a member's next obligation and one of the documented status constants.
    /// @dev due means payable now by time; identity/allowance gates still apply. Before
    /// start, timestamps are zero and status is NOT_OPEN_YET; all-settled round is N.
    function nextDue(address member) external view returns (bool due, uint8 round, uint40 opensAt, uint40 deadline, uint8 status) {
        Seat storage seat = _member(member);
        round = seat.nextRound;
        if (round == memberCount) return (false, round, 0, 0, ALL_SETTLED);
        if (!started) return (false, round, 0, 0, NOT_OPEN_YET);
        opensAt = _opensAt(round);
        deadline = _deadline(round);
        if (block.timestamp < opensAt) status = NOT_OPEN_YET;
        else if (block.timestamp > deadline) status = OVERDUE_NEEDS_COVER;
        else { status = CAN_PAY; due = true; }
    }

    /// @notice Returns pot, historical shortfall, repayment totals, and schedule; timestamps are zero before start.
    function roundInfo(uint256 r) external view returns (RoundInfo memory result) {
        if (r >= memberCount) revert InvalidRound();
        Round storage round = _rounds[r];
        result = RoundInfo(round.pot, round.paidBitmap, round.claimed,
            started ? _opensAt(r) : 0, started ? _deadline(r) : 0,
            round.shortfall, round.topUpFunded, round.topUpPaid);
    }

    /// @notice Quotes ceil(c * (N-1) * clamped wallet factor / 10000) in token base units.
    /// @dev Quotes may change before joining; the exact allowance check protects stale quotes.
    function requiredBond(address member) public view returns (uint256) {
        uint256 factor = registry.bondFactorBps(member, contribution);
        if (factor < MIN_BOND_FACTOR_BPS) factor = MIN_BOND_FACTOR_BPS;
        if (factor > MAX_BOND_FACTOR_BPS) factor = MAX_BOND_FACTOR_BPS;
        return (uint256(contribution) * (memberCount - 1) * factor + 9999) / 10000;
    }

    /// @notice Returns the same flat bond for every valid payout slot.
    /// @dev Flat collateral covers misses before AND after the member's turn, closing
    /// the pre-turn default gap described in docs/prompt-1-reconciliation.md.
    function bondForSlot(uint256 slot, address member) external view returns (uint256) {
        if (slot >= memberCount) revert InvalidRound();
        return requiredBond(member);
    }

    /// @notice Checks soulbound identity, wallet uniqueness, and active defaults, then pulls the exact bond.
    /// @dev Registry reads are hard dependencies for joins only. Only this wallet's seat is written.
    function _join() private {
        if (started || _members.length == memberCount) revert EnrollmentClosed();
        if (_seats[msg.sender].slotPlusOne != 0) revert SeatTaken();
        if (agentId.balanceOf(msg.sender) == 0) revert NoAgentId();
        if (registry.hasActiveDefault(msg.sender)) revert ActiveDefault();
        uint128 bond = uint128(requiredBond(msg.sender));
        uint8 slot = uint8(_members.length);
        _members.push(msg.sender);
        _seats[msg.sender] = Seat(bond, slot + 1, 0, false, false, false, 0, 0);
        emit Joined(msg.sender, slot, bond);
        if (_members.length == memberCount) {
            uint256 horizon = uint256(memberCount) * roundDuration + graceDuration;
            if (block.timestamp > type(uint40).max - horizon) revert TimestampOverflow();
            started = true;
            startTime = uint40(block.timestamp);
            emit Started(startTime);
        }
        _pull(bond);
    }

    /// @notice Returns a storage seat, rejecting nonmembers without external calls.
    function _member(address member) private view returns (Seat storage seat) {
        seat = _seats[member];
        if (seat.slotPlusOne == 0) revert NotMember();
    }

    /// @notice Returns a valid round's absolute opening timestamp after start.
    function _opensAt(uint256 r) private view returns (uint40) {
        return uint40(uint256(startTime) + r * roundDuration);
    }

    /// @notice Returns the inclusive payment deadline, including grace, after start.
    function _deadline(uint256 r) private view returns (uint40) {
        return uint40(uint256(startTime) + (r + 1) * roundDuration + graceDuration);
    }

    /// @notice Settles the member's next missed round; caller has checked its deadline.
    /// @dev Own-round misses never consume bonds or create debt. All local effects precede
    /// gas-guarded, retryable notifications. If debt recurs before a queued resolution
    /// succeeds, cancel that resolution and retain the existing registry-open episode;
    /// otherwise reopen normally. This prevents ordered-bit coalescing from losing debt.
    function _cover(address member, uint8 r) private {
        Seat storage seat = _seats[member];
        uint128 covered;
        if (seat.slotPlusOne - 1 != r) {
            covered = seat.bond < contribution ? seat.bond : contribution;
            seat.bond -= covered;
            Round storage round = _rounds[r];
            round.pot += covered;
            if (covered < contribution) {
                uint128 shortfall = contribution - covered;
                seat.owed += shortfall;
                _memberShortfall[member][r] = shortfall;
                round.shortfall += shortfall;
                if (!seat.shortfallOpen) {
                    seat.shortfallOpen = true;
                    if ((seat.pendingNotices & _SHORTFALL_RESOLVED) != 0) {
                        seat.pendingNotices &= ~_SHORTFALL_RESOLVED;
                    } else {
                        seat.pendingNotices |= _SHORTFALL_OPEN;
                    }
                }
            }
        }
        ++seat.nextRound;
        if (!seat.defaulted) {
            seat.defaulted = true;
            seat.pendingNotices |= _DEFAULT;
        }
        emit DefaultCovered(member, r, covered);
        if (seat.pendingNotices != 0) {
            _requireReputationGas();
            _notify(member);
        }
    }

    /// @notice Covers every unsettled obligation through r after deadline(r) has passed.
    /// @dev Called only on overdue paths. At most N*N <= 144 total iterations per call.
    function _settleThrough(uint8 r) private {
        uint256 length = _members.length;
        for (uint256 i; i < length; ++i) {
            address member = _members[i];
            Seat storage seat = _seats[member];
            while (seat.nextRound <= r) _cover(member, seat.nextRound);
        }
    }

    /// @notice Finalizes once all obligations are settled or the final deadline has passed.
    /// @dev Completion is queued once per clean member. Each member with pending notices
    /// gets a fresh gas guard, as does every individual delivery attempt. Failures stay retryable.
    function _tryFinalize() private {
        if (finalized || !started) return;
        if (block.timestamp > _deadline(memberCount - 1)) {
            _settleThrough(memberCount - 1);
        } else {
            for (uint256 i; i < _members.length; ++i) {
                if (_seats[_members[i]].nextRound != memberCount) return;
            }
        }
        finalized = true;
        for (uint256 i; i < _members.length; ++i) {
            address member = _members[i];
            Seat storage seat = _seats[member];
            if (!seat.defaulted) seat.pendingNotices |= _COMPLETION;
            if (seat.pendingNotices != 0) {
                _requireReputationGas();
                _notify(member);
            }
        }
        emit Finalized();
    }

    /// @notice Requires a full gas-capped call allowance plus EIP-150 and post-call margins.
    function _requireReputationGas() private view {
        uint256 required = REPUTATION_WRITE_GAS * 64 / 63 + 30000;
        uint256 available = gasleft();
        if (available < required) revert InsufficientGas(required, available);
    }

    /// @notice Delivers pending DEFAULT, OPEN, RESOLVED, and COMPLETION masks in order.
    /// @dev Clears only successful calls, stops on the first failure, and checks gas before
    /// each attempt. All callers hold the reentrancy lock and have validated the seat.
    function _notify(address member) private {
        Seat storage seat = _seats[member];
        if ((seat.pendingNotices & _DEFAULT) != 0) {
            _requireReputationGas();
            try registry.recordDefault{gas: REPUTATION_WRITE_GAS}(member) {
                seat.pendingNotices &= ~_DEFAULT;
                emit ReputationNoticeDelivered(member, _DEFAULT);
            } catch { return; }
        }
        if ((seat.pendingNotices & _SHORTFALL_OPEN) != 0) {
            _requireReputationGas();
            try registry.recordShortfallOpened{gas: REPUTATION_WRITE_GAS}(member) {
                seat.pendingNotices &= ~_SHORTFALL_OPEN;
                emit ReputationNoticeDelivered(member, _SHORTFALL_OPEN);
            } catch { return; }
        }
        if ((seat.pendingNotices & _SHORTFALL_RESOLVED) != 0) {
            _requireReputationGas();
            try registry.recordShortfallResolved{gas: REPUTATION_WRITE_GAS}(member) {
                seat.pendingNotices &= ~_SHORTFALL_RESOLVED;
                emit ReputationNoticeDelivered(member, _SHORTFALL_RESOLVED);
            } catch { return; }
        }
        if ((seat.pendingNotices & _COMPLETION) != 0) {
            _requireReputationGas();
            try registry.recordCompletion{gas: REPUTATION_WRITE_GAS}(member, contribution, memberCount) {
                seat.pendingNotices &= ~_COMPLETION;
                emit ReputationNoticeDelivered(member, _COMPLETION);
            } catch { return; }
        }
    }

    /// @notice Pulls only from msg.sender, requiring exact allowance, exact receipt, then zero allowance.
    function _pull(uint256 amount) private {
        uint256 actual = token.allowance(msg.sender, address(this));
        if (actual != amount) revert AllowanceNotExact(amount, actual);
        uint256 beforeBalance = token.balanceOf(address(this));
        token.safeTransferFrom(msg.sender, address(this), amount);
        uint256 afterBalance = token.balanceOf(address(this));
        if (afterBalance < beforeBalance || afterBalance - beforeBalance != amount) revert InexactTransfer();
        actual = token.allowance(msg.sender, address(this));
        if (actual != 0) revert AllowanceNotExact(0, actual);
    }
}
