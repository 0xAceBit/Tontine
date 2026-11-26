// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {V3Base} from "./helpers/V3Base.sol";
import {StackVault} from "../../StackVault.sol";
import {MockRouter} from "../../mocks/MockRouter.sol";

contract StackVaultStackTest is V3Base {
    uint256 internal constant TOTAL = 250e18;
    uint256 internal constant PER = 100e18;

    function _quote(uint256 amt) internal pure returns (uint256) {
        return amt * RATE / 1e18;
    }

    function _plan(uint32 interval, uint16 bps) internal returns (uint256) {
        return _create(alice, address(usdc), TOTAL, PER, interval, bps);
    }

    // ---------- happy path ----------

    function test_FirstStackIsImmediateAndPaysOwnerInBnb() public {
        uint256 id = _plan(1 days, 100);
        uint256 bnbBefore = alice.balance;
        uint256 vaultTok = usdc.balanceOf(address(vault));
        uint256 routerBnb = address(router).balance;
        uint256 dl = block.timestamp + 1 hours;

        vm.expectEmit(true, true, false, true, address(vault));
        emit StackVault.Stacked(id, alice, PER, _quote(PER), TOTAL - PER);
        vm.prank(alice);
        vault.stack(id, 100, 0, dl);

        assertEq(alice.balance - bnbBefore, _quote(PER), "owner got BNB");
        assertEq(routerBnb - address(router).balance, _quote(PER));
        assertEq(vaultTok - usdc.balanceOf(address(vault)), PER, "vault tokens fall by exactly amountIn");
        assertEq(usdc.balanceOf(address(router)), PER, "router received the tokens");
        StackVault.Plan memory p = vault.getPlan(id);
        assertEq(p.remaining, TOTAL - PER);
        assertEq(p.lastStackedAt, block.timestamp);
        _assertClean();
    }

    function test_StackUsdt() public {
        uint256 id = _create(bob, address(usdt), TOTAL, PER, 0, 50);
        uint256 b = bob.balance;
        _stack(bob, id);
        assertEq(bob.balance - b, _quote(PER));
        assertEq(usdt.balanceOf(address(vault)), TOTAL - PER);
        _assertClean();
    }

    function test_CallerCanStackWithZeroSlippage() public {
        uint256 id = _plan(0, 100);
        vm.prank(alice);
        vault.stack(id, 0, 0, block.timestamp);
        assertEq(vault.getPlan(id).remaining, TOTAL - PER);
    }

    // ---------- interval ----------

    function test_IntervalEnforcedWithExactBoundary() public {
        uint256 id = _plan(1 days, 100);
        _stack(alice, id);
        uint256 nextAt = T0 + 1 days;

        vm.warp(nextAt - 1);
        vm.expectRevert(abi.encodeWithSelector(StackVault.IntervalNotElapsed.selector, nextAt));
        vm.prank(alice);
        vault.stack(id, 0, 0, block.timestamp + 1);

        vm.warp(nextAt); // exactly lastStackedAt + minInterval is allowed
        _stack(alice, id);
        assertEq(vault.getPlan(id).remaining, TOTAL - 2 * PER);
        assertEq(vault.getPlan(id).lastStackedAt, nextAt);
    }

    function test_IntervalMeasuredFromLastStackNotFromSchedule() public {
        uint256 id = _plan(1 days, 100);
        _stack(alice, id);
        vm.warp(T0 + 3 days); // late stack
        _stack(alice, id);
        vm.warp(T0 + 3 days + 1 days - 1);
        vm.expectRevert(abi.encodeWithSelector(StackVault.IntervalNotElapsed.selector, T0 + 4 days));
        vm.prank(alice);
        vault.stack(id, 0, 0, block.timestamp + 1);
    }

    function test_ZeroIntervalAllowsBackToBackStacks() public {
        uint256 id = _plan(0, 100);
        _stack(alice, id);
        _stack(alice, id);
        assertEq(vault.getPlan(id).remaining, TOTAL - 2 * PER);
    }

    function test_IntervalIsPerPlan() public {
        uint256 a = _plan(1 days, 100);
        uint256 b = _create(alice, address(usdc), TOTAL, PER, 1 days, 100);
        _stack(alice, a);
        _stack(alice, b); // plan b unaffected by plan a's interval
        assertEq(vault.getPlan(b).remaining, TOTAL - PER);
    }

    function test_MaxIntervalBoundary() public {
        uint256 id = _plan(365 days, 100);
        _stack(alice, id);
        vm.warp(T0 + 365 days - 1);
        vm.expectRevert(abi.encodeWithSelector(StackVault.IntervalNotElapsed.selector, T0 + 365 days));
        vm.prank(alice);
        vault.stack(id, 0, 0, block.timestamp + 1);
        vm.warp(T0 + 365 days);
        _stack(alice, id);
    }

    // ---------- slippage / deadline ----------

    function test_SlippageAbovePlanCapReverts() public {
        uint256 id = _plan(0, 100);
        vm.expectRevert(abi.encodeWithSelector(StackVault.SlippageTooHigh.selector, 101, 100));
        vm.prank(alice);
        vault.stack(id, 101, 0, block.timestamp + 1);
        vm.expectRevert(abi.encodeWithSelector(StackVault.SlippageTooHigh.selector, 10000, 100));
        vm.prank(alice);
        vault.stack(id, 10000, 0, block.timestamp + 1);
        vm.prank(alice);
        vault.stack(id, 100, 0, block.timestamp + 1); // equal to cap is fine
    }

    function test_DeadlinePassedReverts() public {
        uint256 id = _plan(0, 100);
        vm.expectRevert(StackVault.DeadlinePassed.selector);
        vm.prank(alice);
        vault.stack(id, 0, 0, block.timestamp - 1);
        assertEq(vault.getPlan(id).remaining, TOTAL);
    }

    function test_DeadlineEqualToNowIsAccepted() public {
        uint256 id = _plan(0, 100);
        vm.prank(alice);
        vault.stack(id, 0, 0, block.timestamp);
        assertEq(vault.getPlan(id).remaining, TOTAL - PER);
    }

    // ---------- minimum enforcement ----------

    function _expectSwapCall(uint256 id, uint256 amountIn, uint256 minOut, uint256 dl) internal {
        id; // silence
        vm.expectCall(
            address(router),
            abi.encodeCall(MockRouter.swapExactTokensForETH, (amountIn, minOut, _path(address(usdc)), alice, dl))
        );
    }

    function test_CallerMinimumAboveFloorIsWhatRouterReceives() public {
        uint256 id = _plan(0, 100);
        uint256 quoted = _quote(PER);
        uint256 floorOut = quoted * 9900 / 10000;
        uint256 minOut = floorOut + 12345;
        assertLt(minOut, quoted);
        uint256 dl = block.timestamp + 1 hours;
        _expectSwapCall(id, PER, minOut, dl);
        vm.prank(alice);
        vault.stack(id, 100, minOut, dl);
    }

    function test_QuoteFloorUsedWhenCallerMinimumLowerOrZero() public {
        uint256 id = _create(alice, address(usdc), 1000e18, PER, 0, 100);
        uint256 quoted = _quote(PER);
        uint256 floorOut = quoted * 9900 / 10000;
        uint256 dl = block.timestamp + 1 hours;
        _expectSwapCall(id, PER, floorOut, dl);
        vm.prank(alice);
        vault.stack(id, 100, floorOut - 1, dl); // lower than floor
        _expectSwapCall(id, PER, floorOut, dl);
        vm.prank(alice);
        vault.stack(id, 100, 0, dl); // zero
        _expectSwapCall(id, PER, quoted, dl); // zero slippage -> floor == quote
        vm.prank(alice);
        vault.stack(id, 0, 1, dl);
    }

    function test_CallerMinimumAboveAchievableOutputRevertsInRouter() public {
        uint256 id = _plan(0, 100);
        vm.expectRevert(MockRouter.InsufficientOutput.selector);
        vm.prank(alice);
        vault.stack(id, 100, _quote(PER) + 1, block.timestamp + 1);
        assertEq(vault.getPlan(id).remaining, TOTAL, "rolled back");
        assertEq(vault.getPlan(id).lastStackedAt, 0);
    }

    function test_CallerMinimumEqualToQuoteSucceeds() public {
        uint256 id = _plan(0, 100);
        vm.prank(alice);
        vault.stack(id, 100, _quote(PER), block.timestamp + 1);
        assertEq(alice.balance, _quote(PER));
    }

    function test_AmountOutZeroWhenQuoteIsZero() public {
        uint256 id = _plan(0, 100);
        router.setRate(0);
        vm.expectRevert(StackVault.AmountOutZero.selector);
        vm.prank(alice);
        vault.stack(id, 100, 0, block.timestamp + 1);
    }

    function test_AmountOutZeroForDustInstallment() public {
        // 1 wei of token at 2e15 rate quotes 0 native
        uint256 id = _create(alice, address(usdc), 3, 1, 0, 100);
        vm.expectRevert(StackVault.AmountOutZero.selector);
        vm.prank(alice);
        vault.stack(id, 0, 0, block.timestamp + 1);
        assertEq(vault.getPlan(id).remaining, 3);
    }

    function test_CallerMinimumRescuesZeroQuoteOnlyViaRouter() public {
        uint256 id = _plan(0, 100);
        router.setRate(0);
        vm.expectRevert(MockRouter.InsufficientOutput.selector);
        vm.prank(alice);
        vault.stack(id, 100, 1, block.timestamp + 1);
    }

    // ---------- budget ----------

    function test_LastPartialInstallmentUsesRemaining() public {
        uint256 id = _plan(0, 100);
        uint256 b0 = usdc.balanceOf(address(vault));
        _stack(alice, id);
        _assertClean();
        _stack(alice, id);
        _assertClean();
        assertEq(vault.getPlan(id).remaining, 50e18);
        uint256 bnb = alice.balance;
        vm.expectEmit(true, true, false, true, address(vault));
        emit StackVault.Stacked(id, alice, 50e18, _quote(50e18), 0);
        _stack(alice, id);
        _assertClean();
        assertEq(alice.balance - bnb, _quote(50e18));
        assertEq(vault.getPlan(id).remaining, 0);
        assertEq(b0 - usdc.balanceOf(address(vault)), TOTAL);
        assertEq(usdc.balanceOf(address(vault)), 0);
    }

    function test_ExhaustedPlanReverts() public {
        uint256 id = _create(alice, address(usdc), PER, PER, 0, 100);
        _stack(alice, id);
        vm.expectRevert(StackVault.NothingToStack.selector);
        vm.prank(alice);
        vault.stack(id, 0, 0, block.timestamp + 1);
    }

    function test_StackAfterWithdrawReverts() public {
        uint256 id = _plan(0, 100);
        vm.prank(alice);
        vault.withdrawRemaining(id);
        vm.expectRevert(StackVault.NothingToStack.selector);
        vm.prank(alice);
        vault.stack(id, 0, 0, block.timestamp + 1);
    }

    function test_StackDoesNotTouchOtherPlans() public {
        uint256 a = _plan(0, 100);
        uint256 b = _create(bob, address(usdc), TOTAL, PER, 0, 100);
        _stack(alice, a);
        assertEq(vault.getPlan(b).remaining, TOTAL);
        assertEq(vault.getPlan(b).lastStackedAt, 0);
        assertEq(bob.balance, 0);
        assertEq(usdc.balanceOf(address(vault)), 2 * TOTAL - PER);
    }

    // ---------- access ----------

    function test_OnlyOwnerCanStack() public {
        uint256 id = _plan(0, 100);
        address[4] memory callers = [bob, carol, mallory, address(this)];
        for (uint256 i; i < callers.length; ++i) {
            vm.expectRevert(StackVault.NotPlanOwner.selector);
            vm.prank(callers[i]);
            vault.stack(id, 0, 0, block.timestamp + 1);
        }
        assertEq(vault.getPlan(id).remaining, TOTAL);
        assertEq(mallory.balance, 0);
    }

    function test_StackOtherUsersPlanIdReverts() public {
        _plan(0, 100); // id 1 -> alice
        uint256 bobId = _create(bob, address(usdt), TOTAL, PER, 0, 100); // id 2 -> bob
        vm.expectRevert(StackVault.NotPlanOwner.selector);
        vm.prank(alice);
        vault.stack(bobId, 0, 0, block.timestamp + 1);
    }

    function test_StackUnknownPlanReverts() public {
        _plan(0, 100);
        uint256[3] memory ids = [uint256(0), 2, type(uint256).max];
        for (uint256 i; i < ids.length; ++i) {
            vm.expectRevert(StackVault.PlanNotFound.selector);
            vm.prank(alice);
            vault.stack(ids[i], 0, 0, block.timestamp + 1);
        }
    }

    // ---------- time overflow ----------

    function test_TimestampOverflowReverts() public {
        uint256 id = _plan(0, 100);
        vm.warp(uint256(type(uint40).max) + 1);
        vm.expectRevert(StackVault.TimestampOverflow.selector);
        vm.prank(alice);
        vault.stack(id, 0, 0, type(uint256).max);
        vm.warp(uint256(type(uint40).max));
        vm.prank(alice);
        vault.stack(id, 0, 0, type(uint256).max); // still representable
        assertEq(vault.getPlan(id).lastStackedAt, type(uint40).max);
    }
}

// forge-lint: disable-end(unsafe-typecast, block-timestamp)
