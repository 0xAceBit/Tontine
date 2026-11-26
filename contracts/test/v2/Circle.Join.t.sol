// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {V2Base} from "./helpers/V2Base.sol";
import {StubBase} from "./helpers/StubBase.sol";
import {Circle} from "../../Circle.sol";

/// Enrollment through the real factory + registry: join(), joinWithCode(code), leave(), one seat per wallet.
contract CircleJoinTest is V2Base {
    bytes32 internal constant CODE = bytes32("open-sesame");

    function _mkPrivate(uint8 n) internal returns (Circle) {
        vm.prank(u[0]);
        return Circle(factory.createPrivateCircle(address(usdc), C, n, D, G, keccak256(abi.encodePacked(CODE))));
    }

    // ---------- join ----------

    function test_Join_TakesNextSlotPullsFlatBondAndEmits() public {
        Circle c = _mk(5);
        uint256 bond = (5 - 1) * C; // tier 0: 100%
        assertEq(c.requiredBond(u[0]), bond);
        for (uint256 i; i < 3; ++i) {
            vm.startPrank(u[i]);
            usdc.approve(address(c), bond);
            vm.expectEmit(true, false, false, true, address(c));
            emit Circle.Joined(u[i], uint8(i), uint128(bond));
            c.join();
            vm.stopPrank();
            Circle.MemberStatus memory s = c.memberStatus(u[i]);
            assertTrue(s.isMember);
            assertEq(s.slot, i);
            assertEq(s.bond, bond);
            assertEq(usdc.balanceOf(u[i]), FUNDS - bond);
        }
        assertEq(usdc.balanceOf(address(c)), 3 * bond);
        assertEq(c.state().joined, 3);
        assertFalse(c.started());
        address[] memory ms = c.getMembers();
        assertEq(ms.length, 3);
        assertEq(ms[0], u[0]);
        assertEq(ms[2], u[2]);
    }

    function test_Join_LastSeatStartsCircleAndEmitsStarted() public {
        Circle c = _mk(3);
        _join(c, 0);
        _join(c, 1);
        uint256 bond = c.requiredBond(u[2]);
        vm.startPrank(u[2]);
        usdc.approve(address(c), bond);
        vm.expectEmit(false, false, false, true, address(c));
        emit Circle.Started(uint40(block.timestamp));
        c.join();
        vm.stopPrank();
        assertTrue(c.started());
        assertEq(c.startTime(), block.timestamp);
        Circle.State memory st = c.state();
        assertTrue(st.started);
        assertEq(st.joined, 3);
        assertEq(st.currentRound, 0);
    }

    function test_Join_RequiresAgentId() public {
        Circle c = _mk(3);
        vm.startPrank(stranger);
        usdc.approve(address(c), c.requiredBond(stranger));
        vm.expectRevert(Circle.NoAgentId.selector);
        c.join();
        vm.stopPrank();
    }

    function test_Join_NoTokenIdArgumentExists() public {
        // join() and joinWithCode(bytes32) are the only entry points; the legacy join(uint256) is gone.
        Circle c = _mk(3);
        assertTrue(_present(address(c), "join()"));
        assertTrue(_present(address(c), "joinWithCode(bytes32)"));
        assertFalse(_present(address(c), "join(uint256)"));
        assertFalse(_present(address(c), "joinWithCode(bytes32,uint256)"));
    }

    function test_Join_OneSeatPerWallet() public {
        Circle c = _mk(5);
        _join(c, 0);
        vm.startPrank(u[0]);
        usdc.approve(address(c), c.requiredBond(u[0]));
        vm.expectRevert(Circle.SeatTaken.selector);
        c.join();
        vm.stopPrank();
        assertEq(c.state().joined, 1);
    }

    function test_Join_HoldingSeveralAgentIdsStillGivesOneSeat() public {
        // the wallet is the identity: extra IDs in one wallet never buy a second seat
        agent.mint(u[0], 9001);
        agent.mint(u[0], 9002);
        Circle c = _mk(5);
        _join(c, 0);
        vm.startPrank(u[0]);
        usdc.approve(address(c), c.requiredBond(u[0]));
        vm.expectRevert(Circle.SeatTaken.selector);
        c.join();
        vm.stopPrank();
        assertEq(c.getMembers().length, 1);
    }

    function test_Join_SameWalletMayHoldSeatsInDifferentCircles() public {
        Circle a = _mk(3);
        Circle b = _mk(3);
        _join(a, 0);
        _join(b, 0);
        assertTrue(a.memberStatus(u[0]).isMember);
        assertTrue(b.memberStatus(u[0]).isMember);
    }

    function test_Join_AfterStartReverts() public {
        Circle c = _mk(3);
        _joinAll(c, 3);
        vm.startPrank(u[5]);
        usdc.approve(address(c), c.requiredBond(u[5]));
        vm.expectRevert(Circle.EnrollmentClosed.selector);
        c.join();
        vm.stopPrank();
    }

    function test_Join_AllowanceMustBeExact() public {
        Circle c = _mk(3);
        uint256 bond = c.requiredBond(u[0]);
        uint256[3] memory wrong = [bond + 1, bond - 1, 0];
        for (uint256 i; i < wrong.length; ++i) {
            vm.startPrank(u[0]);
            usdc.approve(address(c), wrong[i]);
            vm.expectRevert(abi.encodeWithSelector(Circle.AllowanceNotExact.selector, bond, wrong[i]));
            c.join();
            vm.stopPrank();
        }
        assertFalse(c.memberStatus(u[0]).isMember);
        assertEq(usdc.balanceOf(u[0]), FUNDS);
        _join(c, 0); // exact allowance succeeds and leaves zero allowance behind
        assertEq(usdc.allowance(u[0], address(c)), 0);
    }

    // ---------- invite flow ----------

    function test_Invite_JoinRejectedOnPrivateCircle() public {
        Circle c = _mkPrivate(3);
        vm.startPrank(u[1]);
        usdc.approve(address(c), c.requiredBond(u[1]));
        vm.expectRevert(Circle.InviteRequired.selector);
        c.join();
        vm.stopPrank();
    }

    function test_Invite_JoinWithCodeHappyPath() public {
        Circle c = _mkPrivate(3);
        uint256 bond = c.requiredBond(u[1]);
        vm.startPrank(u[1]);
        usdc.approve(address(c), bond);
        vm.expectEmit(true, false, false, true, address(c));
        emit Circle.Joined(u[1], 0, uint128(bond));
        c.joinWithCode(CODE);
        vm.stopPrank();
        assertTrue(c.memberStatus(u[1]).isMember);
        assertTrue(c.state().inviteOnly);
    }

    function test_Invite_WrongCodeRejected() public {
        Circle c = _mkPrivate(3);
        bytes32[3] memory wrong = [bytes32(0), bytes32("nope"), keccak256(abi.encodePacked(CODE))];
        for (uint256 i; i < wrong.length; ++i) {
            vm.startPrank(u[1]);
            usdc.approve(address(c), c.requiredBond(u[1]));
            vm.expectRevert(Circle.InvalidInvite.selector);
            c.joinWithCode(wrong[i]);
            vm.stopPrank();
        }
    }

    function test_Invite_JoinWithCodeRejectedOnOpenCircle() public {
        Circle c = _mk(3);
        vm.startPrank(u[1]);
        usdc.approve(address(c), c.requiredBond(u[1]));
        vm.expectRevert(Circle.InvalidInvite.selector);
        c.joinWithCode(bytes32(0));
        vm.expectRevert(Circle.InvalidInvite.selector);
        c.joinWithCode(CODE);
        vm.stopPrank();
    }

    function test_Invite_StillEnforcesIdentityAndSeatRules() public {
        Circle c = _mkPrivate(3);
        vm.startPrank(stranger);
        usdc.approve(address(c), c.requiredBond(stranger));
        vm.expectRevert(Circle.NoAgentId.selector);
        c.joinWithCode(CODE);
        vm.stopPrank();
        vm.startPrank(u[1]);
        usdc.approve(address(c), c.requiredBond(u[1]));
        c.joinWithCode(CODE);
        usdc.approve(address(c), c.requiredBond(u[1]));
        vm.expectRevert(Circle.SeatTaken.selector);
        c.joinWithCode(CODE);
        vm.stopPrank();
    }

    function test_Invite_CodeIsReusableByDifferentWallets() public {
        // The code is a shared secret, not a per-wallet ticket (public once used).
        Circle c = _mkPrivate(3);
        for (uint256 i = 1; i <= 3; ++i) {
            vm.startPrank(u[i]);
            usdc.approve(address(c), c.requiredBond(u[i]));
            c.joinWithCode(CODE);
            vm.stopPrank();
        }
        assertTrue(c.started());
    }

    // ---------- leave ----------

    function test_Leave_RefundsWholeBondEmitsAndFreesSeat() public {
        Circle c = _mk(5);
        _join(c, 0);
        uint256 bond = c.memberStatus(u[0]).bond;
        vm.expectEmit(true, false, false, true, address(c));
        emit Circle.Left(u[0], uint128(bond));
        vm.prank(u[0]);
        c.leave();
        assertEq(usdc.balanceOf(u[0]), FUNDS);
        assertEq(usdc.balanceOf(address(c)), 0);
        assertFalse(c.memberStatus(u[0]).isMember);
        assertEq(c.getMembers().length, 0);
        _join(c, 0); // may re-enter afterwards
        assertTrue(c.memberStatus(u[0]).isMember);
    }

    function test_Leave_PreservesOrderOfRemainingMembers() public {
        Circle c = _mk(6);
        _joinAll(c, 5);
        vm.prank(u[1]);
        c.leave();
        address[] memory ms = c.getMembers();
        assertEq(ms.length, 4);
        assertEq(ms[0], u[0]);
        assertEq(ms[1], u[2]);
        assertEq(ms[2], u[3]);
        assertEq(ms[3], u[4]);
        assertEq(c.memberStatus(u[2]).slot, 1);
        assertEq(c.memberStatus(u[4]).slot, 3);
        vm.prank(u[0]); // first member leaves too
        c.leave();
        assertEq(c.memberStatus(u[2]).slot, 0);
        vm.prank(u[4]); // last member leaves
        c.leave();
        assertEq(c.getMembers().length, 2);
        assertEq(c.state().joined, 2);
    }

    function test_Leave_RevertsForNonMemberAndAfterStart() public {
        Circle c = _mk(3);
        vm.prank(u[0]);
        vm.expectRevert(Circle.NotMember.selector);
        c.leave();
        _joinAll(c, 3);
        vm.prank(u[0]);
        vm.expectRevert(Circle.EnrollmentClosed.selector);
        c.leave();
    }

    function test_Leave_CannotDoubleLeave() public {
        Circle c = _mk(4);
        _join(c, 0);
        vm.startPrank(u[0]);
        c.leave();
        vm.expectRevert(Circle.NotMember.selector);
        c.leave();
        vm.stopPrank();
    }

    function test_Leave_LastMemberLeavingDoesNotStartEarly() public {
        Circle c = _mk(3);
        _join(c, 0);
        _join(c, 1);
        vm.prank(u[1]);
        c.leave();
        _join(c, 2);
        _join(c, 1);
        assertTrue(c.started());
        assertEq(c.getMembers()[1], u[2], "order follows re-join sequence");
        assertEq(c.getMembers()[2], u[1]);
    }
}

