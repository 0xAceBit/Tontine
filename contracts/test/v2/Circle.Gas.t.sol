// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {console} from "forge-std/console.sol";
import {V2Base} from "./helpers/V2Base.sol";
import {StubBase} from "./helpers/StubBase.sol";
import {Circle} from "../../Circle.sol";

/// Worst-case gas with 12 members. The worst case for every settling entry point is a circle in which all twelve
/// members skip every round at a discounted (50%) bond: each skipped round is covered, bonds run dry, and every
/// member produces a default notice and an open-shortfall notice against the real registry.
contract CircleGasTest is V2Base {
    uint256 internal constant BLOCK_GAS_LIMIT = 30_000_000;
    Circle internal big;

    function setUp() public override {
        super.setUp();
        _cleanCircle(address(usdc), C, 12);
        _cleanCircle(address(usdc), C, 12);
        assertEq(registry.tierOf(u[11]), 5000);
        big = _mk(12);
        _joinAll(big, 12);
        assertEq(big.memberStatus(u[0]).bond, 11 * C / 2);
        vm.warp(_dl(big, 11) + 1); // everybody skipped everything; nothing settled yet
    }

    function _measure(address who, bytes memory data) internal returns (uint256 used) {
        return _measureOn(big, who, data);
    }

    function _measureOn(Circle c, address who, bytes memory data) internal returns (uint256 used) {
        vm.prank(who);
        uint256 g = gasleft();
        (bool ok, bytes memory ret) = address(c).call(data);
        used = g - gasleft();
        if (!ok) {
            assembly {
                revert(add(ret, 32), mload(ret))
            }
        }
    }

    function test_Gas_ClaimPayoutOfLastSlotSettlesTheWholeCircle() public {
        uint256 g = _measure(u[11], abi.encodeCall(Circle.claimPayout, ()));
        console.log("claimPayout, last slot, full 12x12 cascade:", g);
        assertLt(g, BLOCK_GAS_LIMIT);
    }

    function test_Gas_FinalizeSettlesTheWholeCircle() public {
        uint256 g = _measure(address(this), abi.encodeCall(Circle.finalize, ()));
        console.log("finalize, full 12x12 cascade:", g);
        assertTrue(big.finalized());
        assertLt(g, BLOCK_GAS_LIMIT);
    }

    function test_Gas_WithdrawBondFinalizesFirst() public {
        // eleven members skip everything; the twelfth pays every round and then withdraws first, which
        // triggers the whole cascade (every skipper's covers, defaults and shortfalls) before the refund.
        Circle c = _mk(12);
        _joinAll(c, 12);
        for (uint256 r; r < 12; ++r) {
            _warpTo(_open(c, r));
            _pay(c, 11);
        }
        vm.warp(_dl(c, 11) + 1);
        uint256 bondBefore = c.memberStatus(u[11]).bond;
        uint256 g = _measureOn(c, u[11], abi.encodeCall(Circle.withdrawBond, ()));
        console.log("withdrawBond (first caller triggers finalize cascade):", g);
        assertTrue(c.finalized());
        assertEq(c.memberStatus(u[11]).bond, 0);
        assertGt(bondBefore, 0);
        assertLt(g, BLOCK_GAS_LIMIT);
    }

    function test_Gas_CoverDefaultPerCall() public {
        uint256 worst;
        uint256 total;
        for (uint256 k; k < 12; ++k) {
            uint256 g = _measure(address(this), abi.encodeCall(Circle.coverDefault, (u[0])));
            total += g;
            if (g > worst) worst = g;
        }
        console.log("coverDefault, worst single call (member 0):", worst);
        console.log("coverDefault, all 12 calls for member 0:", total);
        assertLt(worst, BLOCK_GAS_LIMIT);
    }

    function test_Gas_RepayShortfallAfterFullSettlement() public {
        big.finalize();
        uint128 owed = big.memberStatus(u[0]).owed;
        assertGt(owed, 0);
        vm.prank(u[0]);
        usdc.approve(address(big), owed);
        uint256 g = _measure(u[0], abi.encodeCall(Circle.repayShortfall, ()));
        console.log("repayShortfall (owed spread over 5.5 rounds):", g);
        assertLt(g, BLOCK_GAS_LIMIT);
    }

    function test_Gas_CompletionNoticesForTwelveCleanMembers() public {
        Circle clean = _mk(12);
        _joinAll(clean, 12);
        for (uint256 r; r < 12; ++r) {
            _warpTo(_open(clean, r));
            for (uint256 i; i < 12; ++i) _pay(clean, i);
        }
        assertFalse(clean.finalized(), "payments alone do not finalize");
        uint256 g = gasleft();
        clean.finalize();
        g -= gasleft();
        console.log("finalize with 12 completion notices:", g);
        assertTrue(clean.finalized());
        assertLt(g, BLOCK_GAS_LIMIT);
        assertEq(registry.stats(u[0]).completedCircles, 3);
    }

    function test_Gas_ContributeAndJoinInTwelveMemberCircle() public {
        Circle c = _mk(12);
        uint256 g = gasleft();
        _join(c, 0);
        console.log("join (incl. approve + prank, first member):", g - gasleft());
        for (uint256 i = 1; i < 12; ++i) _join(c, i);
        _warpTo(_open(c, 0));
        g = gasleft();
        _pay(c, 0);
        console.log("contribute (incl. approve):", g - gasleft());
    }
}

