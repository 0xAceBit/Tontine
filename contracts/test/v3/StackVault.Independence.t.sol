// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {V3Base} from "./helpers/V3Base.sol";
import {ForceSender} from "./helpers/V3CreditActors.sol";
import {StackVault} from "../../StackVault.sol";

/// Credits and plan budgets are separate liabilities; stray tokens / forced BNB are nobody's.
contract StackVaultIndependenceTest is V3Base {
    uint256 internal constant PLAN = 1_000e18;
    uint256 internal constant PER = 100e18;
    uint256 internal constant CRED = 300e18;

    function _depositToken(address who, address token, uint256 amt) internal {
        vm.startPrank(who);
        IERC20(token).approve(address(vault), amt);
        vault.depositToken(token, amt);
        vm.stopPrank();
    }

    function _sendBnb(address who, uint256 amt) internal {
        vm.deal(who, who.balance + amt);
        vm.prank(who);
        (bool ok,) = address(vault).call{value: amt}("");
        assertTrue(ok);
    }

    function _assertAllowancesZero() internal view {
        assertEq(usdc.allowance(address(vault), address(router)), 0, "usdc allowance");
        assertEq(usdt.allowance(address(vault), address(router)), 0, "usdt allowance");
    }

    // ---------- plan ops do not read or change credits ----------

    function test_CreatePlanDoesNotReadOrChangeCredits() public {
        _depositToken(alice, address(usdc), CRED);
        _sendBnb(alice, 2 ether);
        uint256 id = _create(alice, address(usdc), PLAN, PER, 0, 100);
        assertEq(vault.tokenCredit(alice, address(usdc)), CRED);
        assertEq(vault.bnbCredit(alice), 2 ether);
        assertEq(vault.getPlan(id).remaining, PLAN);
        assertEq(usdc.balanceOf(address(vault)), PLAN + CRED);
        // plan creation still demands its own exact allowance regardless of credit balance
        vm.startPrank(alice);
        usdc.approve(address(vault), PLAN + 1);
        vm.expectRevert(abi.encodeWithSelector(StackVault.AllowanceNotExact.selector, PLAN, PLAN + 1));
        vault.createPlan(address(usdc), PLAN, PER, 0, 100);
        vm.stopPrank();
    }

    function test_StackDoesNotReadOrChangeCredits() public {
        uint256 id = _create(alice, address(usdc), PLAN, PER, 0, 100);
        _depositToken(alice, address(usdc), CRED);
        _sendBnb(alice, 2 ether);
        _depositToken(bob, address(usdc), 77e18);
        uint256 bnbBefore = alice.balance;
        _stack(alice, id);
        assertEq(alice.balance - bnbBefore, PER * RATE / 1e18, "owner got the swap proceeds");
        assertEq(vault.getPlan(id).remaining, PLAN - PER);
        assertEq(vault.tokenCredit(alice, address(usdc)), CRED);
        assertEq(vault.tokenCredit(bob, address(usdc)), 77e18);
        assertEq(vault.bnbCredit(alice), 2 ether);
        assertEq(address(vault).balance, 2 ether, "stack proceeds never pass through the vault");
        assertEq(usdc.balanceOf(address(vault)), PLAN - PER + CRED + 77e18);
        _assertAllowancesZero();
    }

    function test_WithdrawRemainingReturnsOnlyPlanFundsNotCredit() public {
        uint256 id = _create(alice, address(usdc), PLAN, PER, 0, 100);
        _depositToken(alice, address(usdc), CRED);
        _stack(alice, id);
        uint256 before_ = usdc.balanceOf(alice);
        vm.prank(alice);
        vault.withdrawRemaining(id);
        assertEq(usdc.balanceOf(alice) - before_, PLAN - PER, "exactly the plan remainder");
        assertEq(vault.tokenCredit(alice, address(usdc)), CRED);
        assertEq(usdc.balanceOf(address(vault)), CRED, "credit tokens stay put");
        // the vault still holds alice's credit tokens, but she can't withdraw a plan twice with them
        vm.prank(alice);
        vm.expectRevert(StackVault.NothingToWithdraw.selector);
        vault.withdrawRemaining(id);
        vm.prank(alice);
        vault.refundToken(address(usdc));
        assertEq(usdc.balanceOf(address(vault)), 0);
    }

    function test_CreditCannotBeUsedToStackAnExhaustedPlan() public {
        uint256 id = _create(alice, address(usdc), PER, PER, 0, 100);
        _depositToken(alice, address(usdc), CRED);
        _stack(alice, id);
        vm.prank(alice);
        vm.expectRevert(StackVault.NothingToStack.selector);
        vault.stack(id, 0, 0, block.timestamp + 1 hours);
        assertEq(vault.tokenCredit(alice, address(usdc)), CRED);
    }

    // ---------- refunds never touch plan funds ----------

    function test_RefundsNeverTouchPlanFunds() public {
        uint256 aId = _create(alice, address(usdc), PLAN, PER, 0, 100);
        uint256 bId = _create(bob, address(usdc), 2_000e18, PER, 0, 100);
        _depositToken(alice, address(usdc), CRED);
        _sendBnb(alice, 1 ether);
        vm.startPrank(alice);
        vault.refundToken(address(usdc));
        vault.refundBnb();
        vm.stopPrank();
        assertEq(vault.getPlan(aId).remaining, PLAN);
        assertEq(vault.getPlan(bId).remaining, 2_000e18);
        assertEq(usdc.balanceOf(address(vault)), PLAN + 2_000e18);
        // alice (who has plan funds in the vault but no credit left) cannot refund them
        vm.prank(alice);
        vm.expectRevert(StackVault.NothingToRefund.selector);
        vault.refundToken(address(usdc));
        // a plan owner with no credit at all can't pull from the pooled balance either
        vm.prank(bob);
        vm.expectRevert(StackVault.NothingToRefund.selector);
        vault.refundToken(address(usdc));
        _stack(alice, aId);
        _stack(bob, bId);
    }

    function test_UserWithPlanAndCreditsUsesBothWithoutInterference() public {
        uint256 id = _create(alice, address(usdc), PLAN, PER, 0, 100);
        uint256 start = usdc.balanceOf(alice); // after the plan deposit
        _depositToken(alice, address(usdc), CRED);
        _sendBnb(alice, 3 ether);
        _stack(alice, id);
        vm.prank(alice);
        vault.refundToken(address(usdc));
        _stack(alice, id);
        uint256 bnbMid = alice.balance;
        vm.prank(alice);
        vault.refundBnb();
        assertEq(alice.balance - bnbMid, 3 ether);
        _stack(alice, id);
        vm.prank(alice);
        vault.withdrawRemaining(id);
        assertEq(usdc.balanceOf(alice), start + (PLAN - 3 * PER), "credit net zero, plan remainder back");
        assertEq(usdc.balanceOf(address(vault)), 0);
        assertEq(address(vault).balance, 0);
        assertEq(vault.bnbCredit(alice), 0);
        assertEq(vault.tokenCredit(alice, address(usdc)), 0);
        _assertAllowancesZero();
    }

    function test_CreditInOneTokenDoesNotAffectPlanInTheOther() public {
        _depositToken(alice, address(usdc), CRED);
        uint256 id = _create(alice, address(usdt), PLAN, PER, 0, 100);
        _stack(alice, id);
        vm.prank(alice);
        vm.expectRevert(StackVault.NothingToRefund.selector);
        vault.refundToken(address(usdt));
        assertEq(usdt.balanceOf(address(vault)), PLAN - PER);
        assertEq(vault.tokenCredit(alice, address(usdc)), CRED);
    }

    // ---------- stray tokens ----------

    function test_StrayPlainTransferTokensAreNotRefundableByAnyone() public {
        vm.prank(mallory);
        usdc.transfer(address(vault), 777e18);
        address[6] memory who = [alice, bob, carol, mallory, address(this), address(vault)];
        for (uint256 i; i < who.length; ++i) {
            vm.prank(who[i]);
            vm.expectRevert(StackVault.NothingToRefund.selector);
            vault.refundToken(address(usdc));
        }
        assertEq(usdc.balanceOf(address(vault)), 777e18, "stray stays put");
        assertEq(vault.tokenCredit(mallory, address(usdc)), 0, "a plain transfer creates no credit");
    }

    function test_StrayTokensDoNotBreakStackWithdrawOrRefund() public {
        uint256 id = _create(alice, address(usdc), PLAN, PER, 0, 100);
        _depositToken(alice, address(usdc), CRED);
        usdc.mint(address(vault), 777e18); // donation
        vm.prank(mallory);
        usdt.transfer(address(vault), 5e18); // stray of the other token
        _stack(alice, id); // exact-spend check is a balance DELTA: unaffected by surplus
        assertEq(vault.getPlan(id).remaining, PLAN - PER);
        // refund pays exactly the credit, not credit + surplus
        uint256 before_ = usdc.balanceOf(alice);
        vm.prank(alice);
        vault.refundToken(address(usdc));
        assertEq(usdc.balanceOf(alice) - before_, CRED);
        // withdraw pays exactly the plan remainder
        before_ = usdc.balanceOf(alice);
        vm.prank(alice);
        vault.withdrawRemaining(id);
        assertEq(usdc.balanceOf(alice) - before_, PLAN - PER);
        assertEq(usdc.balanceOf(address(vault)), 777e18, "only the stray surplus remains");
        assertEq(usdt.balanceOf(address(vault)), 5e18);
        // new deposits still pass the exact-receipt check despite pre-existing surplus
        _depositToken(bob, address(usdc), 10e18);
        assertEq(vault.tokenCredit(bob, address(usdc)), 10e18);
        _assertAllowancesZero();
    }

    // ---------- forced BNB ----------

    function test_ForcedBnbViaDealIsNotRefundableByAnyone() public {
        vm.deal(address(vault), 5 ether);
        address[5] memory who = [alice, bob, mallory, address(this), address(vault)];
        for (uint256 i; i < who.length; ++i) {
            vm.prank(who[i]);
            vm.expectRevert(StackVault.NothingToRefund.selector);
            vault.refundBnb();
        }
        assertEq(address(vault).balance, 5 ether);
    }

    function test_ForcedBnbViaSelfdestructIsNotRefundableByAnyone() public {
        ForceSender f = new ForceSender{value: 3 ether}();
        f.boom(payable(address(vault)));
        assertEq(address(vault).balance, 3 ether, "BNB forced in, receive() bypassed");
        assertEq(vault.bnbCredit(address(f)), 0);
        assertEq(vault.bnbCredit(address(this)), 0);
        address[4] memory who = [alice, mallory, address(this), address(f)];
        for (uint256 i; i < who.length; ++i) {
            vm.prank(who[i]);
            vm.expectRevert(StackVault.NothingToRefund.selector);
            vault.refundBnb();
        }
    }

    function test_ForcedBnbDoesNotBreakStackWithdrawOrExactRefund() public {
        uint256 id = _create(alice, address(usdc), PLAN, PER, 0, 100);
        _sendBnb(alice, 1 ether);
        vm.deal(address(vault), address(vault).balance + 4 ether); // forced surplus
        ForceSender f = new ForceSender{value: 2 ether}();
        f.boom(payable(address(vault)));
        assertEq(address(vault).balance, 7 ether);
        _stack(alice, id);
        uint256 before_ = alice.balance;
        vm.prank(alice);
        vault.refundBnb();
        assertEq(alice.balance - before_, 1 ether, "exactly the credit, never the surplus");
        assertEq(address(vault).balance, 6 ether, "surplus stays unattributed");
        vm.prank(alice);
        vault.withdrawRemaining(id);
        assertEq(vault.getPlan(id).remaining, 0);
        // nobody can ever take the surplus, including after all credits are gone
        vm.prank(alice);
        vm.expectRevert(StackVault.NothingToRefund.selector);
        vault.refundBnb();
        assertEq(address(vault).balance, 6 ether);
        _assertAllowancesZero();
    }
}

// forge-lint: disable-end(unsafe-typecast, block-timestamp)