/// Bond maths and registry-dependency behaviour of join, with a scripted registry.
contract CircleBondMathTest is StubBase {
    function _circle(uint128 contribution, uint8 n) internal returns (Circle) {
        return new Circle(
            Circle.Config(address(agent), address(stub), address(tok), contribution, n, D, G, bytes32(0), address(this))
        );
    }

    function test_RequiredBond_IsCeilOfContributionTimesNMinus1TimesFactor() public {
        Circle ci = _circle(7, 3);
        stub.setFactor(7500); // 7*2*0.75 = 10.5 -> 11
        assertEq(ci.requiredBond(u[0]), 11);
        stub.setFactor(10000);
        assertEq(ci.requiredBond(u[0]), 14);
        stub.setFactor(5000); // exactly 7: no rounding up
        assertEq(ci.requiredBond(u[0]), 7);
        stub.setFactor(3000); // 4.2 -> 5
        assertEq(ci.requiredBond(u[0]), 5);
    }

    function test_RequiredBond_FactorClampedToFloorAndCap() public {
        Circle ci = _circle(1000, 4); // base = 3000
        stub.setFactor(0);
        assertEq(ci.requiredBond(u[0]), 450, "factor 0 clamps up to 1500 bps");
        stub.setFactor(1499);
        assertEq(ci.requiredBond(u[0]), 450);
        stub.setFactor(1500);
        assertEq(ci.requiredBond(u[0]), 450);
        stub.setFactor(1501);
        assertEq(ci.requiredBond(u[0]), 451); // 450.3 -> 451
        stub.setFactor(10000);
        assertEq(ci.requiredBond(u[0]), 3000);
        stub.setFactor(10001);
        assertEq(ci.requiredBond(u[0]), 3000, "factor above 10000 clamps down");
        stub.setFactor(type(uint16).max);
        assertEq(ci.requiredBond(u[0]), 3000);
    }

    function test_BondForSlot_IsFlatAcrossSlotsAndRejectsOutOfRange() public {
        Circle ci = _circle(uint128(C), 5);
        stub.setFactor(6000);
        uint256 flat = ci.requiredBond(u[0]);
        for (uint256 s; s < 5; ++s) assertEq(ci.bondForSlot(s, u[0]), flat);
        vm.expectRevert(Circle.InvalidRound.selector);
        ci.bondForSlot(5, u[0]);
        vm.expectRevert(Circle.InvalidRound.selector);
        ci.bondForSlot(type(uint256).max, u[0]);
    }

    function test_Join_BondFollowsRegistryFactorAtJoinTime() public {
        Circle ci = _circle(uint128(C), 3);
        stub.setFactor(5000);
        _joinN(ci, 1);
        assertEq(ci.memberStatus(u[0]).bond, C); // 100*2*0.5
        stub.setFactor(10000);
        vm.startPrank(u[1]);
        tok.approve(address(ci), 2 * C);
        ci.join();
        vm.stopPrank();
        assertEq(ci.memberStatus(u[1]).bond, 2 * C, "later joiner pays the later quote; bonds are per-member");
    }

    function test_Join_RegistryReadFailuresBlockJoinOnly() public {
        Circle ci = _circle(uint128(C), 3);
        stub.setRevertFactor(true);
        vm.startPrank(u[0]);
        tok.approve(address(ci), 2 * C);
        vm.expectRevert(bytes("stub: factor read failed"));
        ci.join();
        vm.stopPrank();
        stub.setRevertFactor(false);
        stub.setRevertActive(true);
        vm.startPrank(u[0]);
        vm.expectRevert(bytes("stub: active read failed"));
        ci.join();
        vm.stopPrank();
        stub.setRevertActive(false);
        _joinN(ci, 1); // recovers
        assertTrue(ci.memberStatus(u[0]).isMember);
    }

    function test_Join_ExitsAreNeverBlockedByRegistryReads() public {
        Circle ci = _circle(uint128(C), 3);
        _joinN(ci, 2);
        stub.setRevertFactor(true);
        stub.setRevertActive(true);
        vm.prank(u[1]);
        ci.leave(); // pre-start exit does not read the registry
        assertFalse(ci.memberStatus(u[1]).isMember);
        assertEq(tok.balanceOf(u[1]), 1_000_000e18);
    }

    function test_Join_TimestampOverflowBoundary() public {
        Circle ci = _circle(uint128(C), 3);
        uint256 horizon = 3 * uint256(D) + G;
        uint256 limit = uint256(type(uint40).max) - horizon;
        vm.warp(limit + 1);
        _joinN(ci, 2);
        vm.startPrank(u[2]);
        tok.approve(address(ci), ci.requiredBond(u[2]));
        vm.expectRevert(Circle.TimestampOverflow.selector);
        ci.join();
        vm.stopPrank();
        vm.warp(limit); // exactly at the limit is still schedulable
        vm.startPrank(u[2]);
        tok.approve(address(ci), ci.requiredBond(u[2]));
        ci.join();
        vm.stopPrank();
        assertTrue(ci.started());
        assertEq(ci.startTime(), limit);
    }

    /// A fresh valid config each call (memory structs alias on assignment, so never reuse one).
    function _cfg() internal view returns (Circle.Config memory) {
        return Circle.Config(address(agent), address(stub), address(tok), uint128(C), 3, D, G, bytes32(0), address(this));
    }

    function test_Constructor_ParameterBoundaries() public {
        new Circle(_cfg());
        Circle.Config memory cfg = _cfg();
        cfg.agentId = address(0);
        vm.expectRevert(Circle.InvalidParameters.selector);
        new Circle(cfg);
        cfg = _cfg();
        cfg.agentId = makeAddr("eoa");
        vm.expectRevert(Circle.InvalidParameters.selector);
        new Circle(cfg);
        cfg = _cfg();
        cfg.registry = makeAddr("eoa");
        vm.expectRevert(Circle.InvalidParameters.selector);
        new Circle(cfg);
        cfg = _cfg();
        cfg.token = address(0);
        vm.expectRevert(Circle.InvalidParameters.selector);
        new Circle(cfg);
        cfg = _cfg();
        cfg.memberCount = 2;
        vm.expectRevert(Circle.InvalidParameters.selector);
        new Circle(cfg);
        cfg.memberCount = 13;
        vm.expectRevert(Circle.InvalidParameters.selector);
        new Circle(cfg);
        cfg = _cfg();
        cfg.roundDuration = 1 days - 1;
        vm.expectRevert(Circle.InvalidParameters.selector);
        new Circle(cfg);
        cfg.roundDuration = 90 days + 1;
        vm.expectRevert(Circle.InvalidParameters.selector);
        new Circle(cfg);
        cfg = _cfg();
        cfg.graceDuration = D + 1;
        vm.expectRevert(Circle.InvalidParameters.selector);
        new Circle(cfg);
        cfg.roundDuration = 30 days;
        cfg.graceDuration = 7 days + 1;
        vm.expectRevert(Circle.InvalidParameters.selector);
        new Circle(cfg);
        cfg = _cfg();
        cfg.contribution = 0;
        vm.expectRevert(Circle.InvalidParameters.selector);
        new Circle(cfg);
        cfg.contribution = type(uint128).max;
        cfg.memberCount = 12;
        vm.expectRevert(Circle.InvalidParameters.selector);
        new Circle(cfg);
        cfg.contribution = type(uint128).max / 12; // largest pot that fits uint128
        new Circle(cfg);
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
