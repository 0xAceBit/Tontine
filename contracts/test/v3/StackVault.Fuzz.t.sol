// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {V3Base} from "./helpers/V3Base.sol";
import {StubRouter} from "./helpers/V3Stubs.sol";
import {StackVault} from "../../StackVault.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

contract StackVaultFuzzTest is V3Base {
    /// Sum of amountIn over any number of stacks plus the final withdrawal equals the deposit.
    function testFuzz_BudgetAccounting(uint256 total, uint256 per, uint256 nStacks, bool useUsdt) public {
        total = bound(total, 1, 1e27);
        per = bound(per, 1, total);
        nStacks = bound(nStacks, 0, 12);
        router.setRate(1e18); // 1:1 so every positive amountIn quotes a positive output
        address token = useUsdt ? address(usdt) : address(usdc);
        uint256 bal0 = usdc.balanceOf(alice) + usdt.balanceOf(alice);
        uint256 id = _create(alice, token, total, per, 1 hours, 100);

        uint256 spent;
        for (uint256 i; i < nStacks && vault.getPlan(id).remaining > 0; ++i) {
            uint256 remBefore = vault.getPlan(id).remaining;
            uint256 vBefore = usdc.balanceOf(address(vault)) + usdt.balanceOf(address(vault));
            _stack(alice, id);
            uint256 amountIn = vBefore - (usdc.balanceOf(address(vault)) + usdt.balanceOf(address(vault)));
            assertEq(amountIn, remBefore < per ? remBefore : per, "amountIn == min(perBuy, remaining)");
            assertEq(vault.getPlan(id).remaining, remBefore - amountIn);
            spent += amountIn;
            vm.warp(block.timestamp + 1 hours);
        }
        uint256 left = vault.getPlan(id).remaining;
        assertEq(left, total - spent);
        if (left > 0) {
            _w(alice, id);
        }
        assertEq(spent + left, total, "conservation");
        assertEq(usdc.balanceOf(address(vault)) + usdt.balanceOf(address(vault)), 0);
        assertEq(usdc.balanceOf(alice) + usdt.balanceOf(alice), bal0 - spent, "alice only lost what was swapped");
        assertEq(alice.balance, spent, "1:1 rate -> BNB out == amountIn");
        _assertClean();
    }

    function _w(address who, uint256 id) internal {
        vm.prank(who);
        vault.withdrawRemaining(id);
    }

    /// nextStackAt == last + interval; one second early reverts, exact boundary succeeds.
    function testFuzz_IntervalArithmetic(uint32 interval, uint40 start, uint32 early) public {
        interval = uint32(bound(interval, 1, 365 days));
        start = uint40(bound(start, 1, type(uint32).max));
        vm.warp(start);
        uint256 id = _create(alice, address(usdc), 1000e18, 10e18, interval, 100);
        _stack(alice, id);
        assertEq(vault.getPlan(id).lastStackedAt, start);
        uint256 nextAt = uint256(start) + interval;
        assertEq(vault.nextStackAt(id), nextAt);

        uint256 t = bound(early, 0, interval - 1);
        vm.warp(uint256(start) + t);
        assertEq(vault.nextStackAt(id), nextAt);
        vm.expectRevert(abi.encodeWithSelector(StackVault.IntervalNotElapsed.selector, nextAt));
        vm.prank(alice);
        vault.stack(id, 0, 0, block.timestamp + 1);

        vm.warp(nextAt);
        assertEq(vault.nextStackAt(id), 0);
        _stack(alice, id);
        assertEq(vault.getPlan(id).lastStackedAt, nextAt);
    }

    /// previewStack/stack floor == quoted * (10000 - bps) / 10000 rounded down, for the mock router.
    function testFuzz_FloorMath(uint256 per, uint256 rate, uint16 bps) public {
        per = bound(per, 1, 1e30);
        rate = bound(rate, 1, 1e24);
        bps = uint16(bound(bps, 0, 500));
        router.setRate(rate);
        uint256 id = _create(alice, address(usdc), per, per, 0, 500);
        uint256 quoted = Math.mulDiv(per, rate, 1e18);
        (uint256 amountIn, uint256 q, uint256 floorOut) = vault.previewStack(id, bps);
        assertEq(amountIn, per);
        assertEq(q, quoted);
        assertEq(floorOut, Math.mulDiv(quoted, 10000 - bps, 10000), "floor math, rounded down");
        assertLe(floorOut, quoted);
    }

    /// Floor math is exact for huge quotes where quoted*multiplier would overflow a naive implementation.
    function testFuzz_FloorMathHugeQuote(uint256 quoted, uint16 bps) public {
        quoted = bound(quoted, 1, type(uint256).max);
        bps = uint16(bound(bps, 0, 500));
        StubRouter sr = new StubRouter(address(wbnb));
        StackVault v = new StackVault(address(sr), address(wbnb), address(usdc), address(usdt));
        sr.setFixedQuote(quoted);
        vm.startPrank(alice);
        usdc.approve(address(v), 10e18);
        uint256 id = v.createPlan(address(usdc), 10e18, 10e18, 0, 500);
        vm.stopPrank();
        (, uint256 q, uint256 floorOut) = v.previewStack(id, bps);
        assertEq(q, quoted);
        assertEq(floorOut, Math.mulDiv(quoted, 10000 - bps, 10000));
    }

    /// An effective minimum is always max(callerMin, floor): any caller min above the quote reverts, otherwise succeeds.
    function testFuzz_CallerMinimumVersusQuote(uint256 minOut, uint16 bps) public {
        bps = uint16(bound(bps, 0, 500));
        uint256 per = 100e18;
        uint256 quoted = per * RATE / 1e18;
        minOut = bound(minOut, 0, quoted * 2);
        uint256 id = _create(alice, address(usdc), per, per, 0, 500);
        if (minOut > quoted) vm.expectRevert();
        vm.prank(alice);
        vault.stack(id, bps, minOut, block.timestamp + 1);
        if (minOut <= quoted) assertEq(alice.balance, quoted);
    }

    /// Non-owners can never stack or withdraw, whatever the plan id.
    function testFuzz_NonOwnerAlwaysRejected(address caller) public {
        vm.assume(caller != alice);
        uint256 id = _create(alice, address(usdc), 100e18, 10e18, 0, 100);
        vm.startPrank(caller);
        vm.expectRevert(StackVault.NotPlanOwner.selector);
        vault.stack(id, 0, 0, block.timestamp + 1);
        vm.expectRevert(StackVault.NotPlanOwner.selector);
        vault.withdrawRemaining(id);
        vm.stopPrank();
        assertEq(vault.getPlan(id).remaining, 100e18);
    }
}

// forge-lint: disable-end(unsafe-typecast, block-timestamp)
