// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {V3Base} from "./helpers/V3Base.sol";
import {StackVault} from "../../StackVault.sol";

contract StackVaultWithdrawTest is V3Base {
    uint256 internal constant TOTAL = 500e18;
    uint256 internal constant PER = 100e18;

    function _w(address who, uint256 id) internal {
        vm.prank(who);
        vault.withdrawRemaining(id);
    }

    function test_WithdrawRightAfterCreationReturnsEverything() public {
        uint256 before = usdc.balanceOf(alice);
        uint256 id = _create(alice, address(usdc), TOTAL, PER, 30 days, 100);
        vm.expectEmit(true, true, false, true, address(vault));
        emit StackVault.Withdrawn(id, alice, TOTAL);
        _w(alice, id);
        assertEq(usdc.balanceOf(alice), before, "full refund");
        assertEq(usdc.balanceOf(address(vault)), 0);
        assertEq(vault.getPlan(id).remaining, 0);
    }

    function test_WithdrawMidPlanReturnsExactRemaining() public {
        uint256 id = _create(alice, address(usdt), TOTAL, PER, 1 days, 100);
        _stack(alice, id);
        // still inside the interval: withdraw is not gated by it
        uint256 balBefore = usdt.balanceOf(alice);
        _w(alice, id);
        assertEq(usdt.balanceOf(alice) - balBefore, TOTAL - PER);
        assertEq(usdt.balanceOf(address(vault)), 0);
        _assertClean();
    }

    function test_WithdrawAfterPartialLastInstallment() public {
        uint256 id = _create(alice, address(usdc), 250e18, PER, 0, 100);
        _stack(alice, id);
        _stack(alice, id);
        uint256 b = usdc.balanceOf(alice);
        _w(alice, id);
        assertEq(usdc.balanceOf(alice) - b, 50e18);
    }

    function test_SecondWithdrawReverts() public {
        uint256 id = _create(alice, address(usdc), TOTAL, PER, 1 days, 100);
        _w(alice, id);
        vm.expectRevert(StackVault.NothingToWithdraw.selector);
        _w(alice, id);
    }

    function test_ExhaustedPlanCannotWithdraw() public {
        uint256 id = _create(alice, address(usdc), PER, PER, 0, 100);
        _stack(alice, id);
        vm.expectRevert(StackVault.NothingToWithdraw.selector);
        _w(alice, id);
    }

    function test_WithdrawDoesNotAffectOtherPlans() public {
        uint256 a = _create(alice, address(usdc), TOTAL, PER, 0, 100);
        uint256 b = _create(bob, address(usdc), TOTAL, PER, 0, 100);
        _w(alice, a);
        assertEq(vault.getPlan(b).remaining, TOTAL);
        assertEq(usdc.balanceOf(address(vault)), TOTAL);
        _stack(bob, b);
    }

    function test_WithdrawnPlanRecordRemains() public {
        uint256 id = _create(alice, address(usdc), TOTAL, PER, 1 days, 77);
        _w(alice, id);
        StackVault.Plan memory p = vault.getPlan(id);
        assertEq(p.owner, alice);
        assertEq(p.maxSlippageBps, 77);
        assertEq(vault.nextStackAt(id), 0);
    }

    function test_OnlyOwnerCanWithdraw() public {
        uint256 id = _create(alice, address(usdc), TOTAL, PER, 1 days, 100);
        address[5] memory callers = [bob, carol, mallory, address(this), address(vault)];
        for (uint256 i; i < callers.length; ++i) {
            vm.expectRevert(StackVault.NotPlanOwner.selector);
            _w(callers[i], id);
        }
        assertEq(vault.getPlan(id).remaining, TOTAL);
        assertEq(usdc.balanceOf(address(vault)), TOTAL);
    }

    function test_WithdrawOtherUsersPlanIdReverts() public {
        uint256 a = _create(alice, address(usdc), TOTAL, PER, 0, 100);
        uint256 b = _create(bob, address(usdt), TOTAL, PER, 0, 100);
        vm.expectRevert(StackVault.NotPlanOwner.selector);
        _w(alice, b);
        vm.expectRevert(StackVault.NotPlanOwner.selector);
        _w(bob, a);
    }

    function test_WithdrawUnknownPlanReverts() public {
        _create(alice, address(usdc), TOTAL, PER, 0, 100);
        uint256[3] memory ids = [uint256(0), 2, type(uint256).max];
        for (uint256 i; i < ids.length; ++i) {
            vm.expectRevert(StackVault.PlanNotFound.selector);
            _w(alice, ids[i]);
        }
    }

    function test_NonOwnerStackAndWithdrawAfterOwnerActivity() public {
        uint256 id = _create(alice, address(usdc), TOTAL, PER, 0, 100);
        _stack(alice, id);
        vm.expectRevert(StackVault.NotPlanOwner.selector);
        _stack(mallory, id);
        vm.expectRevert(StackVault.NotPlanOwner.selector);
        _w(mallory, id);
        assertEq(mallory.balance, 0);
        assertEq(usdc.balanceOf(mallory), FUNDS);
    }
}

// forge-lint: disable-end(unsafe-typecast, block-timestamp)
