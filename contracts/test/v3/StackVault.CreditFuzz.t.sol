// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {V3Base} from "./helpers/V3Base.sol";
import {StackVault} from "../../StackVault.sol";

contract StackVaultCreditFuzzTest is V3Base {
    function testFuzz_BnbAccumulatesAndRefundsExactly(uint256 a, uint256 b) public {
        a = bound(a, 0, 1e24);
        b = bound(b, 0, 1e24);
        vm.deal(alice, a + b);
        vm.startPrank(alice);
        (bool ok,) = address(vault).call{value: a}("");
        assertTrue(ok);
        (ok,) = address(vault).call{value: b}("");
        assertTrue(ok);
        assertEq(vault.bnbCredit(alice), a + b);
        assertEq(address(vault).balance, a + b);
        if (a + b == 0) {
            vm.expectRevert(StackVault.NothingToRefund.selector);
            vault.refundBnb();
        } else {
            vault.refundBnb();
            assertEq(alice.balance, a + b);
            assertEq(address(vault).balance, 0);
        }
        vm.stopPrank();
    }

    function testFuzz_TokenRoundTrip(uint256 amt, bool useUsdt) public {
        amt = bound(amt, 1, FUNDS);
        address token = useUsdt ? address(usdt) : address(usdc);
        uint256 before_ = IERC20(token).balanceOf(alice);
        vm.startPrank(alice);
        IERC20(token).approve(address(vault), amt);
        vault.depositToken(token, amt);
        assertEq(vault.tokenCredit(alice, token), amt);
        assertEq(IERC20(token).balanceOf(address(vault)), amt);
        vault.refundToken(token);
        vm.stopPrank();
        assertEq(IERC20(token).balanceOf(alice), before_, "round trip is lossless");
        assertEq(IERC20(token).balanceOf(address(vault)), 0);
        assertEq(IERC20(token).allowance(alice, address(vault)), 0);
    }

    function testFuzz_AnyNonExactAllowanceReverts(uint256 amt, uint256 allowance_) public {
        amt = bound(amt, 1, FUNDS);
        vm.assume(allowance_ != amt);
        vm.startPrank(alice);
        usdc.approve(address(vault), allowance_);
        vm.expectRevert(abi.encodeWithSelector(StackVault.AllowanceNotExact.selector, amt, allowance_));
        vault.depositToken(address(usdc), amt);
        vm.stopPrank();
        assertEq(vault.tokenCredit(alice, address(usdc)), 0);
    }

    function testFuzz_OnlyTheCreditHolderCanRefund(address caller, uint256 bnbAmt, uint256 tokAmt) public {
        vm.assume(caller != alice && caller != address(0) && caller != address(vault));
        bnbAmt = bound(bnbAmt, 1, 1e24);
        tokAmt = bound(tokAmt, 1, 1e27);
        vm.deal(alice, bnbAmt);
        vm.startPrank(alice);
        (bool ok,) = address(vault).call{value: bnbAmt}("");
        assertTrue(ok);
        usdc.approve(address(vault), tokAmt);
        vault.depositToken(address(usdc), tokAmt);
        vm.stopPrank();
        vm.startPrank(caller);
        vm.expectRevert(StackVault.NothingToRefund.selector);
        vault.refundBnb();
        vm.expectRevert(StackVault.NothingToRefund.selector);
        vault.refundToken(address(usdc));
        vm.stopPrank();
        assertEq(vault.bnbCredit(alice), bnbAmt);
        assertEq(vault.tokenCredit(alice, address(usdc)), tokAmt);
    }

    function testFuzz_SurplusIsNeverRefunded(uint256 credit, uint256 forced, uint256 stray) public {
        credit = bound(credit, 1, 1e24);
        forced = bound(forced, 0, 1e24);
        stray = bound(stray, 0, 1e27);
        vm.deal(alice, credit);
        vm.prank(alice);
        (bool ok,) = address(vault).call{value: credit}("");
        assertTrue(ok);
        vm.deal(address(vault), address(vault).balance + forced);
        usdc.mint(address(vault), stray);
        uint256 before_ = alice.balance;
        vm.prank(alice);
        vault.refundBnb();
        assertEq(alice.balance - before_, credit);
        assertEq(address(vault).balance, forced);
        assertEq(usdc.balanceOf(address(vault)), stray);
        vm.prank(alice);
        vm.expectRevert(StackVault.NothingToRefund.selector);
        vault.refundToken(address(usdc));
    }

    function testFuzz_CreditsAndPlanAreIndependent(uint256 credit, uint256 budget, uint256 per) public {
        credit = bound(credit, 1, 1e27);
        budget = bound(budget, 1e6, 1e27);
        per = bound(per, 1e3, budget);
        vm.startPrank(alice);
        usdc.approve(address(vault), credit);
        vault.depositToken(address(usdc), credit);
        vm.stopPrank();
        uint256 id = _create(alice, address(usdc), budget, per, 0, 100);
        _stack(alice, id);
        uint256 spent = per < budget ? per : budget;
        assertEq(vault.getPlan(id).remaining, budget - spent);
        assertEq(vault.tokenCredit(alice, address(usdc)), credit);
        assertEq(usdc.balanceOf(address(vault)), credit + budget - spent);
        uint256 before_ = usdc.balanceOf(alice);
        vm.startPrank(alice);
        vault.refundToken(address(usdc));
        assertEq(usdc.balanceOf(alice) - before_, credit);
        if (budget - spent > 0) vault.withdrawRemaining(id);
        vm.stopPrank();
        assertEq(usdc.balanceOf(address(vault)), 0);
    }
}

// forge-lint: disable-end(unsafe-typecast, block-timestamp)
