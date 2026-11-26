// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {V2Base} from "./helpers/V2Base.sol";
import {Circle} from "../../Circle.sol";

/// GROUP 3: DEFAULT BLOCKING, end-to-end through the real factory + registry.
/// A default covered by the member's own bond bumps `defaults` (tier pinned at 100%) but never blocks joins;
/// only an unresolved SHORTFALL (bond exhausted, which needs a discounted tier) blocks joining any circle,
/// until repayShortfall clears every open episode.
contract CircleBlockingTest is V2Base {
    function setUp() public override {
        super.setUp();
        // users 0..4 complete one clean 5-member circle: tier 7500 for contribution <= C
        _cleanCircle(address(usdc), C, 5);
        assertEq(registry.tierOf(u[0]), 7500);
    }

    function _circle3(address token, uint256 a, uint256 b, uint256 c3) internal returns (Circle ci) {
        ci = _make(token, C, 3, D, G, u[0]);
        _join(ci, a);
        _join(ci, b);
        _join(ci, c3);
        assertTrue(ci.started());
    }

    /// Every member except `skipper` pays each round; then the skipper is covered through all three rounds.
    function _skipperDefaults(Circle ci, uint256[3] memory ids, uint256 skipper) internal {
        for (uint256 r; r < 3; ++r) {
            _warpTo(_open(ci, r));
            for (uint256 k; k < 3; ++k) if (ids[k] != skipper) _pay(ci, ids[k]);
        }
        vm.warp(_dl(ci, 2) + 1);
        for (uint256 k; k < 3; ++k) ci.coverDefault(u[skipper]);
    }

    function _tryJoinOpen(uint256 i) internal returns (bytes4 sel) {
        Circle target = _make(address(usdc), C, 3, D, G, u[20]);
        uint256 bond = target.requiredBond(u[i]);
        vm.startPrank(u[i]);
        usdc.approve(address(target), bond);
        try target.join() {
            sel = bytes4(0);
        } catch (bytes memory ret) {
            sel = bytes4(ret);
        }
        vm.stopPrank();
    }

    // ---------- (1) default covered by own bond: counted, never blocking ----------

    function test_BondCoveredDefaultAtFullBond_CountsButDoesNotBlock() public {
        // fresh wallets (no completions) pay 100% bonds, so a skip-all member's bond covers every foreign miss
        Circle ci = _make(address(usdc), C, 3, D, G, u[10]);
        _join(ci, 10);
        _join(ci, 11);
        _join(ci, 12);
        _skipperDefaults(ci, [uint256(10), 11, 12], 11);
        assertEq(registry.stats(u[11]).defaults, 1);
        assertFalse(registry.hasActiveDefault(u[11]));
        assertEq(_activeDefaults(u[11]), 0);
        assertEq(ci.memberStatus(u[11]).owed, 0);
        assertEq(_tryJoinOpen(11), bytes4(0), "may join again");
    }

    function test_BondCoveredDefaultAtDiscountedTier_PinsFullBondButDoesNotBlock() public {
        Circle ci = _circle3(address(usdc), 1, 5, 6);
        assertEq(ci.memberStatus(u[1]).bond, 3 * C / 2);
        // u1 misses ONLY round 0 (a foreign round): bond 1.5C covers it entirely
        for (uint256 r; r < 3; ++r) {
            _warpTo(_open(ci, r));
            if (r != 0) _pay(ci, 1);
            _pay(ci, 5);
            _pay(ci, 6);
            if (r == 0) {
                vm.warp(_dl(ci, 0) + 1);
                ci.coverDefault(u[1]);
            }
        }
        assertEq(ci.memberStatus(u[1]).owed, 0);
        assertEq(registry.stats(u[1]).defaults, 1);
        assertFalse(registry.hasActiveDefault(u[1]));
        assertEq(registry.tierOf(u[1]), 10000, "any lifetime default pins a full bond");
        assertEq(_tryJoinOpen(1), bytes4(0));
        Circle next = _mk(3);
        assertEq(next.requiredBond(u[1]), 2 * C);
        assertEq(next.requiredBond(u[2]), 3 * C / 2, "a different wallet keeps its own discount");
    }

    // ---------- (2) shortfall at a discounted tier blocks joins everywhere until repaid ----------

    function test_Shortfall_BlocksJoinInAnyCircleUntilRepaid() public {
        Circle open = _make(address(usdc), C, 3, D, G, u[20]);
        Circle usdtOpen = _make(address(usdt), C, 3, D, G, u[20]);
        vm.prank(u[20]);
        bytes32 hash = keccak256(abi.encodePacked(bytes32("code")));
        Circle priv = Circle(factory.createPrivateCircle(address(usdc), C, 3, D, G, hash));

        Circle ci = _circle3(address(usdc), 0, 1, 2);
        _skipperDefaults(ci, [uint256(0), 1, 2], 1);
        // u1 owed 0.5C after its bond (1.5C) covered C and 0.5C of the two foreign rounds
        assertEq(ci.memberStatus(u[1]).owed, C / 2);
        assertTrue(registry.hasActiveDefault(u[1]));
        assertEq(_activeDefaults(u[1]), 1);
        assertEq(registry.score(u[1]), 0);
        assertEq(registry.stats(u[1]).tierBps, 10000);

        // blocked in an open circle, a different-token circle and an invite circle
        vm.startPrank(u[1]);
        usdc.approve(address(open), 2 * C);
        vm.expectRevert(Circle.ActiveDefault.selector);
        open.join();
        usdt.approve(address(usdtOpen), 2 * C);
        vm.expectRevert(Circle.ActiveDefault.selector);
        usdtOpen.join();
        usdc.approve(address(priv), 2 * C);
        vm.expectRevert(Circle.ActiveDefault.selector);
        priv.joinWithCode(bytes32("code"));
        vm.stopPrank();
        assertFalse(open.memberStatus(u[1]).isMember);

        // the other members are not blocked
        assertEq(_tryJoinOpen(0), bytes4(0));
        assertEq(_tryJoinOpen(2), bytes4(0));

        // repay clears the block
        _repay(ci, 1);
        assertFalse(registry.hasActiveDefault(u[1]));
        assertEq(_activeDefaults(u[1]), 0);
        assertEq(registry.score(u[1]), 100, "score restored (one completion) after repayment");
        _join(open, 1);
        assertTrue(open.memberStatus(u[1]).isMember);
        assertEq(open.memberStatus(u[1]).bond, 2 * C, "but the lifetime default still pins a 100% bond");
    }

    function test_Shortfall_BlockDoesNotTrapExitsOfTheBlockedWallet() public {
        // u1 is already seated in a pre-start circle when a shortfall opens elsewhere; it can still leave it
        Circle waiting = _make(address(usdc), C, 4, D, G, u[20]);
        _join(waiting, 1);
        Circle ci = _circle3(address(usdc), 0, 1, 2);
        _skipperDefaults(ci, [uint256(0), 1, 2], 1);
        assertTrue(registry.hasActiveDefault(u[1]));
        uint256 before = usdc.balanceOf(u[1]);
        vm.prank(u[1]);
        waiting.leave();
        assertGt(usdc.balanceOf(u[1]), before);
        // and repay, claim and withdraw in the defaulted circle all work
        _repay(ci, 1);
        _claim(ci, 1);
        _withdraw(ci, 0);
    }

    // ---------- (3) concurrent circles ----------

    function test_TwoConcurrentShortfalls_BothMustBeRepaid() public {
        Circle a = _circle3(address(usdc), 0, 1, 2);
        Circle b = _circle3(address(usdc), 1, 3, 4);
        // run both schedules together
        for (uint256 r; r < 3; ++r) {
            _warpTo(_open(a, r));
            _pay(a, 0);
            _pay(a, 2);
            _pay(b, 3);
            _pay(b, 4);
        }
        vm.warp(_dl(b, 2) + 1);
        for (uint256 k; k < 3; ++k) {
            a.coverDefault(u[1]);
            b.coverDefault(u[1]);
        }
        assertEq(_activeDefaults(u[1]), 2);
        assertEq(registry.stats(u[1]).defaults, 2, "one lifetime default per circle");
        assertEq(_tryJoinOpen(1), Circle.ActiveDefault.selector);

        _repay(a, 1);
        assertEq(_activeDefaults(u[1]), 1);
        assertTrue(registry.hasActiveDefault(u[1]));
        assertEq(_tryJoinOpen(1), Circle.ActiveDefault.selector, "still blocked by the second circle");

        _repay(b, 1);
        assertEq(_activeDefaults(u[1]), 0);
        assertFalse(registry.hasActiveDefault(u[1]));
        assertEq(_tryJoinOpen(1), bytes4(0));
    }

    function test_RepayOrderDoesNotMatter() public {
        Circle a = _circle3(address(usdc), 0, 1, 2);
        Circle b = _circle3(address(usdc), 1, 3, 4);
        for (uint256 r; r < 3; ++r) {
            _warpTo(_open(a, r));
            _pay(a, 0);
            _pay(a, 2);
            _pay(b, 3);
            _pay(b, 4);
        }
        vm.warp(_dl(b, 2) + 1);
        for (uint256 k; k < 3; ++k) {
            a.coverDefault(u[1]);
            b.coverDefault(u[1]);
        }
        _repay(b, 1);
        assertEq(_activeDefaults(u[1]), 1);
        _repay(a, 1);
        assertEq(_activeDefaults(u[1]), 0);
    }
}

