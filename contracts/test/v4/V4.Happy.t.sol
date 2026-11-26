// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {V4Base} from "./helpers/V4Base.sol";
import {Circle} from "../../Circle.sol";
import {IReputationRegistry} from "../../interfaces/IReputationRegistry.sol";

/// GROUP 2 - HAPPY PATH with real 18-decimal USDC and USDT.
contract V4HappyTest is V4Base {
    uint8 internal constant N = 4;

    /// Full clean 4-member circle; everything reconciles to the wei.
    function _happy(address token, address other) internal {
        Circle ci = _mk(token, N);
        uint256 bond = 3 * C;
        assertEq(ci.requiredBond(u[0]), bond);
        uint256[4] memory start;
        uint256[4] memory startOther;
        for (uint256 i; i < N; ++i) {
            start[i] = _bal(token, u[i]);
            startOther[i] = _bal(other, u[i]);
        }
        for (uint256 i; i < N; ++i) {
            _join(ci, i);
            assertEq(_bal(token, u[i]), start[i] - bond, "bond pulled exactly");
            assertEq(_tok(ci).allowance(u[i], address(ci)), 0, "allowance consumed");
        }
        assertTrue(ci.started());
        assertEq(_bal(token, address(ci)), N * bond);
        for (uint256 r; r < N; ++r) {
            _warpTo(_open(ci, r));
            for (uint256 i; i < N; ++i) {
                _pay(ci, i);
                assertEq(_tok(ci).allowance(u[i], address(ci)), 0);
            }
            assertEq(ci.roundInfo(r).pot, N * C);
            uint256 b = _bal(token, u[r]);
            _claim(ci, r);
            assertEq(_bal(token, u[r]) - b, N * C, "recipient receives the full pot");
        }
        // every member paid on time for all 4 rounds
        for (uint256 i; i < N; ++i) assertEq(_stats(u[i]).onTimeContributions, N);
        assertEq(_bal(token, address(ci)), N * bond, "only bonds remain");
        vm.expectEmit(address(ci));
        emit Circle.Finalized();
        vm.prank(stranger);
        ci.finalize();
        assertTrue(ci.finalized());
        for (uint256 i; i < N; ++i) {
            IReputationRegistry.Stats memory s = _stats(u[i]);
            assertEq(s.completedCircles, 1, "completed circle recorded");
            assertEq(s.defaults, 0);
            assertEq(s.largestCleanContribution, C);
            assertEq(registry.tierOf(u[i]), 7500);
            assertFalse(s.activeDefault);
            assertEq(registry.score(u[i]), 100);
            vm.expectEmit(address(ci));
            emit Circle.BondWithdrawn(u[i], uint128(bond));
            _withdraw(ci, i);
        }
        for (uint256 i; i < N; ++i) {
            assertEq(_bal(token, u[i]), start[i], "net zero per member, to the wei");
            assertEq(_bal(other, u[i]), startOther[i], "other token untouched");
        }
        assertEq(_bal(token, address(ci)), 0, "circle holds zero tokens");
        assertEq(_bal(other, address(ci)), 0);
        assertTrue(registry.isCircle(address(ci)));
    }

    function test_FullCircle_USDC() public {
        _happy(USDC, USDT);
    }

    function test_FullCircle_USDT() public {
        _happy(USDT, USDC);
    }

    /// Joining emits Joined with the exact bond and the last join emits Started.
    function test_JoinEventsAndStart() public {
        Circle ci = _mk(USDC, N);
        for (uint256 i; i < N; ++i) {
            uint256 bond = ci.requiredBond(u[i]);
            vm.startPrank(u[i]);
            _tok(ci).approve(address(ci), bond);
            vm.expectEmit(address(ci));
            emit Circle.Joined(u[i], uint8(i), uint128(bond));
            if (i == N - 1) {
                vm.expectEmit(address(ci));
                emit Circle.Started(uint40(block.timestamp));
            }
            ci.join();
            vm.stopPrank();
        }
        address[] memory ms = ci.getMembers();
        for (uint256 i; i < N; ++i) assertEq(ms[i], u[i], "join order == payout order");
    }

    /// Grace-window payments are accepted but earn no on-time credit; circle still completes cleanly.
    function test_GraceWindowPayments_AcceptedWithoutOnTimeCredit() public {
        Circle ci = _mk(USDT, N);
        _joinAll(ci, N);
        for (uint256 r; r < N; ++r) {
            _warpTo(_end(ci, r) + 1 hours); // after the scheduled end, inside grace
            assertLe(block.timestamp, _dl(ci, r));
            for (uint256 i; i < N; ++i) _pay(ci, i);
            _claim(ci, r);
        }
        for (uint256 i; i < N; ++i) assertEq(_stats(u[i]).onTimeContributions, 0, "no on-time credit in grace");
        ci.finalize();
        for (uint256 i; i < N; ++i) {
            assertEq(_stats(u[i]).completedCircles, 1, "still a clean completion");
            _withdraw(ci, i);
        }
        assertEq(_bal(USDT, address(ci)), 0);
    }

    /// Exactly at the scheduled end counts as on time; one second later does not.
    function test_OnTimeBoundary() public {
        Circle ci = _mk(USDC, N);
        _joinAll(ci, N);
        _warpTo(_end(ci, 0)); // last on-time second
        _pay(ci, 0);
        assertEq(_stats(u[0]).onTimeContributions, 1);
        _warpTo(_end(ci, 0) + 1);
        _pay(ci, 1);
        assertEq(_stats(u[1]).onTimeContributions, 0, "one second after the end is not on time");
        _warpTo(_dl(ci, 0));
        _pay(ci, 2); // last accepted second
        _warpTo(_dl(ci, 0) + 1);
        vm.startPrank(u[3]);
        _tok(ci).approve(address(ci), C);
        vm.expectRevert(Circle.RoundOverdue.selector);
        ci.contribute();
        vm.stopPrank();
    }

    /// A pot cannot be claimed before it is fully funded or overdue, nor twice.
    function test_ClaimGuards() public {
        Circle ci = _mk(USDC, N);
        _joinAll(ci, N);
        _warpTo(_open(ci, 0));
        _pay(ci, 0);
        vm.prank(u[0]);
        vm.expectRevert(Circle.RoundNotFunded.selector);
        ci.claimPayout();
        _pay(ci, 1);
        _pay(ci, 2);
        _pay(ci, 3);
        _claim(ci, 0);
        vm.prank(u[0]);
        vm.expectRevert(Circle.AlreadyClaimed.selector);
        ci.claimPayout();
        vm.prank(u[1]);
        vm.expectRevert(Circle.RoundNotFunded.selector); // round 1 has no contributions yet
        ci.claimPayout();
    }

    /// Pre-start leave refunds the entire bond exactly and preserves relative order.
    function test_LeaveBeforeStartRefundsExactly() public {
        Circle ci = _mk(USDT, N);
        _join(ci, 0);
        _join(ci, 1);
        _join(ci, 2);
        uint256 b = _bal(USDT, u[1]);
        vm.expectEmit(address(ci));
        emit Circle.Left(u[1], uint128(3 * C));
        vm.prank(u[1]);
        ci.leave();
        assertEq(_bal(USDT, u[1]) - b, 3 * C);
        address[] memory ms = ci.getMembers();
        assertEq(ms.length, 2);
        assertEq(ms[0], u[0]);
        assertEq(ms[1], u[2]);
        assertEq(_bal(USDT, address(ci)), 6 * C);
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
