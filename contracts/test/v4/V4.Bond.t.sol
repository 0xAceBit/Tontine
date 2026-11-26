// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {V4Base} from "./helpers/V4Base.sol";
import {Circle} from "../../Circle.sol";

/// GROUP 4 - BOND SIZING and tier progression on the fork.
contract V4BondTest is V4Base {
    uint8 internal constant N = 4;
    uint256 internal constant ODD = 123_456_789_012_345_679; // not a multiple of anything convenient

    function test_BondIsFlatAcrossAllSlots_AllSizes() public {
        for (uint8 n = 3; n <= 12; ++n) {
            Circle ci = _make(n % 2 == 0 ? USDC : USDT, ODD, n, D, G, u[0]);
            uint256 expect = _ceilBond(ODD, n, 10000);
            assertEq(ci.requiredBond(u[0]), expect, "requiredBond = ceil(c*(N-1)*factor/10000)");
            for (uint256 s; s < n; ++s) {
                assertEq(ci.bondForSlot(s, u[1]), ci.requiredBond(u[1]), "flat across slots");
                assertEq(ci.bondForSlot(s, u[1]), expect);
            }
            vm.expectRevert(Circle.InvalidRound.selector);
            ci.bondForSlot(n, u[0]);
        }
    }

    function test_BondFlatForFourMemberCircleAndJoinPullsIt() public {
        Circle ci = _mk(USDC, N);
        for (uint256 s; s < N; ++s) assertEq(ci.bondForSlot(s, u[0]), ci.requiredBond(u[0]));
        for (uint256 i; i < N; ++i) {
            uint256 b = _bal(USDC, u[i]);
            _join(ci, i);
            assertEq(b - _bal(USDC, u[i]), 3 * C, "every slot posts the same bond");
        }
    }

    /// 100% -> 75% -> 50% -> 30% -> 15%, floor never below 1500, rounding is ceil, on each completion.
    function test_TierProgression_ConsecutiveCleanCircles() public {
        uint16[7] memory expectFactor = [10000, 7500, 5000, 3000, 1500, 1500, 1500];
        for (uint256 k; k < 7; ++k) {
            Circle ci = _make(USDC, ODD, N, D, G, u[0]);
            uint256 expectBond = _ceilBond(ODD, N, expectFactor[k]);
            assertEq(registry.bondFactorBps(u[0], ODD), expectFactor[k], "factor for the k-th circle");
            assertEq(ci.requiredBond(u[0]), expectBond, "bond follows the tier, ceil-rounded");
            _joinAll(ci, N);
            assertEq(ci.memberStatus(u[2]).bond, expectBond);
            _playClean(ci, N);
            _withdrawAll(ci, N);
            assertEq(_bal(USDC, address(ci)), 0);
            assertEq(_stats(u[2]).completedCircles, k + 1);
            assertEq(registry.score(u[2]), (k + 1) * 100);
        }
        assertEq(registry.tierOf(u[0]), 1500, "floor");
        assertEq(registry.tierOf(u[0]), registry.tierBpsAt(registry.tierCount() - 1));
        // bond never goes under the 15% floor
        Circle last = _make(USDC, ODD, N, D, G, u[0]);
        assertEq(last.requiredBond(u[0]), _ceilBond(ODD, N, 1500));
    }

    /// A circle with a LARGER contribution than anything completed cleanly gets 100% (farming guard).
    function test_LargestCleanContributionCap() public {
        _cleanCircle(USDT, C, N);
        _cleanCircle(USDT, C, N);
        assertEq(registry.tierOf(u[0]), 5000);
        assertEq(_stats(u[0]).largestCleanContribution, C);
        assertEq(registry.bondFactorBps(u[0], C), 5000, "equal contribution keeps the discount");
        assertEq(registry.bondFactorBps(u[0], C - 1), 5000, "smaller keeps the discount");
        assertEq(registry.bondFactorBps(u[0], C + 1), 10000, "one wei bigger: full bond");
        Circle big = _make(USDT, 2 * C, N, D, G, u[0]);
        assertEq(big.requiredBond(u[0]), 3 * 2 * C, "larger-contribution circle: 100%");
        Circle small = _make(USDT, C / 2, N, D, G, u[0]);
        assertEq(small.requiredBond(u[0]), _ceilBond(C / 2, N, 5000));
        // completing the big circle raises the cap, so the same size later is discounted again
        _joinAll(big, N);
        _playClean(big, N);
        _withdrawAll(big, N);
        assertEq(_stats(u[0]).largestCleanContribution, 2 * C);
        assertEq(registry.bondFactorBps(u[0], 2 * C), 3000, "third completed circle -> 30%");
    }

    /// Reputation is wallet-keyed and token-agnostic (both tokens are 18 decimals): credit earned with USDC
    /// discounts a USDT circle of the same size, and bond amounts are in the circle's own token.
    function test_BondForDifferentTokens() public {
        _cleanCircle(USDC, C, N);
        Circle t = _make(USDT, C, N, D, G, u[0]);
        Circle c = _make(USDC, C, N, D, G, u[0]);
        assertEq(t.requiredBond(u[0]), _ceilBond(C, N, 7500));
        assertEq(c.requiredBond(u[0]), t.requiredBond(u[0]));
        uint256 bu = _bal(USDT, u[0]);
        uint256 bc = _bal(USDC, u[0]);
        _join(t, 0);
        assertEq(bu - _bal(USDT, u[0]), 225e18, "USDT circle pulls USDT only");
        assertEq(bc, _bal(USDC, u[0]));
        _join(c, 0);
        assertEq(bc - _bal(USDC, u[0]), 225e18);
        // a fresh wallet is at 100% in both
        assertEq(t.requiredBond(u[5]), 3 * C);
        assertEq(c.requiredBond(u[5]), 3 * C);
    }

    /// Circles under minCreditMembers (4) earn no reputation credit even when clean.
    function test_ThreeMemberCircleEarnsNoCredit() public {
        Circle ci = _make(USDT, C, 3, D, G, u[0]);
        _joinAll(ci, 3);
        _playClean(ci, 3);
        _withdrawAll(ci, 3);
        for (uint256 i; i < 3; ++i) {
            assertEq(_stats(u[i]).completedCircles, 0);
            assertEq(registry.tierOf(u[i]), 10000);
            assertEq(_stats(u[i]).onTimeContributions, 3, "on-time credit is still recorded");
        }
        assertEq(_bal(USDT, address(ci)), 0);
    }

    /// stats()/tierOf/score expose everything the UI needs after k completions.
    function test_ReputationVisibleInStatsTierScore() public {
        _cleanCircle(USDC, C, N);
        _cleanCircle(USDT, C, N);
        assertEq(_stats(u[1]).completedCircles, 2);
        assertEq(_stats(u[1]).onTimeContributions, 8);
        assertEq(_stats(u[1]).defaults, 0);
        assertEq(_stats(u[1]).tierBps, 5000);
        assertEq(_stats(u[1]).largestCleanContribution, C);
        assertEq(registry.tierOf(u[1]), 5000);
        assertEq(registry.score(u[1]), 200);
        assertEq(registry.score(stranger), 0);
        assertEq(registry.tierOf(stranger), 10000);
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
