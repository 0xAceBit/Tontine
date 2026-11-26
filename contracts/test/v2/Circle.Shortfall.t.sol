// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {StubBase} from "./helpers/StubBase.sol";
import {Circle} from "../../Circle.sol";

/// Shortfall, repayShortfall and claimTopUp accounting at a discounted (50%) bond, with a scripted registry.
/// N=3 / C=100: bond = 100, so a skip-all member covers exactly one foreign round and owes the other.
/// Plain numbers in comments are whole tokens (the code uses 1e18 units).
contract CircleShortfallTest is StubBase {
    Circle internal ci;

    function setUp() public override {
        super.setUp();
        stub.setFactor(5000);
        ci = _direct(3);
        _joinN(ci, 3);
        assertEq(ci.memberStatus(u[1]).bond, C);
    }

    /// Everyone not in `skipMask` pays every round (as time passes), nobody claims.
    function _playOthers(Circle c, uint256 n, uint256 skipMask) internal {
        for (uint256 r; r < n; ++r) {
            if (uint256(c.startTime()) + r * D > block.timestamp) vm.warp(uint256(c.startTime()) + r * D);
            for (uint256 i; i < n; ++i) {
                if ((skipMask >> i) & 1 == 0) _pay(c, i);
            }
        }
    }

    function _claimBy(Circle c, uint256 i) internal {
        vm.prank(u[i]);
        c.claimPayout();
    }

    function _coverAll(Circle c, uint256 i, uint256 times) internal {
        for (uint256 k; k < times; ++k) c.coverDefault(u[i]);
    }

    // ---------- own-round miss and bond-covered misses never create a shortfall ----------

    function test_OwnRoundMiss_NeverSpendsBondNorCreatesShortfall() public {
        _playOthers(ci, 3, 1 << 1); // u1 skips all
        vm.warp(_dl(ci, 2) + 1);
        // slot 1's own round is round 1
        ci.coverDefault(u[1]); // round 0: foreign, covered from bond
        assertEq(ci.memberStatus(u[1]).bond, 0);
        vm.expectEmit(true, true, false, true, address(ci));
        emit Circle.DefaultCovered(u[1], 1, 0);
        ci.coverDefault(u[1]); // own round: free
        Circle.MemberStatus memory s = ci.memberStatus(u[1]);
        assertEq(s.owed, 0);
        assertFalse(s.shortfallOpen);
        assertEq(ci.roundInfo(1).shortfall, 0);
    }

    function test_BondCoversExactlyOneForeignRound_ThenShortfallAppears() public {
        _playOthers(ci, 3, 1 << 1);
        vm.warp(_dl(ci, 2) + 1);
        ci.coverDefault(u[1]); // r0: bond 100 covers C exactly: no shortfall
        assertFalse(ci.memberStatus(u[1]).shortfallOpen);
        assertEq(stub.openCalls(), 0);
        ci.coverDefault(u[1]); // r1 own
        vm.expectEmit(true, true, false, true, address(ci));
        emit Circle.DefaultCovered(u[1], 2, 0); // r2: nothing left to cover with
        ci.coverDefault(u[1]);
        Circle.MemberStatus memory s = ci.memberStatus(u[1]);
        assertEq(s.owed, C);
        assertTrue(s.shortfallOpen);
        assertEq(ci.roundInfo(2).shortfall, C);
        assertEq(ci.roundInfo(2).pot, 2 * C, "recipient's pot is short by the unpaid share");
        assertEq(stub.defaultCalls(), 1);
        assertEq(stub.openCalls(), 1);
        assertEq(stub.activeCount(u[1]), 1);
    }

    function test_PartialCover_BondRemainderCoversPartThenShortfallIsTheDifference() public {
        // bond 150 at N=4 (50%): foreign round 1 covers 100, round 2 covers 50 and owes 50, round 3 owes 100
        Circle c = _direct(4);
        _joinN(c, 4);
        assertEq(c.memberStatus(u[1]).bond, 150e18);
        _playOthers(c, 4, 1 << 1);
        vm.warp(_dl(c, 3) + 1);
        // u1 slot 1 -> foreign rounds 0, 2, 3
        c.coverDefault(u[1]);
        assertEq(c.memberStatus(u[1]).bond, 50e18);
        c.coverDefault(u[1]); // own round 1
        vm.expectEmit(true, true, false, true, address(c));
        emit Circle.DefaultCovered(u[1], 2, 50e18);
        c.coverDefault(u[1]);
        assertEq(c.memberStatus(u[1]).bond, 0);
        assertEq(c.memberStatus(u[1]).owed, 50e18);
        c.coverDefault(u[1]);
        assertEq(c.memberStatus(u[1]).owed, 150e18);
        assertEq(c.roundInfo(2).shortfall, 50e18);
        assertEq(c.roundInfo(3).shortfall, 100e18);
    }

    // ---------- repayShortfall ----------

    function _openShortfall() internal {
        _playOthers(ci, 3, 1 << 1);
        vm.warp(_dl(ci, 2) + 1);
        _coverAll(ci, 1, 3);
        assertEq(ci.memberStatus(u[1]).owed, C);
    }

    function test_Repay_PullsExactlyOwedFundsRecipientTopUpAndEmits() public {
        _openShortfall();
        uint256 before = tok.balanceOf(u[1]);
        vm.startPrank(u[1]);
        tok.approve(address(ci), C);
        vm.expectEmit(true, false, false, true, address(ci));
        emit Circle.ShortfallRepaid(u[1], uint128(C));
        ci.repayShortfall();
        vm.stopPrank();
        assertEq(before - tok.balanceOf(u[1]), C);
        assertEq(tok.allowance(u[1], address(ci)), 0);
        Circle.MemberStatus memory s = ci.memberStatus(u[1]);
        assertEq(s.owed, 0);
        assertFalse(s.shortfallOpen);
        assertEq(ci.roundInfo(2).topUpFunded, C);
        assertEq(ci.roundInfo(2).pot, 2 * C, "historic pot is not rewritten by repayment");
        assertEq(ci.roundInfo(2).shortfall, C, "historic shortfall is not reduced by repayment");
        assertEq(ci.topUpDue(u[2]), C);
        assertEq(stub.resolvedCalls(), 1);
        assertEq(stub.activeCount(u[1]), 0);
    }

    function test_Repay_AllowanceMustBeExact() public {
        _openShortfall();
        uint256[3] memory wrong = [C + 1, C - 1, 0];
        for (uint256 i; i < wrong.length; ++i) {
            vm.startPrank(u[1]);
            tok.approve(address(ci), wrong[i]);
            vm.expectRevert(abi.encodeWithSelector(Circle.AllowanceNotExact.selector, C, wrong[i]));
            ci.repayShortfall();
            vm.stopPrank();
        }
        assertEq(ci.memberStatus(u[1]).owed, C, "failed repayments change nothing");
        assertEq(stub.resolvedCalls(), 0);
    }

    function test_Repay_NothingOwedAndNonMemberAndNotStarted() public {
        vm.prank(u[0]);
        vm.expectRevert(Circle.NothingOwed.selector);
        ci.repayShortfall();
        vm.prank(u[5]);
        vm.expectRevert(Circle.NotMember.selector);
        ci.repayShortfall();
        Circle fresh = _direct(3);
        _joinN(fresh, 1);
        vm.prank(u[0]);
        vm.expectRevert(Circle.NotStarted.selector);
        fresh.repayShortfall();
        _openShortfall();
        _repay(ci, 1);
        vm.prank(u[1]);
        vm.expectRevert(Circle.NothingOwed.selector);
        ci.repayShortfall(); // cannot repay twice
    }

    function test_Repay_WorksAfterFinalization() public {
        _openShortfall();
        ci.finalize();
        assertTrue(ci.finalized());
        _repay(ci, 1);
        assertEq(ci.memberStatus(u[1]).owed, 0);
    }

    // ---------- claimTopUp ----------

    function test_ClaimTopUp_PaysExactlyFundedMinusPaidOnceOnly() public {
        _openShortfall();
        vm.prank(u[2]);
        vm.expectRevert(Circle.NothingToClaim.selector);
        ci.claimTopUp(); // nothing funded yet
        _repay(ci, 1);
        uint256 before = tok.balanceOf(u[2]);
        vm.expectEmit(true, true, false, true, address(ci));
        emit Circle.TopUpClaimed(u[2], 2, uint128(C));
        vm.prank(u[2]);
        ci.claimTopUp();
        assertEq(tok.balanceOf(u[2]) - before, C);
        assertEq(ci.roundInfo(2).topUpPaid, C);
        assertEq(ci.topUpDue(u[2]), 0);
        vm.prank(u[2]);
        vm.expectRevert(Circle.NothingToClaim.selector);
        ci.claimTopUp(); // no double claim
    }

    function test_ClaimTopUp_OnlyTheRoundsRecipientCanCollect() public {
        _openShortfall();
        _repay(ci, 1);
        vm.prank(u[0]); // slot 0 is not the round-2 recipient
        vm.expectRevert(Circle.NothingToClaim.selector);
        ci.claimTopUp();
        vm.prank(u[1]);
        vm.expectRevert(Circle.NothingToClaim.selector);
        ci.claimTopUp();
        vm.prank(u[5]);
        vm.expectRevert(Circle.NotMember.selector);
        ci.claimTopUp();
        assertEq(ci.topUpDue(u[2]), C);
    }

    function test_ClaimTopUp_IndependentOfPayoutClaimOrder() public {
        _openShortfall();
        // recipient claims the (short) pot first, repay later, then the top-up
        _claimBy(ci, 2);
        assertEq(ci.roundInfo(2).pot, 2 * C);
        _repay(ci, 1);
        vm.prank(u[2]);
        ci.claimTopUp();
        // and the reverse order on a second circle
        Circle b = _direct(3);
        _joinN(b, 3);
        _playOthers(b, 3, 1 << 1);
        vm.warp(_dl(b, 2) + 1);
        _coverAll(b, 1, 3);
        _repay(b, 1);
        vm.prank(u[2]);
        b.claimTopUp();
        _claimBy(b, 2);
        assertEq(tok.balanceOf(address(b)), b.memberStatus(u[0]).bond + b.memberStatus(u[1]).bond + b.memberStatus(u[2]).bond + _unclaimed(b));
    }

    function _unclaimed(Circle c) internal view returns (uint256 total) {
        for (uint256 r; r < c.memberCount(); ++r) {
            Circle.RoundInfo memory ri = c.roundInfo(r);
            if (!ri.claimed) total += ri.pot;
            total += ri.topUpFunded - ri.topUpPaid;
        }
    }

    function test_Repay_SplitsAcrossRoundsAndTwoDebtorsFundTheSameRound() public {
        // N=4, bond 150. u1 and u2 skip everything.
        Circle c = _direct(4);
        _joinN(c, 4);
        _playOthers(c, 4, (1 << 1) | (1 << 2));
        vm.warp(_dl(c, 3) + 1);
        _coverAll(c, 1, 4);
        _coverAll(c, 2, 4);
        // u1 foreign: r0 (cov 100), r2 (cov 50, owe 50), r3 (owe 100) => owed 150
        // u2 foreign: r0 (cov 100), r1 (cov 50, owe 50), r3 (owe 100) => owed 150
        assertEq(c.memberStatus(u[1]).owed, 150e18);
        assertEq(c.memberStatus(u[2]).owed, 150e18);
        assertEq(c.roundInfo(3).shortfall, 200e18);
        _repay(c, 1);
        assertEq(c.roundInfo(2).topUpFunded, 50e18);
        assertEq(c.roundInfo(3).topUpFunded, 100e18);
        assertEq(c.topUpDue(u[3]), 100e18);
        vm.prank(u[3]);
        c.claimTopUp(); // exactly 100 so far
        assertEq(c.roundInfo(3).topUpPaid, 100e18);
        _repay(c, 2);
        assertEq(c.roundInfo(3).topUpFunded, 200e18);
        assertEq(c.topUpDue(u[3]), 100e18, "second debtor's share is funded minus what was already paid");
        uint256 before = tok.balanceOf(u[3]);
        vm.prank(u[3]);
        c.claimTopUp();
        assertEq(tok.balanceOf(u[3]) - before, 100e18);
        // u1 is itself the round-1 recipient of u2's 50
        assertEq(c.topUpDue(u[1]), 50e18);
        vm.prank(u[1]);
        c.claimTopUp();
        assertEq(c.topUpDue(u[1]), 0);
        // recipients of round 2 collect u1's 50; round 0 recipient has nothing
        vm.prank(u[2]);
        c.claimTopUp();
        vm.prank(u[0]);
        vm.expectRevert(Circle.NothingToClaim.selector);
        c.claimTopUp();
        assertEq(_unclaimed(c) - _potsOnly(c), 0, "every funded top-up has been collected");
    }

    function _potsOnly(Circle c) internal view returns (uint256 total) {
        for (uint256 r; r < c.memberCount(); ++r) {
            Circle.RoundInfo memory ri = c.roundInfo(r);
            if (!ri.claimed) total += ri.pot;
        }
    }

    // ---------- open / repay / re-default cycles keep the counter right ----------

    function test_Cycle_OpenRepayRedefaultRepay_CounterNeverUnderflowsOrDoubleCounts() public {
        Circle c = _direct(4); // u1 foreign rounds: 0 (covered), 2 (owes 50), 3 (owes 100)
        _joinN(c, 4);
        _playOthers(c, 4, 1 << 1);
        vm.warp(_dl(c, 3) + 1);
        c.coverDefault(u[1]); // r0 covered
        c.coverDefault(u[1]); // r1 own
        assertEq(stub.activeCount(u[1]), 0);
        c.coverDefault(u[1]); // r2: opens
        assertEq(stub.activeCount(u[1]), 1);
        assertEq(stub.openCalls(), 1);
        _repay(c, 1);
        assertEq(stub.activeCount(u[1]), 0);
        assertEq(stub.resolvedCalls(), 1);
        c.coverDefault(u[1]); // r3: re-default after repayment re-opens
        assertEq(stub.activeCount(u[1]), 1);
        assertEq(stub.openCalls(), 2);
        assertTrue(c.memberStatus(u[1]).shortfallOpen);
        _repay(c, 1);
        assertEq(stub.activeCount(u[1]), 0);
        assertEq(stub.resolvedCalls(), 2);
        assertEq(stub.defaultCalls(), 1, "lifetime default is recorded once per circle");
        assertFalse(c.memberStatus(u[1]).shortfallOpen);
        assertEq(c.memberStatus(u[1]).pendingNotices, 0);
    }

    function test_Cycle_TwoShortfallsInOneCircleCountOnce() public {
        Circle c = _direct(4);
        _joinN(c, 4);
        _playOthers(c, 4, 1 << 1);
        vm.warp(_dl(c, 3) + 1);
        _coverAll(c, 1, 4); // r2 and r3 both leave debts, no repayment in between
        assertEq(stub.openCalls(), 1, "one open episode per circle regardless of how many rounds owe");
        assertEq(stub.activeCount(u[1]), 1);
        assertEq(c.memberStatus(u[1]).owed, 150e18);
        _repay(c, 1); // one repayment clears all rounds and the single episode
        assertEq(stub.resolvedCalls(), 1);
        assertEq(stub.activeCount(u[1]), 0);
        assertEq(c.roundInfo(2).topUpFunded, 50e18);
        assertEq(c.roundInfo(3).topUpFunded, 100e18);
    }

    function test_Cycle_SeveralCirclesEachContributeOneToTheCounter() public {
        Circle b = _direct(3);
        _joinN(b, 3);
        for (uint256 r; r < 3; ++r) {
            vm.warp(uint256(ci.startTime()) + r * D);
            _pay(ci, 0);
            _pay(ci, 2);
            _pay(b, 0);
            _pay(b, 2);
        }
        vm.warp(_dl(ci, 2) + 1);
        _coverAll(ci, 1, 3);
        _coverAll(b, 1, 3);
        assertEq(stub.activeCount(u[1]), 2);
        _repay(ci, 1);
        assertEq(stub.activeCount(u[1]), 1);
        assertTrue(stub.hasActiveDefault(u[1]));
        _repay(b, 1);
        assertEq(stub.activeCount(u[1]), 0);
        assertFalse(stub.hasActiveDefault(u[1]));
    }

    // ---------- an empty pot ----------

    function test_ZeroPotClaimIsIrrevocableAndLaterTopUpsStillArrive() public {
        // nobody ever pays at a 50% bond: bonds (C each) cover one foreign round each, so the LAST round's pot is 0
        vm.warp(_dl(ci, 2) + 1);
        uint256 before = tok.balanceOf(u[2]);
        vm.expectEmit(true, true, false, true, address(ci));
        emit Circle.Claimed(u[2], 2, 0);
        _claimBy(ci, 2);
        assertEq(tok.balanceOf(u[2]), before, "an empty pot transfers nothing");
        assertTrue(ci.memberStatus(u[2]).payoutClaimed);
        vm.prank(u[2]);
        vm.expectRevert(Circle.AlreadyClaimed.selector);
        ci.claimPayout();
        assertEq(ci.roundInfo(2).pot, 0);
        assertEq(ci.roundInfo(2).shortfall, 2 * C);
        // the two debtors of that round repay: the recipient still collects exactly their repayments
        _repay(ci, 0);
        _repay(ci, 1);
        assertEq(ci.topUpDue(u[2]), 2 * C);
        vm.prank(u[2]);
        ci.claimTopUp();
        assertEq(tok.balanceOf(u[2]) - before, 2 * C);
    }

    // ---------- settlement through claim / finalize also creates shortfalls ----------

    function test_ClaimPayoutOfLastRoundSettlesAndCreatesShortfalls() public {
        _playOthers(ci, 3, 1 << 1);
        vm.warp(_dl(ci, 2) + 1);
        _claimBy(ci, 2); // settles every member through round 2
        assertEq(ci.memberStatus(u[1]).owed, C);
        assertEq(ci.roundInfo(2).pot, 2 * C);
        assertEq(tok.balanceOf(u[2]), 1_000_000e18 - C - 3 * C + 2 * C, "bond + 3 payments out, short pot in");
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