/// syncReputation worst case: pending notices against a registry that burns its entire 150k allowance per call
/// (delivery stops at the first failing notice, so the cost is one capped call plus overhead).
contract CircleGasSyncTest is StubBase {
    function test_Gas_SyncAgainstABurningRegistry() public {
        stub.setFactor(5000);
        Circle ci = _direct(3);
        _joinN(ci, 3);
        stub.setBurn(0x0F);
        for (uint256 r; r < 3; ++r) {
            vm.warp(uint256(ci.startTime()) + r * D);
            _pay(ci, 0);
            _pay(ci, 2);
        }
        vm.warp(_dl(ci, 2) + 1);
        for (uint256 k; k < 3; ++k) ci.coverDefault(s1());
        assertEq(ci.memberStatus(s1()).pendingNotices, 3, "default + shortfall-open pending");
        uint256 g = gasleft();
        ci.syncReputation(s1());
        g -= gasleft();
        console.log("syncReputation, burning registry (stops at first failed notice):", g);
        assertLt(g, 150_000 + 100_000);
        assertEq(ci.memberStatus(s1()).pendingNotices, 3, "still pending: nothing delivered");
    }

    function s1() internal view returns (address) {
        return u[1];
    }

    /// Twelve members at a 50% bond; wallet 1 skips every round while the registry is down. Its notices pile up
    /// (DEFAULT, OPEN, then RESOLVED after repayment) and one `syncReputation` delivers all three.
    function test_Gas_SyncDeliversThreeQueuedNoticesInTwelveMemberCircle() public {
        stub.setFactor(5000);
        Circle ci = _direct(12);
        _joinN(ci, 12);
        stub.setFail(0x0F);
        for (uint256 r; r < 12; ++r) {
            vm.warp(uint256(ci.startTime()) + r * D);
            for (uint256 i; i < 12; ++i) if (i != 1) _pay(ci, i);
        }
        vm.warp(_dl(ci, 11) + 1);
        for (uint256 k; k < 12; ++k) ci.coverDefault(s1());
        _repay(ci, 1);
        assertEq(ci.memberStatus(s1()).pendingNotices, 7, "DEFAULT | OPEN | RESOLVED");
        stub.clearFaults();
        uint256 g = gasleft();
        ci.syncReputation(s1());
        g -= gasleft();
        console.log("syncReputation, 12 members, three notices delivered:", g);
        assertEq(ci.memberStatus(s1()).pendingNotices, 0);
        assertEq(stub.activeCount(s1()), 0);
        assertLt(g, 3 * 150_000);
    }

    /// Hostile case: a registry that burns the whole 150k allowance on every notice, in a twelve-member circle
    /// where everybody skips everything (the largest possible cascade: 144 covers). The one call that settles
    /// the whole circle must still fit a block, and every exit must still work afterwards.
    function test_Gas_BurningRegistryCannotMakeTheTwelveMemberCascadeUnpayable() public {
        stub.setFactor(5000);
        Circle ci = _direct(12);
        _joinN(ci, 12);
        stub.setBurn(0x0F);
        vm.warp(_dl(ci, 11) + 1);
        uint256 before = tok.balanceOf(u[11]);
        vm.prank(u[11]);
        uint256 g = gasleft();
        ci.claimPayout(); // settles every member through round 11
        g -= gasleft();
        console.log("claimPayout, 12 members, all skip, registry burns every notice:", g);
        assertLt(g, 30_000_000, "fits in a 30M block");
        assertTrue(ci.memberStatus(u[11]).payoutClaimed);
        assertEq(stub.defaultCalls(), 0, "nothing was delivered");
        // exits still work with the registry hostile
        stub.setBurn(0);
        ci.finalize();
        assertTrue(ci.finalized());
        assertGe(tok.balanceOf(u[11]), before);
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
