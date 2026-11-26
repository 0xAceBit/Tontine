// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {StackVault} from "../../StackVault.sol";

/// BSC mainnet fork: exact-refund surface against the real USDT / USDC and a real PancakeSwap V2 router.
/// Same pinned block pattern as StackVault.Fork.t.sol; skips cleanly when the RPC is unreachable.
contract StackVaultForkCreditsTest is Test {
    address internal constant ROUTER = 0x10ED43C718714eb63d5aA57B78B54704E256024E;
    address internal constant WBNB = 0xbb4CdB9CBd36B01bD1cBaEBF2De08d9173bc095c;
    address internal constant USDT = 0x55d398326f99059fF775485246999027B3197955;
    address internal constant USDC = 0x8AC76a51cc950d9822D68b83fE1Ad97B32Cd580d;

    /// Keep identical to StackVault.Fork.t.sol (re-pin both together if the public node prunes it).
    uint256 internal constant PINNED_BLOCK = 135_455_230;

    StackVault internal vault;
    // Plain EOAs with no code (makeAddr addresses carry a 7702 sweeper on live BSC).
    address internal alice = address(uint160(uint256(keccak256("StackVault.v3.fork.credits.alice"))));
    address internal bob = address(uint160(uint256(keccak256("StackVault.v3.fork.credits.bob"))));

    function setUp() public {
        string memory url = vm.envOr("BSC_RPC_URL", string("https://bsc-rpc.publicnode.com"));
        try vm.createSelectFork(url, vm.envOr("BSC_FORK_BLOCK", PINNED_BLOCK)) returns (uint256) {}
        catch {
            vm.skip(true);
            return;
        }
        vault = new StackVault(ROUTER, WBNB, USDC, USDT);
        assertEq(alice.code.length, 0, "alice must be a plain EOA");
        assertEq(bob.code.length, 0, "bob must be a plain EOA");
        deal(USDT, alice, 5_000_000e18);
        deal(USDC, alice, 5_000_000e18);
        deal(USDT, bob, 1_000_000e18);
        vm.deal(alice, 10 ether);
        vm.deal(bob, 10 ether);
    }

    function _deposit(address who, address token, uint256 amt) internal {
        vm.startPrank(who);
        IERC20(token).approve(address(vault), amt);
        vault.depositToken(token, amt);
        vm.stopPrank();
    }

    function _roundTrip(address token) internal {
        uint256 amt = 1_234e18;
        uint256 before_ = IERC20(token).balanceOf(alice);
        vm.startPrank(alice);
        IERC20(token).approve(address(vault), amt);
        vm.expectEmit(true, true, false, true, address(vault));
        emit StackVault.TokenDeposited(alice, token, amt);
        vault.depositToken(token, amt);
        vm.stopPrank();
        assertEq(vault.tokenCredit(alice, token), amt);
        assertEq(IERC20(token).balanceOf(address(vault)), amt);
        assertEq(IERC20(token).allowance(alice, address(vault)), 0, "real token: allowance fully consumed");
        assertEq(before_ - IERC20(token).balanceOf(alice), amt);

        vm.prank(bob);
        vm.expectRevert(StackVault.NothingToRefund.selector);
        vault.refundToken(token);

        vm.expectEmit(true, true, false, true, address(vault));
        emit StackVault.TokenRefunded(alice, token, amt);
        vm.prank(alice);
        vault.refundToken(token);
        assertEq(IERC20(token).balanceOf(alice), before_, "lossless round trip with the real token");
        assertEq(IERC20(token).balanceOf(address(vault)), 0);
        assertEq(vault.tokenCredit(alice, token), 0);
        vm.prank(alice);
        vm.expectRevert(StackVault.NothingToRefund.selector);
        vault.refundToken(token);
    }

    function test_Fork_DepositAndRefundRealUsdt() public {
        _roundTrip(USDT);
    }

    function test_Fork_DepositAndRefundRealUsdc() public {
        _roundTrip(USDC);
    }

    function test_Fork_RealTokenAllowanceMustBeExact() public {
        vm.startPrank(alice);
        IERC20(USDT).approve(address(vault), 101e18);
        vm.expectRevert(abi.encodeWithSelector(StackVault.AllowanceNotExact.selector, 100e18, 101e18));
        vault.depositToken(USDT, 100e18);
        IERC20(USDC).approve(address(vault), type(uint256).max);
        vm.expectRevert(abi.encodeWithSelector(StackVault.AllowanceNotExact.selector, 100e18, type(uint256).max));
        vault.depositToken(USDC, 100e18);
        vm.stopPrank();
        assertEq(IERC20(USDT).balanceOf(address(vault)) + IERC20(USDC).balanceOf(address(vault)), 0);
    }

    function test_Fork_BnbSendAndRefund() public {
        vm.expectEmit(true, false, false, true, address(vault));
        emit StackVault.BnbReceived(alice, 3 ether);
        vm.prank(alice);
        (bool ok,) = address(vault).call{value: 3 ether}("");
        assertTrue(ok);
        assertEq(vault.bnbCredit(alice), 3 ether);
        assertEq(address(vault).balance, 3 ether);
        assertEq(alice.balance, 7 ether);

        vm.prank(bob);
        vm.expectRevert(StackVault.NothingToRefund.selector);
        vault.refundBnb();

        vm.expectEmit(true, false, false, true, address(vault));
        emit StackVault.BnbRefunded(alice, 3 ether);
        vm.prank(alice);
        vault.refundBnb();
        assertEq(alice.balance, 10 ether);
        assertEq(address(vault).balance, 0);
        assertEq(vault.bnbCredit(alice), 0);
        vm.prank(alice);
        vm.expectRevert(StackVault.NothingToRefund.selector);
        vault.refundBnb();
    }

    function test_Fork_StackStillWorksWhileCreditsExist() public {
        // alice and bob both hold credits in BOTH tokens and BNB
        _deposit(alice, USDT, 700e18);
        _deposit(alice, USDC, 300e18);
        _deposit(bob, USDT, 55e18);
        vm.prank(alice);
        (bool ok,) = address(vault).call{value: 2 ether}("");
        assertTrue(ok);
        vm.prank(bob);
        (ok,) = address(vault).call{value: 1 ether}("");
        assertTrue(ok);

        // alice creates a real plan on the same vault and stacks against the real router
        uint256 total = 10_000e18;
        uint256 per = 1_000e18;
        vm.startPrank(alice);
        IERC20(USDT).approve(address(vault), total);
        uint256 id = vault.createPlan(USDT, total, per, 1 days, 100);
        vm.stopPrank();
        assertEq(IERC20(USDT).balanceOf(address(vault)), total + 700e18 + 55e18);

        (, uint256 quoted,) = vault.previewStack(id, 50);
        uint256 bnbBefore = alice.balance;
        vm.prank(alice);
        vault.stack(id, 50, 0, block.timestamp + 1 hours);
        assertEq(alice.balance - bnbBefore, quoted, "owner got the quoted BNB directly");
        assertEq(vault.getPlan(id).remaining, total - per);
        // credits untouched, and vault BNB still exactly the BNB credits
        assertEq(vault.tokenCredit(alice, USDT), 700e18);
        assertEq(vault.tokenCredit(alice, USDC), 300e18);
        assertEq(vault.tokenCredit(bob, USDT), 55e18);
        assertEq(vault.bnbCredit(alice), 2 ether);
        assertEq(vault.bnbCredit(bob), 1 ether);
        assertEq(address(vault).balance, 3 ether);
        assertEq(IERC20(USDT).balanceOf(address(vault)), total - per + 700e18 + 55e18);
        assertEq(IERC20(USDT).allowance(address(vault), ROUTER), 0, "router allowance cleared");

        // refunds return exactly the credits and leave the plan's funds alone
        vm.startPrank(alice);
        vault.refundToken(USDT);
        vault.refundToken(USDC);
        vault.refundBnb();
        vm.stopPrank();
        vm.prank(bob);
        vault.refundToken(USDT);
        assertEq(IERC20(USDT).balanceOf(address(vault)), total - per, "only the plan budget remains");
        assertEq(IERC20(USDC).balanceOf(address(vault)), 0);
        assertEq(address(vault).balance, 1 ether, "bob's BNB credit remains");

        // the plan keeps working and withdraws exactly its remainder
        vm.warp(block.timestamp + 1 days);
        vm.prank(alice);
        vault.stack(id, 50, 0, block.timestamp + 1 hours);
        uint256 usdtBefore = IERC20(USDT).balanceOf(alice);
        vm.prank(alice);
        vault.withdrawRemaining(id);
        assertEq(IERC20(USDT).balanceOf(alice) - usdtBefore, total - 2 * per);
        assertEq(IERC20(USDT).balanceOf(address(vault)), 0);
    }

    function test_Fork_StrayRealTokensAndForcedBnbAreNotRefundable() public {
        _deposit(alice, USDT, 100e18);
        vm.prank(bob);
        IERC20(USDT).transfer(address(vault), 9e18); // plain transfer
        vm.deal(address(vault), address(vault).balance + 4 ether); // forced BNB
        vm.prank(bob);
        vm.expectRevert(StackVault.NothingToRefund.selector);
        vault.refundToken(USDT);
        vm.prank(bob);
        vm.expectRevert(StackVault.NothingToRefund.selector);
        vault.refundBnb();
        uint256 before_ = IERC20(USDT).balanceOf(alice);
        vm.prank(alice);
        vault.refundToken(USDT);
        assertEq(IERC20(USDT).balanceOf(alice) - before_, 100e18);
        assertEq(IERC20(USDT).balanceOf(address(vault)), 9e18, "stray stays");
        assertEq(address(vault).balance, 4 ether, "forced BNB stays");
    }
}

// forge-lint: disable-end(unsafe-typecast, block-timestamp)