/// Open -> repay -> re-default -> repay cycles on the real registry. Two prior clean circles put users 0..4 at the
/// 50% tier, so an N=4 circle has a 1.5C bond: a skip-all member covers one foreign round, half of the next,
/// and owes the remainder of that round plus all of the last.
contract CircleBlockingCycleTest is V2Base {
    function setUp() public override {
        super.setUp();
        _cleanCircle(address(usdc), C, 5);
        _cleanCircle(address(usdc), C, 5);
        assertEq(registry.tierOf(u[1]), 5000);
    }

    function _joinTry(uint256 i) internal returns (bool ok) {
        Circle target = _make(address(usdc), C, 3, D, G, u[20]);
        uint256 bond = target.requiredBond(u[i]);
        vm.startPrank(u[i]);
        usdc.approve(address(target), bond);
        try target.join() {
            ok = true;
        } catch {}
        vm.stopPrank();
    }

    function test_OpenRepayRedefaultRepay_InOneCircle() public {
        Circle ci = _mk(4);
        for (uint256 i; i < 4; ++i) _join(ci, i);
        assertEq(ci.memberStatus(u[1]).bond, 3 * C / 2);
        for (uint256 r; r < 4; ++r) {
            _warpTo(_open(ci, r));
            for (uint256 i; i < 4; ++i) if (i != 1) _pay(ci, i);
        }
        vm.warp(_dl(ci, 3) + 1);
        ci.coverDefault(u[1]); // r0: covered by bond
        ci.coverDefault(u[1]); // r1: own round
        assertEq(_activeDefaults(u[1]), 0);
        assertTrue(_joinTry(1));

        ci.coverDefault(u[1]); // r2: bond has only 0.5C left
        assertEq(ci.memberStatus(u[1]).owed, C / 2);
        assertEq(_activeDefaults(u[1]), 1);
        assertFalse(_joinTry(1));

        uint256 before = usdc.balanceOf(u[1]);
        _repay(ci, 1);
        assertEq(before - usdc.balanceOf(u[1]), C / 2, "pulled exactly what was owed");
        assertEq(_activeDefaults(u[1]), 0);
        assertTrue(_joinTry(1));

        ci.coverDefault(u[1]); // r3: re-default after repayment
        assertEq(ci.memberStatus(u[1]).owed, C);
        assertEq(_activeDefaults(u[1]), 1, "reopened exactly once, no double count");
        assertFalse(_joinTry(1));

        _repay(ci, 1);
        assertEq(_activeDefaults(u[1]), 0);
        assertTrue(_joinTry(1));
        vm.prank(u[1]);
        vm.expectRevert(Circle.NothingOwed.selector);
        ci.repayShortfall(); // the counter cannot be driven below zero by repeating the call
        assertEq(_activeDefaults(u[1]), 0);

        // recipients collect exactly what was funded: round 2's recipient 0.5C, round 3's recipient C
        vm.prank(u[2]);
        ci.claimTopUp();
        vm.prank(u[3]);
        ci.claimTopUp();
        assertEq(ci.roundInfo(2).topUpPaid, C / 2);
        assertEq(ci.roundInfo(3).topUpPaid, C);
    }

    function test_CyclesAcrossCircles_ForSeveralWalletsKeepIndependentCounters() public {
        Circle a = _mk(4);
        for (uint256 i; i < 4; ++i) _join(a, i);
        Circle b = _mk(4);
        for (uint256 i = 1; i < 5; ++i) _join(b, i);
        // u1 and u2 skip everything in both circles (they sit in both)
        for (uint256 r; r < 4; ++r) {
            _warpTo(_open(a, r));
            _pay(a, 0);
            _pay(a, 3);
            _pay(b, 3);
            _pay(b, 4);
        }
        vm.warp(_dl(a, 3) + 1);
        for (uint256 k; k < 4; ++k) {
            a.coverDefault(u[1]);
            a.coverDefault(u[2]);
            b.coverDefault(u[1]);
            b.coverDefault(u[2]);
        }
        assertEq(_activeDefaults(u[1]), 2);
        assertEq(_activeDefaults(u[2]), 2);
        assertEq(_activeDefaults(u[0]), 0);
        _repay(a, 1);
        assertEq(_activeDefaults(u[1]), 1);
        assertEq(_activeDefaults(u[2]), 2, "other wallets unaffected");
        _repay(b, 1);
        _repay(a, 2);
        assertEq(_activeDefaults(u[1]), 0);
        assertEq(_activeDefaults(u[2]), 1);
        _repay(b, 2);
        assertEq(_activeDefaults(u[2]), 0);
        assertFalse(registry.hasActiveDefault(u[1]));
        assertFalse(registry.hasActiveDefault(u[2]));
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
