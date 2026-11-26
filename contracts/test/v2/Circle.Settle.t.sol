// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {V2Base} from "./helpers/V2Base.sol";
import {Circle} from "../../Circle.sol";

/// finalize / withdrawBond / full-circle happy paths at 3, 5 and 12 members, plus the skip-all property.
contract CircleSettleTest is V2Base {
    // ---------- full happy paths ----------

    function _assertAllWhole(Circle c, uint256 n) internal view {
        for (uint256 i; i < n; ++i) assertEq(usdc.balanceOf(u[i]), FUNDS, "net zero for a clean member");
        assertEq(usdc.balanceOf(address(c)), 0, "circle fully drained");
    }

    function test_Happy_TwelveMembers_CleanCircleCredits() public {
        Circle c = _mk(12);
        _joinAll(c, 12);
        assertEq(usdc.balanceOf(address(c)), 12 * 11 * C);
        _playClean(c, 12);
        c.finalize();
        assertTrue(c.finalized());
        _withdrawAll(c, 12);
        _assertAllWhole(c, 12);
        for (uint256 i; i < 12; ++i) {
            assertEq(registry.stats(u[i]).completedCircles, 1);
            assertEq(registry.stats(u[i]).onTimeContributions, 12);
            assertEq(registry.stats(u[i]).defaults, 0);
            assertEq(registry.tierOf(u[i]), 7500);
            assertEq(registry.stats(u[i]).largestCleanContribution, C);
        }
        assertEq(registry.stats(u[12]).completedCircles, 0);
    }

    function test_Happy_ThreeMembers_CleanCircleEarnsNoCredit() public {
        Circle c = _mk(3);
        _joinAll(c, 3);
        _playClean(c, 3);
        _withdrawAll(c, 3);
        _assertAllWhole(c, 3);
        for (uint256 i; i < 3; ++i) {
            assertEq(registry.stats(u[i]).completedCircles, 0, "below minCreditMembers: no completion credit");
            assertEq(registry.stats(u[i]).onTimeContributions, 3, "on-time credit is independent of size");
            assertEq(registry.tierOf(u[i]), 10000);
        }
    }

    function test_Happy_CreditThresholdIsFourVersusFiveMembers() public {
        Circle four = _mk(4);
        _joinAll(four, 4);
        _playClean(four, 4);
        _withdrawAll(four, 4);
        assertEq(registry.stats(u[0]).completedCircles, 0);
        Circle five = _mk(5);
        _joinAll(five, 5);
        _playClean(five, 5);
        _withdrawAll(five, 5);
        assertEq(registry.stats(u[0]).completedCircles, 1);
    }

    function test_Happy_ClaimsPaySlotOrderPots() public {
        Circle c = _mk(4);
        _joinAll(c, 4);
        for (uint256 r; r < 4; ++r) {
            _warpTo(_open(c, r));
            for (uint256 i; i < 4; ++i) _pay(c, i);
            uint256 before = usdc.balanceOf(u[r]);
            _claim(c, r);
            assertEq(usdc.balanceOf(u[r]) - before, 4 * C);
        }
    }

    function test_Happy_CompletionDiscountAppliesToNextCircle() public {
        _cleanCircle(address(usdc), C, 5);
        Circle next = _mk(5);
        assertEq(next.requiredBond(u[0]), (4 * C * 7500) / 10000);
        assertEq(next.requiredBond(u[12]), 4 * C, "fresh wallet pays the full bond");
        Circle bigger = _mkc(5, C + 1);
        assertEq(bigger.requiredBond(u[0]), 4 * (C + 1), "above largest clean contribution: full bond");
        Circle smaller = _mkc(5, C - 1);
        assertEq(smaller.requiredBond(u[0]), (4 * (C - 1) * 7500 + 9999) / 10000);
    }

    function test_Happy_UsdtCircleWorksToo() public {
        Circle c = _make(address(usdt), C, 3, D, G, u[0]);
        _joinAll(c, 3);
        _playClean(c, 3);
        _withdrawAll(c, 3);
        assertEq(usdt.balanceOf(address(c)), 0);
        assertEq(usdt.balanceOf(u[0]), FUNDS);
    }

    // ---------- finalize ----------

    function test_Finalize_NoOpBeforeStartAndBeforeEligible() public {
        Circle c = _mk(3);
        c.finalize();
        assertFalse(c.finalized());
        _joinAll(c, 3);
        vm.recordLogs();
        c.finalize();
        assertFalse(c.finalized());
        assertEq(vm.getRecordedLogs().length, 0);
        _pay(c, 0);
        vm.warp(_dl(c, 2)); // last deadline itself: still not past
        c.finalize();
        assertFalse(c.finalized());
    }

    function test_Finalize_AfterEveryoneHasPaidEverythingBeforeFinalDeadline() public {
        Circle c = _mk(3);
        _joinAll(c, 3);
        _playClean(c, 3);
        assertLt(block.timestamp, _dl(c, 2));
        vm.expectEmit(false, false, false, false, address(c));
        emit Circle.Finalized();
        c.finalize();
        assertTrue(c.finalized());
    }

    function test_Finalize_PastFinalDeadlineSettlesAllAndIsIdempotent() public {
        Circle c = _mk(3);
        _joinAll(c, 3);
        vm.warp(_dl(c, 2) + 1);
        vm.prank(stranger);
        c.finalize();
        assertTrue(c.finalized());
        for (uint256 i; i < 3; ++i) assertEq(c.memberStatus(u[i]).nextRound, 3);
        vm.recordLogs();
        c.finalize(); // second call: no revert, no effect
        assertEq(vm.getRecordedLogs().length, 0);
    }

    function test_Finalize_DeliversCompletionOnlyToCleanMembers() public {
        Circle c = _mk(5);
        _joinAll(c, 5);
        for (uint256 r; r < 5; ++r) {
            _warpTo(_open(c, r));
            for (uint256 i; i < 5; ++i) if (i != 3) _pay(c, i);
        }
        vm.warp(_dl(c, 4) + 1);
        vm.expectEmit(true, false, false, true, address(c));
        emit Circle.ReputationNoticeDelivered(u[0], 8);
        c.finalize();
        assertEq(registry.stats(u[0]).completedCircles, 1);
        assertEq(registry.stats(u[3]).completedCircles, 0, "defaulter earns no completion");
        assertEq(registry.stats(u[3]).defaults, 1);
        assertEq(c.memberStatus(u[0]).pendingNotices, 0);
    }

    // ---------- withdrawBond ----------

    function test_Withdraw_RequiresMembershipAndFinalization() public {
        Circle c = _mk(3);
        _joinAll(c, 3);
        vm.prank(stranger);
        vm.expectRevert(Circle.NotMember.selector);
        c.withdrawBond();
        vm.prank(u[0]);
        vm.expectRevert(Circle.NotFinished.selector);
        c.withdrawBond();
    }

    function test_Withdraw_FinalizesItselfAndEmits() public {
        Circle c = _mk(3);
        _joinAll(c, 3);
        _playClean(c, 3);
        assertFalse(c.finalized());
        vm.expectEmit(true, false, false, true, address(c));
        emit Circle.BondWithdrawn(u[1], uint128(2 * C));
        _withdraw(c, 1);
        assertTrue(c.finalized());
        assertEq(c.memberStatus(u[1]).bond, 0);
        assertTrue(c.memberStatus(u[1]).bondWithdrawn);
    }

    function test_Withdraw_OnlyOnce() public {
        Circle c = _mk(3);
        _joinAll(c, 3);
        _playClean(c, 3);
        _withdraw(c, 0);
        vm.prank(u[0]);
        vm.expectRevert(Circle.BondAlreadyWithdrawn.selector);
        c.withdrawBond();
    }

    function test_Withdraw_IndependentOfPayoutClaim() public {
        Circle c = _mk(3);
        _joinAll(c, 3);
        for (uint256 r; r < 3; ++r) {
            _warpTo(_open(c, r));
            for (uint256 i; i < 3; ++i) _pay(c, i);
        }
        _withdraw(c, 2); // slot 2 never claimed its pot yet
        assertEq(usdc.balanceOf(u[2]), FUNDS - 3 * C, "bond back; pot still unclaimed");
        _claim(c, 2);
        assertEq(usdc.balanceOf(u[2]), FUNDS);
    }

    function test_Withdraw_ExhaustedBondRevertsNothingToWithdraw() public {
        Circle c = _mk(3);
        _joinAll(c, 3);
        vm.warp(_dl(c, 2) + 1);
        c.finalize();
        // each member missed two foreign rounds at 100 each: 200 bond fully consumed
        vm.prank(u[1]);
        vm.expectRevert(Circle.NothingToWithdraw.selector);
        c.withdrawBond();
    }

    function test_Withdraw_DefaulterRecoversUnconsumedRemainder() public {
        Circle c = _mk(5); // bond 400
        _joinAll(c, 5);
        for (uint256 r; r < 5; ++r) {
            _warpTo(_open(c, r));
            for (uint256 i; i < 5; ++i) {
                if (i == 2 && r == 0) continue; // member 2 skips only round 0
                _pay(c, i);
            }
            if (r == 0) {
                vm.warp(_dl(c, 0) + 1);
                _cover(c, 2);
            }
        }
        vm.warp(_dl(c, 4) + 1);
        _withdraw(c, 2);
        // paid 4 rounds (4C) + bond 4C out; 3C of the bond back (C was spent covering round 0); no pot claimed yet
        assertEq(usdc.balanceOf(u[2]), FUNDS - 5 * C);
        assertEq(c.memberStatus(u[2]).bond, 0);
    }

    // ---------- the skip-all property ----------

    /// Everybody except `skipper` pays every round on time; `skipper` never pays. After full settlement and all
    /// claims/withdrawals, nobody has gained or lost: at a 100% bond the skipper's bond exactly funds the
    /// N-1 foreign rounds, and their own-round miss is free.
    function _skipAll(uint8 n, uint256 skipper) internal {
        Circle c = _mk(n);
        _joinAll(c, n);
        for (uint256 r; r < n; ++r) {
            _warpTo(_open(c, r));
            for (uint256 i; i < n; ++i) if (i != skipper) _pay(c, i);
        }
        vm.warp(_dl(c, n - 1) + 1);
        for (uint256 i; i < n; ++i) _claim(c, i);
        for (uint256 i; i < n; ++i) {
            if (i == skipper) {
                vm.prank(u[i]);
                vm.expectRevert(Circle.NothingToWithdraw.selector);
                c.withdrawBond();
            } else {
                _withdraw(c, i);
            }
        }
        _assertAllWhole(c, n);
        assertEq(c.memberStatus(u[skipper]).owed, 0);
        assertFalse(registry.hasActiveDefault(u[skipper]), "no shortfall at a 100% bond");
        assertEq(registry.stats(u[skipper]).defaults, 1);
        assertEq(_activeDefaults(u[skipper]), 0);
    }

    function test_SkipAll_NetsZero_ThreeMembers_EverySlot() public {
        for (uint256 s; s < 3; ++s) {
            uint256 snap = vm.snapshotState();
            _skipAll(3, s);
            vm.revertToState(snap);
        }
    }

    function test_SkipAll_NetsZero_FiveMembers_EverySlot() public {
        for (uint256 s; s < 5; ++s) {
            uint256 snap = vm.snapshotState();
            _skipAll(5, s);
            vm.revertToState(snap);
        }
    }

    function test_SkipAll_NetsZero_TwelveMembers_EverySlot() public {
        for (uint256 s; s < 12; ++s) {
            uint256 snap = vm.snapshotState();
            _skipAll(12, s);
            vm.revertToState(snap);
        }
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
