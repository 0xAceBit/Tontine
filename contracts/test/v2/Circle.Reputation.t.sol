// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {V2Base} from "./helpers/V2Base.sol";
import {Circle} from "../../Circle.sol";
import {ReputationRegistry} from "../../ReputationRegistry.sol";

/// What circles write into the real registry, and how it feeds back into later bonds.
contract CircleReputationTest is V2Base {
    // ---------- on-time credit ----------

    function test_OnTime_CreditedUpToScheduledRoundEndInclusive() public {
        Circle c = _mk(3);
        _joinAll(c, 3);
        vm.warp(_end(c, 0)); // the last second before grace
        vm.startPrank(u[0]);
        usdc.approve(address(c), C);
        vm.expectEmit(true, false, false, true, address(registry));
        emit ReputationRegistry.OnTimeRecorded(u[0], 1);
        c.contribute();
        vm.stopPrank();
        assertEq(registry.stats(u[0]).onTimeContributions, 1);
    }

    function test_OnTime_NotCreditedDuringGraceButPaymentStillCounts() public {
        Circle c = _mk(3);
        _joinAll(c, 3);
        vm.warp(_end(c, 0) + 1); // first second of grace
        _pay(c, 0);
        assertEq(registry.stats(u[0]).onTimeContributions, 0, "grace payments earn no on-time credit");
        assertEq(c.memberStatus(u[0]).nextRound, 1);
        assertEq(c.roundInfo(0).pot, C);
        vm.warp(_dl(c, 0)); // very last second of grace
        _pay(c, 1);
        assertEq(registry.stats(u[1]).onTimeContributions, 0);
    }

    function test_OnTime_CountedPerRoundAndOnlyForThePayer() public {
        Circle c = _mk(3);
        _joinAll(c, 3);
        for (uint256 r; r < 3; ++r) {
            _warpTo(_open(c, r));
            _pay(c, 0);
            if (r != 1) _pay(c, 1); // u1 pays two of three rounds, u2 none
        }
        assertEq(registry.stats(u[0]).onTimeContributions, 3);
        assertEq(registry.stats(u[1]).onTimeContributions, 2);
        assertEq(registry.stats(u[2]).onTimeContributions, 0);
        assertEq(registry.stats(u[9]).onTimeContributions, 0);
    }

    // ---------- defaults, shortfalls, completion events ----------

    function test_Events_DefaultAndCompletionReachTheRegistry() public {
        Circle c = _mk(5);
        _joinAll(c, 5);
        for (uint256 r; r < 5; ++r) {
            _warpTo(_open(c, r));
            for (uint256 i; i < 5; ++i) if (i != 4) _pay(c, i);
        }
        vm.warp(_dl(c, 4) + 1);
        vm.expectEmit(true, false, false, true, address(registry));
        emit ReputationRegistry.DefaultRecorded(u[4], 1);
        c.coverDefault(u[4]);
        vm.expectEmit(true, false, false, true, address(registry));
        emit ReputationRegistry.CompletionRecorded(u[0], 1, uint128(C));
        c.finalize();
        assertEq(registry.stats(u[4]).completedCircles, 0);
        assertEq(registry.stats(u[4]).defaults, 1);
        assertEq(registry.stats(u[0]).completedCircles, 1);
    }

    function test_Events_ShortfallOpenAndResolveReachTheRegistry() public {
        _cleanCircle(address(usdc), C, 5); // u0..u4 at 75%
        Circle c = _mk(3);
        _joinAll(c, 3); // u1 bond 1.5C
        for (uint256 r; r < 3; ++r) {
            _warpTo(_open(c, r));
            _pay(c, 0);
            _pay(c, 2);
        }
        vm.warp(_dl(c, 2) + 1);
        c.coverDefault(u[1]);
        c.coverDefault(u[1]);
        vm.expectEmit(true, false, false, true, address(registry));
        emit ReputationRegistry.ShortfallOpened(u[1], 1);
        c.coverDefault(u[1]);
        vm.startPrank(u[1]);
        usdc.approve(address(c), c.memberStatus(u[1]).owed);
        vm.expectEmit(true, false, false, true, address(registry));
        emit ReputationRegistry.ShortfallResolved(u[1], 0);
        c.repayShortfall();
        vm.stopPrank();
    }

    function test_Completion_OnlyForCleanMembersOfQualifyingCircles() public {
        Circle c = _mk(5);
        _joinAll(c, 5);
        for (uint256 r; r < 5; ++r) {
            _warpTo(_open(c, r));
            for (uint256 i; i < 5; ++i) {
                if (i == 2 && r == 0) continue; // u2 misses one round
                _pay(c, i);
            }
            if (r == 0) {
                vm.warp(_dl(c, 0) + 1);
                c.coverDefault(u[2]);
            }
        }
        c.finalize();
        for (uint256 i; i < 5; ++i) assertEq(registry.stats(u[i]).completedCircles, i == 2 ? 0 : 1);
    }

    // ---------- feedback into later bonds ----------

    function test_TierLadderAcrossFiveCleanCircles() public {
        uint16[6] memory expected = [uint16(10000), 7500, 5000, 3000, 1500, 1500];
        for (uint256 k; k < 6; ++k) {
            Circle probe = _mk(5);
            assertEq(registry.tierOf(u[0]), expected[k]);
            assertEq(probe.requiredBond(u[0]), (4 * C * expected[k] + 9999) / 10000);
            assertEq(probe.requiredBond(u[7]), 4 * C, "wallets are independent");
            if (k < 5) _cleanCircle(address(usdc), C, 5);
        }
    }

    function test_FarmingGuard_TinyCirclesDoNotDiscountLargeOnes() public {
        _cleanCircle(address(usdc), 1e18, 5);
        _cleanCircle(address(usdc), 1e18, 5);
        assertEq(registry.tierOf(u[0]), 5000);
        Circle small = _mkc(5, 1e18);
        Circle same = _mkc(5, 1e18);
        Circle large = _mkc(5, 1e18 + 1);
        assertEq(small.requiredBond(u[0]), 4 * 1e18 / 2);
        assertEq(same.requiredBond(u[0]), 4 * 1e18 / 2);
        assertEq(large.requiredBond(u[0]), 4 * (1e18 + 1), "above the largest clean contribution: full bond");
        assertEq(registry.bondFactorBps(u[0], C), 10000);
    }

    function test_CreditIsSharedAcrossTheTwoStablecoins() public {
        _cleanCircle(address(usdt), C, 5); // 18-decimal tokens share one raw-unit scale
        Circle c = _mk(5); // a USDC circle
        assertEq(c.requiredBond(u[0]), 3 * C);
    }

    function test_SmallCircleDoesNotRaiseTheDiscount() public {
        _cleanCircle(address(usdc), C, 4); // below minCreditMembers
        Circle c = _mk(5);
        assertEq(c.requiredBond(u[0]), 4 * C);
        assertEq(registry.stats(u[0]).largestCleanContribution, 0);
    }

    function test_DefaultedWalletPaysFullBondEvenAtLowTier() public {
        _cleanCircle(address(usdc), C, 5);
        _cleanCircle(address(usdc), C, 5);
        assertEq(registry.tierOf(u[3]), 5000);
        // u3 defaults once (covered by bond) in a 5-member circle
        Circle c = _mk(5);
        _joinAll(c, 5);
        for (uint256 r; r < 5; ++r) {
            _warpTo(_open(c, r));
            for (uint256 i; i < 5; ++i) if (i != 3 || r != 0) _pay(c, i);
            if (r == 0) {
                vm.warp(_dl(c, 0) + 1);
                c.coverDefault(u[3]);
            }
        }
        c.finalize();
        assertEq(registry.tierOf(u[3]), 10000);
        assertEq(_mk(5).requiredBond(u[3]), 4 * C);
        assertEq(_mk(5).requiredBond(u[2]), 4 * C * 3000 / 10000, "clean peers keep progressing");
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
