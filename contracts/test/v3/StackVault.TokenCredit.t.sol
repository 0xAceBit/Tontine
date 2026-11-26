// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {V3Base} from "./helpers/V3Base.sol";
import {QuirkToken} from "./helpers/V3Stubs.sol";
import {CreditActor} from "./helpers/V3CreditActors.sol";
import {StackVault} from "../../StackVault.sol";
import {MockStable} from "../../mocks/MockStable.sol";

/// depositToken / refundToken behaviour.
contract StackVaultTokenCreditTest is V3Base {
    uint256 internal constant AMT = 500e18;

    function _approve(address who, address token, uint256 amt) internal {
        vm.prank(who);
        IERC20(token).approve(address(vault), amt);
    }

    function _deposit(address who, address token, uint256 amt) internal {
        _approve(who, token, amt);
        vm.prank(who);
        vault.depositToken(token, amt);
    }

    // ---------- depositToken happy path ----------

    function test_DepositCreditsCallerPullsExactlyAndEmits() public {
        _approve(alice, address(usdc), AMT);
        uint256 before_ = usdc.balanceOf(alice);
        vm.expectEmit(true, true, false, true, address(vault));
        emit StackVault.TokenDeposited(alice, address(usdc), AMT);
        vm.prank(alice);
        vault.depositToken(address(usdc), AMT);
        assertEq(vault.tokenCredit(alice, address(usdc)), AMT);
        assertEq(before_ - usdc.balanceOf(alice), AMT);
        assertEq(usdc.balanceOf(address(vault)), AMT);
        assertEq(usdc.allowance(alice, address(vault)), 0, "allowance fully consumed");
        assertEq(vault.tokenCredit(alice, address(usdt)), 0, "other token untouched");
        assertEq(vault.tokenCredit(bob, address(usdc)), 0, "other account untouched");
        assertEq(vault.planCount(), 0, "no plan created");
    }

    function test_DepositBothTokensAndAccumulate() public {
        _deposit(alice, address(usdc), 100e18);
        _deposit(alice, address(usdc), 50e18);
        _deposit(alice, address(usdt), 7e18);
        _deposit(bob, address(usdc), 1e18);
        assertEq(vault.tokenCredit(alice, address(usdc)), 150e18);
        assertEq(vault.tokenCredit(alice, address(usdt)), 7e18);
        assertEq(vault.tokenCredit(bob, address(usdc)), 1e18);
        assertEq(usdc.balanceOf(address(vault)), 151e18);
        assertEq(usdt.balanceOf(address(vault)), 7e18);
    }

    function test_DepositUint128MaxBoundaryAccepted() public {
        usdc.mint(alice, type(uint128).max);
        _deposit(alice, address(usdc), type(uint128).max);
        assertEq(vault.tokenCredit(alice, address(usdc)), type(uint128).max);
    }

    // ---------- depositToken reverts ----------

    function _expectAllowance(uint256 required, uint256 actual) internal {
        vm.expectRevert(abi.encodeWithSelector(StackVault.AllowanceNotExact.selector, required, actual));
    }

    function _assertNoCredit(address who, address token) internal view {
        assertEq(vault.tokenCredit(who, token), 0);
        assertEq(IERC20(token).balanceOf(address(vault)), 0);
    }

    function test_OversizedAllowanceReverts() public {
        _approve(alice, address(usdc), AMT + 1);
        _expectAllowance(AMT, AMT + 1);
        vm.prank(alice);
        vault.depositToken(address(usdc), AMT);
        _assertNoCredit(alice, address(usdc));
    }

    function test_UnlimitedAllowanceReverts() public {
        _approve(alice, address(usdc), type(uint256).max);
        _expectAllowance(AMT, type(uint256).max);
        vm.prank(alice);
        vault.depositToken(address(usdc), AMT);
        _assertNoCredit(alice, address(usdc));
    }

    function test_ZeroAllowanceReverts() public {
        _expectAllowance(AMT, 0);
        vm.prank(alice);
        vault.depositToken(address(usdt), AMT);
        _assertNoCredit(alice, address(usdt));
    }

    function test_UndersizedAllowanceReverts() public {
        _approve(alice, address(usdt), AMT - 1);
        _expectAllowance(AMT, AMT - 1);
        vm.prank(alice);
        vault.depositToken(address(usdt), AMT);
        _assertNoCredit(alice, address(usdt));
    }

    function test_CannotPullFromSomeoneElsesAllowance() public {
        _approve(alice, address(usdc), AMT); // alice approved, mallory calls
        uint256 aliceBal = usdc.balanceOf(alice);
        _expectAllowance(AMT, 0);
        vm.prank(mallory);
        vault.depositToken(address(usdc), AMT);
        assertEq(usdc.balanceOf(alice), aliceBal, "alice's tokens untouched");
        assertEq(usdc.allowance(alice, address(vault)), AMT);
        _assertNoCredit(mallory, address(usdc));
    }

    function test_NonAllowlistedTokenReverts() public {
        MockStable other = new MockStable();
        other.mint(alice, AMT);
        address[4] memory bad = [address(other), address(wbnb), address(0), alice];
        for (uint256 i; i < bad.length; ++i) {
            vm.expectRevert(abi.encodeWithSelector(StackVault.TokenNotAllowed.selector, bad[i]));
            vm.prank(alice);
            vault.depositToken(bad[i], AMT);
        }
        // allowlist is checked before the amount
        vm.expectRevert(abi.encodeWithSelector(StackVault.TokenNotAllowed.selector, address(other)));
        vm.prank(alice);
        vault.depositToken(address(other), 0);
        assertEq(other.balanceOf(address(vault)), 0);
    }

    function test_ZeroAmountReverts() public {
        vm.expectRevert(StackVault.InvalidParameters.selector);
        vm.prank(alice);
        vault.depositToken(address(usdc), 0);
    }

    function test_AmountAboveUint128Reverts() public {
        uint256 tooBig = uint256(type(uint128).max) + 1;
        usdc.mint(alice, tooBig);
        _approve(alice, address(usdc), tooBig);
        vm.expectRevert(StackVault.InvalidParameters.selector);
        vm.prank(alice);
        vault.depositToken(address(usdc), tooBig);
        vm.expectRevert(StackVault.InvalidParameters.selector);
        vm.prank(alice);
        vault.depositToken(address(usdc), type(uint256).max);
        assertEq(usdc.balanceOf(address(vault)), 0);
    }

    function test_InsufficientBalanceReverts() public {
        address poor = makeAddr("poor");
        _approve(poor, address(usdc), AMT);
        vm.expectRevert();
        vm.prank(poor);
        vault.depositToken(address(usdc), AMT);
        assertEq(vault.tokenCredit(poor, address(usdc)), 0);
    }

    // ---------- non-standard token behaviour ----------

    function _quirkVault() internal returns (QuirkToken q, StackVault qv) {
        q = new QuirkToken();
        qv = new StackVault(address(router), address(wbnb), address(q), address(usdt));
        q.mint(alice, FUNDS);
    }

    function test_FeeOnTransferTokenRejected() public {
        (QuirkToken q, StackVault qv) = _quirkVault();
        q.setReceiveFeeBps(100); // 1% burned from the receiver
        vm.startPrank(alice);
        q.approve(address(qv), AMT);
        vm.expectRevert(StackVault.InexactTransfer.selector);
        qv.depositToken(address(q), AMT);
        vm.stopPrank();
        assertEq(qv.tokenCredit(alice, address(q)), 0);
        assertEq(q.balanceOf(address(qv)), 0);
    }

    function test_TokenThatDoesNotConsumeAllowanceRejected() public {
        (QuirkToken q, StackVault qv) = _quirkVault();
        q.setFreeAllowance(true);
        vm.startPrank(alice);
        q.approve(address(qv), AMT);
        vm.expectRevert(abi.encodeWithSelector(StackVault.AllowanceNotExact.selector, 0, AMT));
        qv.depositToken(address(q), AMT);
        vm.stopPrank();
        assertEq(qv.tokenCredit(alice, address(q)), 0);
    }

    // ---------- refundToken ----------

    function test_RefundPaysCallersCreditOfRightTokenAndEmits() public {
        _deposit(alice, address(usdc), 100e18);
        _deposit(alice, address(usdt), 40e18);
        uint256 usdcBefore = usdc.balanceOf(alice);
        uint256 usdtBefore = usdt.balanceOf(alice);
        vm.expectEmit(true, true, false, true, address(vault));
        emit StackVault.TokenRefunded(alice, address(usdc), 100e18);
        vm.prank(alice);
        vault.refundToken(address(usdc));
        assertEq(usdc.balanceOf(alice) - usdcBefore, 100e18);
        assertEq(usdt.balanceOf(alice), usdtBefore, "usdt not touched by a usdc refund");
        assertEq(vault.tokenCredit(alice, address(usdc)), 0);
        assertEq(vault.tokenCredit(alice, address(usdt)), 40e18);
        assertEq(usdt.balanceOf(address(vault)), 40e18);
        vm.prank(alice);
        vault.refundToken(address(usdt));
        assertEq(usdt.balanceOf(alice), usdtBefore + 40e18);
        assertEq(usdc.balanceOf(address(vault)) + usdt.balanceOf(address(vault)), 0);
    }

    function test_RefundReturnsEntireAccumulatedCredit() public {
        _deposit(alice, address(usdc), 1e18);
        _deposit(alice, address(usdc), 2e18);
        uint256 before_ = usdc.balanceOf(alice);
        vm.prank(alice);
        vault.refundToken(address(usdc));
        assertEq(usdc.balanceOf(alice) - before_, 3e18);
    }

    function test_OneAccountCannotRefundAnothersCredit() public {
        _deposit(alice, address(usdc), 100e18);
        _deposit(bob, address(usdc), 60e18);
        address[3] memory others = [carol, mallory, address(this)];
        for (uint256 i; i < others.length; ++i) {
            uint256 before_ = usdc.balanceOf(others[i]);
            vm.prank(others[i]);
            vm.expectRevert(StackVault.NothingToRefund.selector);
            vault.refundToken(address(usdc));
            assertEq(usdc.balanceOf(others[i]), before_);
        }
        // bob's refund touches only bob's 60
        uint256 aliceBal = usdc.balanceOf(alice);
        vm.prank(bob);
        vault.refundToken(address(usdc));
        assertEq(usdc.balanceOf(alice), aliceBal);
        assertEq(vault.tokenCredit(alice, address(usdc)), 100e18);
        assertEq(usdc.balanceOf(address(vault)), 100e18);
    }

    function test_RefundWrongTokenOrUnknownTokenReverts() public {
        _deposit(alice, address(usdc), 100e18);
        vm.startPrank(alice);
        vm.expectRevert(StackVault.NothingToRefund.selector);
        vault.refundToken(address(usdt)); // allowed token but no credit in it
        vm.expectRevert(StackVault.NothingToRefund.selector);
        vault.refundToken(address(wbnb));
        vm.expectRevert(StackVault.NothingToRefund.selector);
        vault.refundToken(address(0));
        vm.expectRevert(StackVault.NothingToRefund.selector);
        vault.refundToken(address(vault));
        vm.stopPrank();
        assertEq(vault.tokenCredit(alice, address(usdc)), 100e18);
    }

    function test_DoubleRefundReverts() public {
        _deposit(alice, address(usdt), 10e18);
        vm.prank(alice);
        vault.refundToken(address(usdt));
        vm.prank(alice);
        vm.expectRevert(StackVault.NothingToRefund.selector);
        vault.refundToken(address(usdt));
    }

    function test_ContractAccountDepositAndRefund() public {
        CreditActor actor = new CreditActor(vault);
        usdc.mint(address(actor), 90e18);
        actor.doDeposit(address(usdc), 90e18);
        assertEq(vault.tokenCredit(address(actor), address(usdc)), 90e18);
        actor.doRefundToken(address(usdc));
        assertEq(usdc.balanceOf(address(actor)), 90e18);
        assertEq(vault.tokenCredit(address(actor), address(usdc)), 0);
    }

    function test_RefundTokenIgnoresBnbCreditAndViceVersa() public {
        _deposit(alice, address(usdc), 10e18);
        vm.deal(alice, 1 ether);
        vm.prank(alice);
        (bool ok,) = address(vault).call{value: 1 ether}("");
        assertTrue(ok);
        vm.prank(alice);
        vault.refundToken(address(usdc));
        assertEq(vault.bnbCredit(alice), 1 ether, "bnb credit untouched by token refund");
        assertEq(address(vault).balance, 1 ether);
        vm.prank(alice);
        vm.expectRevert(StackVault.NothingToRefund.selector);
        vault.refundToken(address(usdc));
        vm.prank(alice);
        vault.refundBnb();
        assertEq(address(vault).balance, 0);
    }
}

// forge-lint: disable-end(unsafe-typecast, block-timestamp)
