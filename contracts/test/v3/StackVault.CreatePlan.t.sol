// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {V3Base} from "./helpers/V3Base.sol";
import {QuirkToken, StubRouter} from "./helpers/V3Stubs.sol";
import {StackVault} from "../../StackVault.sol";
import {MockStable} from "../../mocks/MockStable.sol";

contract StackVaultCreatePlanTest is V3Base {
    uint256 internal constant TOTAL = 500e18;
    uint256 internal constant PER = 100e18;

    function _approve(address who, address token, uint256 amt) internal {
        vm.prank(who);
        MockStable(token).approve(address(vault), amt);
    }

    function test_CreatePlanStoresPlanAndPullsBudget() public {
        uint256 before = usdc.balanceOf(alice);
        uint256 id = _create(alice, address(usdc), TOTAL, PER, 1 days, 250);
        assertEq(id, 1);
        assertEq(vault.planCount(), 1);
        StackVault.Plan memory p = vault.getPlan(id);
        assertEq(p.owner, alice);
        assertEq(p.token, address(usdc));
        assertEq(p.remaining, TOTAL);
        assertEq(p.perBuyAmount, PER);
        assertEq(p.minIntervalSeconds, 1 days);
        assertEq(p.maxSlippageBps, 250);
        assertEq(p.lastStackedAt, 0);
        assertEq(usdc.balanceOf(address(vault)), TOTAL);
        assertEq(usdc.balanceOf(alice), before - TOTAL);
        assertEq(usdc.allowance(alice, address(vault)), 0, "allowance fully consumed");
    }

    function test_CreatePlanEmitsEvent() public {
        _approve(alice, address(usdt), TOTAL);
        vm.expectEmit(true, true, true, true, address(vault));
        emit StackVault.PlanCreated(1, alice, address(usdt), TOTAL, PER, 3600, 100);
        vm.prank(alice);
        vault.createPlan(address(usdt), TOTAL, PER, 3600, 100);
    }

    function test_PlanIdsIncrementAndPlansAreIndependent() public {
        uint256 a = _create(alice, address(usdc), TOTAL, PER, 0, 100);
        uint256 b = _create(bob, address(usdt), 7e18, 7e18, 5, 500);
        uint256 c = _create(alice, address(usdt), 9e18, 3e18, 9, 1);
        assertEq(a, 1);
        assertEq(b, 2);
        assertEq(c, 3);
        assertEq(vault.getPlan(b).owner, bob);
        assertEq(vault.getPlan(b).token, address(usdt));
        assertEq(usdc.balanceOf(address(vault)), TOTAL);
        assertEq(usdt.balanceOf(address(vault)), 7e18 + 9e18);
    }

    function test_PerBuyEqualToTotalAllowed() public {
        uint256 id = _create(alice, address(usdc), PER, PER, 0, 100);
        assertEq(vault.getPlan(id).remaining, PER);
    }

    // ---------- exact allowance ----------

    function test_OversizedAllowanceReverts() public {
        _approve(alice, address(usdc), TOTAL + 1);
        vm.expectRevert(abi.encodeWithSelector(StackVault.AllowanceNotExact.selector, TOTAL, TOTAL + 1));
        vm.prank(alice);
        vault.createPlan(address(usdc), TOTAL, PER, 1 days, 100);
        assertEq(vault.planCount(), 0, "rolled back");
    }

    function test_UnlimitedAllowanceReverts() public {
        _approve(alice, address(usdc), type(uint256).max);
        vm.expectRevert(abi.encodeWithSelector(StackVault.AllowanceNotExact.selector, TOTAL, type(uint256).max));
        vm.prank(alice);
        vault.createPlan(address(usdc), TOTAL, PER, 1 days, 100);
    }

    function test_ZeroAllowanceReverts() public {
        vm.expectRevert(abi.encodeWithSelector(StackVault.AllowanceNotExact.selector, TOTAL, 0));
        vm.prank(alice);
        vault.createPlan(address(usdc), TOTAL, PER, 1 days, 100);
    }

    function test_UndersizedAllowanceReverts() public {
        _approve(alice, address(usdt), TOTAL - 1);
        vm.expectRevert(abi.encodeWithSelector(StackVault.AllowanceNotExact.selector, TOTAL, TOTAL - 1));
        vm.prank(alice);
        vault.createPlan(address(usdt), TOTAL, PER, 1 days, 100);
    }

    function test_AllowanceToOtherTokenDoesNotCount() public {
        _approve(alice, address(usdt), TOTAL);
        vm.expectRevert(abi.encodeWithSelector(StackVault.AllowanceNotExact.selector, TOTAL, 0));
        vm.prank(alice);
        vault.createPlan(address(usdc), TOTAL, PER, 1 days, 100);
    }

    function test_InsufficientBalanceRevertsAtomically() public {
        address poor = makeAddr("poor");
        usdc.mint(poor, TOTAL - 1);
        vm.startPrank(poor);
        usdc.approve(address(vault), TOTAL);
        vm.expectRevert();
        vault.createPlan(address(usdc), TOTAL, PER, 1 days, 100);
        vm.stopPrank();
        assertEq(vault.planCount(), 0);
        assertEq(usdc.balanceOf(address(vault)), 0);
    }

    // ---------- hostile tokens (separate vault, stub router) ----------

    function _quirkVault() internal returns (StackVault v, QuirkToken q) {
        q = new QuirkToken();
        StubRouter sr = new StubRouter(address(wbnb));
        v = new StackVault(address(sr), address(wbnb), address(q), address(usdt));
        q.mint(alice, 1_000e18);
    }

    function test_FeeOnTransferTokenRejected() public {
        (StackVault v, QuirkToken q) = _quirkVault();
        q.setReceiveFeeBps(100);
        vm.startPrank(alice);
        q.approve(address(v), TOTAL);
        vm.expectRevert(StackVault.InexactTransfer.selector);
        v.createPlan(address(q), TOTAL, PER, 1 days, 100);
        vm.stopPrank();
        assertEq(v.planCount(), 0);
        assertEq(q.balanceOf(address(v)), 0);
    }

    function test_TokenThatDoesNotConsumeAllowanceRejected() public {
        (StackVault v, QuirkToken q) = _quirkVault();
        q.setFreeAllowance(true);
        vm.startPrank(alice);
        q.approve(address(v), TOTAL);
        vm.expectRevert(abi.encodeWithSelector(StackVault.AllowanceNotExact.selector, 0, TOTAL));
        v.createPlan(address(q), TOTAL, PER, 1 days, 100);
        vm.stopPrank();
    }

    // ---------- InvalidParameters bounds ----------

    function _expectInvalid(uint256 total, uint256 per, uint32 interval, uint16 bps) internal {
        vm.expectRevert(StackVault.InvalidParameters.selector);
        vm.prank(alice);
        vault.createPlan(address(usdc), total, per, interval, bps);
    }

    function test_InvalidZeroBudget() public {
        _expectInvalid(0, PER, 1 days, 100);
        _expectInvalid(0, 0, 1 days, 100);
    }

    function test_InvalidZeroPerBuy() public {
        _expectInvalid(TOTAL, 0, 1 days, 100);
    }

    function test_InvalidPerBuyAboveTotal() public {
        _expectInvalid(TOTAL, TOTAL + 1, 1 days, 100);
    }

    function test_InvalidTotalAboveUint128() public {
        _expectInvalid(uint256(type(uint128).max) + 1, PER, 1 days, 100);
        _expectInvalid(type(uint256).max, type(uint256).max, 1 days, 100);
    }

    function test_Uint128MaxBudgetAccepted() public {
        usdc.mint(alice, type(uint128).max);
        uint256 id = _create(alice, address(usdc), type(uint128).max, type(uint128).max, 0, 100);
        assertEq(vault.getPlan(id).remaining, type(uint128).max);
    }

    function test_IntervalBounds() public {
        _expectInvalid(TOTAL, PER, 365 days + 1, 100);
        _expectInvalid(TOTAL, PER, type(uint32).max, 100);
        uint256 id = _create(alice, address(usdc), TOTAL, PER, 365 days, 100);
        assertEq(vault.getPlan(id).minIntervalSeconds, 365 days);
        id = _create(alice, address(usdc), TOTAL, PER, 0, 100);
        assertEq(vault.getPlan(id).minIntervalSeconds, 0);
    }

    function test_SlippageCapBounds() public {
        _expectInvalid(TOTAL, PER, 1 days, 0);
        _expectInvalid(TOTAL, PER, 1 days, 501);
        _expectInvalid(TOTAL, PER, 1 days, type(uint16).max);
        uint256 id = _create(alice, address(usdc), TOTAL, PER, 1 days, 1);
        assertEq(vault.getPlan(id).maxSlippageBps, 1);
        id = _create(alice, address(usdc), TOTAL, PER, 1 days, 500);
        assertEq(vault.getPlan(id).maxSlippageBps, 500);
    }

    function test_TokenNotAllowed() public {
        MockStable other = new MockStable();
        other.mint(alice, TOTAL);
        vm.startPrank(alice);
        other.approve(address(vault), TOTAL);
        vm.expectRevert(abi.encodeWithSelector(StackVault.TokenNotAllowed.selector, address(other)));
        vault.createPlan(address(other), TOTAL, PER, 1 days, 100);
        vm.expectRevert(abi.encodeWithSelector(StackVault.TokenNotAllowed.selector, address(0)));
        vault.createPlan(address(0), TOTAL, PER, 1 days, 100);
        vm.expectRevert(abi.encodeWithSelector(StackVault.TokenNotAllowed.selector, address(wbnb)));
        vault.createPlan(address(wbnb), TOTAL, PER, 1 days, 100);
        // token check precedes parameter validation
        vm.expectRevert(abi.encodeWithSelector(StackVault.TokenNotAllowed.selector, address(other)));
        vault.createPlan(address(other), 0, 0, 0, 0);
        vm.stopPrank();
    }
}

// forge-lint: disable-end(unsafe-typecast, block-timestamp)
