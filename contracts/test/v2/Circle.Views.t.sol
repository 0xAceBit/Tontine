// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {V2Base} from "./helpers/V2Base.sol";
import {Circle} from "../../Circle.sol";

/// Read-only surface: state, getMembers, memberStatus, topUpDue, nextDue, roundInfo, requiredBond, constants.
contract CircleViewsTest is V2Base {
    function test_Constants() public {
        Circle c = _mk(3);
        assertEq(c.MIN_MEMBERS(), 3);
        assertEq(c.MAX_MEMBERS(), 12);
        assertEq(c.MIN_ROUND_DURATION(), 1 days);
        assertEq(c.MAX_ROUND_DURATION(), 90 days);
        assertEq(c.MAX_GRACE_DURATION(), 7 days);
        assertEq(c.MIN_BOND_FACTOR_BPS(), 1500);
        assertEq(c.MAX_BOND_FACTOR_BPS(), 10000);
        assertEq(c.REPUTATION_WRITE_GAS(), 150_000);
        assertEq(c.CAN_PAY(), 0);
        assertEq(c.NOT_OPEN_YET(), 1);
        assertEq(c.OVERDUE_NEEDS_COVER(), 2);
        assertEq(c.ALL_SETTLED(), 3);
    }

    function test_State_BeforeAndAfterStart() public {
        Circle c = _mk(4);
        Circle.State memory s = c.state();
        assertFalse(s.started);
        assertFalse(s.finalized);
        assertEq(s.joined, 0);
        assertEq(s.memberCount, 4);
        assertEq(s.startTime, 0);
        assertEq(s.currentRound, 0);
        assertEq(s.contribution, C);
        assertEq(s.roundDuration, D);
        assertEq(s.graceDuration, G);
        assertEq(s.token, address(usdc));
        assertFalse(s.inviteOnly);
        _joinAll(c, 4);
        s = c.state();
        assertTrue(s.started);
        assertEq(s.startTime, block.timestamp);
        assertEq(s.joined, 4);
    }

    function test_State_CurrentRoundAdvancesAndCapsAtMemberCount() public {
        Circle c = _mk(3);
        _joinAll(c, 3);
        assertEq(c.state().currentRound, 0);
        vm.warp(_open(c, 1));
        assertEq(c.state().currentRound, 1);
        vm.warp(_open(c, 2) - 1);
        assertEq(c.state().currentRound, 1);
        vm.warp(_open(c, 3) + 100 days);
        assertEq(c.state().currentRound, 3, "capped at memberCount");
    }

    function test_MemberStatus_NonMemberIsAllZero() public {
        Circle c = _mk(3);
        Circle.MemberStatus memory s = c.memberStatus(stranger);
        assertFalse(s.isMember);
        assertEq(s.bond, 0);
        assertEq(s.pendingNotices, 0);
        assertFalse(s.shortfallOpen);
    }

    function test_MemberStatus_ReflectsLifecycle() public {
        Circle c = _mk(3);
        _joinAll(c, 3);
        Circle.MemberStatus memory s = c.memberStatus(u[1]);
        assertTrue(s.isMember);
        assertEq(s.slot, 1);
        assertEq(s.bond, 2 * C);
        assertEq(s.nextRound, 0);
        assertFalse(s.defaulted);
        _playClean(c, 3);
        s = c.memberStatus(u[1]);
        assertEq(s.nextRound, 3);
        assertTrue(s.payoutClaimed);
        _withdraw(c, 1);
        s = c.memberStatus(u[1]);
        assertTrue(s.bondWithdrawn);
        assertEq(s.bond, 0);
    }

    function test_TopUpDue_RevertsForNonMember() public {
        Circle c = _mk(3);
        vm.expectRevert(Circle.NotMember.selector);
        c.topUpDue(stranger);
        _join(c, 0);
        assertEq(c.topUpDue(u[0]), 0);
    }

    function test_NextDue_StatusMachine() public {
        Circle c = _mk(3);
        _join(c, 0);
        (bool due, uint8 round, uint40 opensAt, uint40 deadline, uint8 status) = c.nextDue(u[0]);
        assertFalse(due);
        assertEq(round, 0);
        assertEq(opensAt, 0);
        assertEq(deadline, 0);
        assertEq(status, c.NOT_OPEN_YET(), "before start");
        _join(c, 1);
        _join(c, 2);
        (due, round, opensAt, deadline, status) = c.nextDue(u[0]);
        assertTrue(due);
        assertEq(status, c.CAN_PAY());
        assertEq(opensAt, c.startTime());
        assertEq(deadline, c.startTime() + D + G);
        _pay(c, 0);
        (due, round,,, status) = c.nextDue(u[0]);
        assertFalse(due);
        assertEq(round, 1);
        assertEq(status, c.NOT_OPEN_YET(), "round 1 not open");
        vm.warp(_dl(c, 1) + 1);
        (due, round,,, status) = c.nextDue(u[0]);
        assertEq(status, c.OVERDUE_NEEDS_COVER());
        assertFalse(due);
        c.coverDefault(u[0]); // round 1 settled by bond; round 2 is now open and payable
        (due, round,,, status) = c.nextDue(u[0]);
        assertTrue(due);
        assertEq(round, 2);
        assertEq(status, c.CAN_PAY());
        _pay(c, 0);
        (due, round,,, status) = c.nextDue(u[0]);
        assertEq(round, 3);
        assertEq(status, c.ALL_SETTLED());
        vm.expectRevert(Circle.NotMember.selector);
        c.nextDue(stranger);
    }

    function test_RoundInfo_BeforeStartHasZeroTimestamps() public {
        Circle c = _mk(3);
        _join(c, 0);
        Circle.RoundInfo memory ri = c.roundInfo(0);
        assertEq(ri.opensAt, 0);
        assertEq(ri.deadline, 0);
        assertEq(ri.pot, 0);
        assertFalse(ri.claimed);
    }

    function test_RequiredBond_QuotesPerWalletFromRegistry() public {
        Circle c = _mk(5);
        assertEq(c.requiredBond(u[0]), 4 * C);
        _cleanCircle(address(usdc), C, 5);
        assertEq(c.requiredBond(u[0]), 3 * C, "75% after one clean 5-member circle");
        assertEq(c.requiredBond(stranger), 4 * C);
        assertEq(c.bondForSlot(0, u[0]), c.bondForSlot(4, u[0]));
    }

    function test_GetMembers_JoinOrder() public {
        Circle c = _mk(4);
        _join(c, 3);
        _join(c, 1);
        _join(c, 2);
        address[] memory m = c.getMembers();
        assertEq(m.length, 3);
        assertEq(m[0], u[3]);
        assertEq(m[1], u[1]);
        assertEq(m[2], u[2]);
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
