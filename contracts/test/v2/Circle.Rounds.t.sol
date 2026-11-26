// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {V2Base} from "./helpers/V2Base.sol";
import {Circle} from "../../Circle.sol";

/// contribute / coverDefault / claimPayout: timing windows, events, reverts (real registry).
contract CircleRoundsTest is V2Base {
    Circle internal c3;

    function setUp() public override {
        super.setUp();
        c3 = _mk(3);
        _joinAll(c3, 3);
    }

    // ---------- contribute ----------

    function test_Contribute_PaysPotsAndEmits() public {
        vm.startPrank(u[1]);
        usdc.approve(address(c3), C);
        vm.expectEmit(true, true, false, true, address(c3));
        emit Circle.Contributed(u[1], 0, uint128(C));
        c3.contribute();
        vm.stopPrank();
        Circle.RoundInfo memory ri = c3.roundInfo(0);
        assertEq(ri.pot, C);
        assertEq(ri.paidBitmap, 2); // slot 1
        assertEq(c3.memberStatus(u[1]).nextRound, 1);
        assertEq(usdc.balanceOf(address(c3)), 3 * 2 * C + C);
        assertEq(usdc.allowance(u[1], address(c3)), 0);
    }

    function test_Contribute_NonMemberReverts() public {
        vm.startPrank(stranger);
        usdc.approve(address(c3), C);
        vm.expectRevert(Circle.NotMember.selector);
        c3.contribute();
        vm.stopPrank();
    }

    function test_Contribute_NotStartedReverts() public {
        Circle c = _mk(3);
        _join(c, 0);
        vm.startPrank(u[0]);
        usdc.approve(address(c), C);
        vm.expectRevert(Circle.NotStarted.selector);
        c.contribute();
        vm.stopPrank();
    }

    function test_Contribute_AllowanceMustBeExact() public {
        uint256[3] memory wrong = [C + 1, C - 1, 0];
        for (uint256 i; i < 3; ++i) {
            vm.startPrank(u[0]);
            usdc.approve(address(c3), wrong[i]);
            vm.expectRevert(abi.encodeWithSelector(Circle.AllowanceNotExact.selector, C, wrong[i]));
            c3.contribute();
            vm.stopPrank();
        }
        assertEq(c3.memberStatus(u[0]).nextRound, 0);
    }

    function test_Contribute_OpensExactlyAtRoundStartAndNotBefore() public {
        _pay(c3, 0); // round 0 open at start
        vm.startPrank(u[0]);
        usdc.approve(address(c3), C);
        vm.expectRevert(Circle.RoundNotOpen.selector); // round 1 not yet open
        c3.contribute();
        vm.warp(_open(c3, 1) - 1);
        vm.expectRevert(Circle.RoundNotOpen.selector);
        c3.contribute();
        vm.warp(_open(c3, 1));
        c3.contribute();
        vm.stopPrank();
        assertEq(c3.memberStatus(u[0]).nextRound, 2);
    }

    function test_Contribute_DeadlineInclusiveThenOverdue() public {
        vm.warp(_dl(c3, 0)); // last second of grace
        _pay(c3, 0);
        vm.warp(_dl(c3, 0) + 1);
        vm.startPrank(u[1]);
        usdc.approve(address(c3), C);
        vm.expectRevert(Circle.RoundOverdue.selector);
        c3.contribute();
        vm.stopPrank();
    }

    function test_Contribute_OverdueMustBeCoveredBeforeNextPayment() public {
        vm.warp(_dl(c3, 0) + 1);
        _cover(c3, 1);
        // member 1's round 0 is settled; round 1 has opened and is still payable
        _pay(c3, 1);
        assertEq(c3.memberStatus(u[1]).nextRound, 2);
        // member 2 never covered: still overdue on round 0
        vm.startPrank(u[2]);
        usdc.approve(address(c3), C);
        vm.expectRevert(Circle.RoundOverdue.selector);
        c3.contribute();
        vm.stopPrank();
    }

    function test_Contribute_NothingDueAfterAllRoundsPaid() public {
        for (uint256 r; r < 3; ++r) {
            _warpTo(_open(c3, r));
            _pay(c3, 0);
        }
        vm.startPrank(u[0]);
        usdc.approve(address(c3), C);
        vm.expectRevert(Circle.NothingDue.selector);
        c3.contribute();
        vm.stopPrank();
    }

    function test_Contribute_CannotPayTwiceInSameRound() public {
        _pay(c3, 0);
        vm.startPrank(u[0]);
        usdc.approve(address(c3), C);
        vm.expectRevert(Circle.RoundNotOpen.selector);
        c3.contribute();
        vm.stopPrank();
    }

    // ---------- coverDefault ----------

    function test_CoverDefault_GraceNotOverBoundary() public {
        vm.warp(_dl(c3, 0));
        vm.expectRevert(Circle.GraceNotOver.selector);
        c3.coverDefault(u[1]);
        vm.warp(_dl(c3, 0) + 1);
        c3.coverDefault(u[1]);
        assertEq(c3.memberStatus(u[1]).nextRound, 1);
    }

    function test_CoverDefault_SpendsBondAndEmits() public {
        vm.warp(_dl(c3, 0) + 1);
        vm.expectEmit(true, true, false, true, address(c3));
        emit Circle.DefaultCovered(u[1], 0, uint128(C));
        vm.prank(stranger); // permissionless
        c3.coverDefault(u[1]);
        Circle.MemberStatus memory s = c3.memberStatus(u[1]);
        assertEq(s.bond, 2 * C - C);
        assertTrue(s.defaulted);
        assertFalse(s.shortfallOpen);
        assertEq(s.owed, 0);
        assertEq(c3.roundInfo(0).pot, C);
        assertEq(usdc.balanceOf(stranger), FUNDS, "cover moves no tokens");
    }

    function test_CoverDefault_OwnRoundMissNeverSpendsBond() public {
        vm.warp(_dl(c3, 0) + 1);
        vm.expectEmit(true, true, false, true, address(c3));
        emit Circle.DefaultCovered(u[0], 0, 0); // slot 0 missing round 0
        c3.coverDefault(u[0]);
        Circle.MemberStatus memory s = c3.memberStatus(u[0]);
        assertEq(s.bond, 2 * C, "bond untouched on own-round miss");
        assertEq(s.owed, 0);
        assertFalse(s.shortfallOpen);
        assertTrue(s.defaulted);
        assertEq(c3.roundInfo(0).pot, 0);
        assertEq(c3.roundInfo(0).shortfall, 0);
    }

    function test_CoverDefault_RevertsForNonMemberNothingDueAndNotStarted() public {
        vm.expectRevert(Circle.NotMember.selector);
        c3.coverDefault(stranger);
        Circle c = _mk(3);
        _join(c, 0);
        vm.expectRevert(Circle.NotStarted.selector);
        c.coverDefault(u[0]);
        for (uint256 r; r < 3; ++r) {
            _warpTo(_open(c3, r));
            _pay(c3, 2);
        }
        vm.warp(_dl(c3, 2) + 1);
        vm.expectRevert(Circle.NothingDue.selector);
        c3.coverDefault(u[2]);
    }

    function test_CoverDefault_ProcessesOneRoundPerCallInOrder() public {
        vm.warp(_dl(c3, 2) + 1);
        c3.coverDefault(u[1]); // round 0
        assertEq(c3.memberStatus(u[1]).nextRound, 1);
        c3.coverDefault(u[1]); // round 1 (own round: free)
        assertEq(c3.memberStatus(u[1]).nextRound, 2);
        c3.coverDefault(u[1]); // round 2
        assertEq(c3.memberStatus(u[1]).nextRound, 3);
        assertEq(c3.memberStatus(u[1]).bond, 0, "two misses of 100 consumed the whole 200 bond");
        vm.expectRevert(Circle.NothingDue.selector);
        c3.coverDefault(u[1]);
    }

    function test_CoverDefault_RecordsLifetimeDefaultOncePerCircle() public {
        vm.warp(_dl(c3, 2) + 1);
        c3.coverDefault(u[1]);
        c3.coverDefault(u[1]);
        assertEq(registry.stats(u[1]).defaults, 1, "first default per circle only");
        assertEq(registry.tierOf(u[1]), 10000);
        assertFalse(registry.hasActiveDefault(u[1]), "covered by bond: no active default");
    }

    // ---------- claimPayout ----------

    function test_Claim_FullPotOncePaidEmitsAndTransfers() public {
        for (uint256 i; i < 3; ++i) _pay(c3, i);
        vm.expectEmit(true, true, false, true, address(c3));
        emit Circle.Claimed(u[0], 0, uint128(3 * C));
        _claim(c3, 0);
        assertEq(usdc.balanceOf(u[0]), FUNDS - 2 * C - C + 3 * C);
        assertTrue(c3.memberStatus(u[0]).payoutClaimed);
        assertTrue(c3.roundInfo(0).claimed);
    }

    function test_Claim_RoundNotFundedUntilEveryonePaysOrDeadline() public {
        _pay(c3, 0);
        _pay(c3, 1);
        vm.prank(u[0]);
        vm.expectRevert(Circle.RoundNotFunded.selector);
        c3.claimPayout();
        vm.warp(_dl(c3, 0)); // deadline itself is still "not overdue"
        vm.prank(u[0]);
        vm.expectRevert(Circle.RoundNotFunded.selector);
        c3.claimPayout();
        vm.warp(_dl(c3, 0) + 1);
        _claim(c3, 0); // partial pot + covered shares
        assertEq(c3.roundInfo(0).pot, 3 * C, "member 2's miss covered from bond");
    }

    function test_Claim_OnlyOnce() public {
        for (uint256 i; i < 3; ++i) _pay(c3, i);
        _claim(c3, 0);
        vm.prank(u[0]);
        vm.expectRevert(Circle.AlreadyClaimed.selector);
        c3.claimPayout();
    }

    function test_Claim_RevertsForNonMemberAndBeforeStart() public {
        vm.prank(stranger);
        vm.expectRevert(Circle.NotMember.selector);
        c3.claimPayout();
        Circle c = _mk(3);
        _join(c, 0);
        vm.prank(u[0]);
        vm.expectRevert(Circle.NotStarted.selector);
        c.claimPayout();
    }

    function test_Claim_AfterDeadlineSettlesEveryMemberThroughThatRound() public {
        vm.warp(_dl(c3, 1) + 1); // nobody paid anything
        _claim(c3, 1); // slot 1 claims: settles rounds 0 and 1 for ALL members
        for (uint256 i; i < 3; ++i) assertEq(c3.memberStatus(u[i]).nextRound, 2);
        // slot 1's own round gets 2 covers (from members 0 and 2) = 2C; slot 1 itself missed round 1 for free
        assertEq(c3.roundInfo(1).pot, 2 * C);
        assertEq(c3.roundInfo(0).pot, 2 * C);
    }

    function test_Claim_ClaimedPotIsBoundToSlotNotToWalletChoice() public {
        for (uint256 i; i < 3; ++i) _pay(c3, i);
        // member 1 cannot take slot 0's pot, only their own (still unfunded: round 1 not open)
        vm.prank(u[1]);
        vm.expectRevert(Circle.RoundNotFunded.selector);
        c3.claimPayout();
        assertFalse(c3.roundInfo(0).claimed);
    }

    function test_RoundInfo_ScheduleAndInvalidRound() public {
        Circle.RoundInfo memory ri = c3.roundInfo(2);
        assertEq(ri.opensAt, c3.startTime() + 2 * D);
        assertEq(ri.deadline, c3.startTime() + 3 * D + G);
        vm.expectRevert(Circle.InvalidRound.selector);
        c3.roundInfo(3);
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
