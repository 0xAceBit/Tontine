// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {V3Base} from "./helpers/V3Base.sol";
import {CreditActor} from "./helpers/V3CreditActors.sol";
import {StackVault} from "../../StackVault.sol";

/// receive() credit and refundBnb() behaviour.
contract StackVaultBnbCreditTest is V3Base {
    CreditActor internal actor;

    function setUp() public override {
        super.setUp();
        actor = new CreditActor(vault);
        vm.deal(address(actor), 100 ether);
    }

    function _send(address who, uint256 amt) internal {
        vm.deal(who, who.balance + amt);
        vm.prank(who);
        (bool ok,) = address(vault).call{value: amt}("");
        assertTrue(ok, "send failed");
    }

    // ---------- crediting ----------

    function test_EoaSendCreditsDirectSenderAndEmits() public {
        vm.deal(alice, 5 ether);
        vm.expectEmit(true, false, false, true, address(vault));
        emit StackVault.BnbReceived(alice, 2 ether);
        vm.prank(alice);
        (bool ok,) = address(vault).call{value: 2 ether}("");
        assertTrue(ok);
        assertEq(vault.bnbCredit(alice), 2 ether);
        assertEq(address(vault).balance, 2 ether);
        assertEq(alice.balance, 3 ether);
        assertEq(vault.bnbCredit(bob), 0);
    }

    function test_ContractSenderIsCreditedNotItsEndUser() public {
        vm.deal(alice, 4 ether);
        vm.expectEmit(true, false, false, true, address(vault));
        emit StackVault.BnbReceived(address(actor), 3 ether);
        vm.prank(alice);
        actor.forward{value: 3 ether}();
        assertEq(vault.bnbCredit(address(actor)), 3 ether, "forwarder credited");
        assertEq(vault.bnbCredit(alice), 0, "end user not credited");
        // the end user cannot pull it out; only the forwarder can
        vm.prank(alice);
        vm.expectRevert(StackVault.NothingToRefund.selector);
        vault.refundBnb();
        uint256 before_ = address(actor).balance;
        actor.doRefundBnb();
        assertEq(address(actor).balance - before_, 3 ether);
        assertEq(alice.balance, 1 ether, "alice never got it back");
    }

    function test_ContractSenderPlainCall() public {
        uint256 before_ = address(actor).balance;
        assertTrue(actor.sendCall(7 ether));
        assertEq(vault.bnbCredit(address(actor)), 7 ether);
        assertEq(before_ - address(actor).balance, 7 ether);
    }

    function test_MultipleDepositsAccumulatePerSender() public {
        _send(alice, 1 ether);
        _send(bob, 4 ether);
        _send(alice, 2 ether);
        _send(alice, 3 wei);
        assertEq(vault.bnbCredit(alice), 3 ether + 3 wei);
        assertEq(vault.bnbCredit(bob), 4 ether);
        assertEq(address(vault).balance, 7 ether + 3 wei);
        uint256 before_ = alice.balance;
        vm.prank(alice);
        vault.refundBnb();
        assertEq(alice.balance - before_, 3 ether + 3 wei, "single refund returns the sum");
        assertEq(vault.bnbCredit(bob), 4 ether);
    }

    function test_ZeroValueSendIsAcceptedAndEmitsButCreditsNothing() public {
        vm.expectEmit(true, false, false, true, address(vault));
        emit StackVault.BnbReceived(alice, 0);
        vm.prank(alice);
        (bool ok,) = address(vault).call("");
        assertTrue(ok, "zero-value send accepted");
        assertEq(vault.bnbCredit(alice), 0);
        assertEq(address(vault).balance, 0);
        vm.prank(alice);
        vm.expectRevert(StackVault.NothingToRefund.selector);
        vault.refundBnb();
    }

    function test_ModestGasStillCredits() public {
        vm.deal(alice, 1 ether);
        vm.prank(alice);
        (bool ok,) = address(vault).call{value: 1 ether, gas: 45_000}("");
        assertTrue(ok, "45k gas is enough for the storage write + event");
        assertEq(vault.bnbCredit(alice), 1 ether);
    }

    // ---------- 2300-gas style senders ----------

    function test_TransferFromContractRevertsAndBnbStaysWithSender() public {
        uint256 before_ = address(actor).balance;
        vm.expectRevert();
        actor.sendTransfer(1 ether);
        assertEq(address(actor).balance, before_, "BNB stayed with sender");
        assertEq(address(vault).balance, 0);
        assertEq(vault.bnbCredit(address(actor)), 0);
    }

    function test_SendFromContractReturnsFalseAndBnbStaysWithSender() public {
        uint256 before_ = address(actor).balance;
        assertFalse(actor.sendSend(1 ether), "send() returned false");
        assertEq(address(actor).balance, before_);
        assertEq(address(vault).balance, 0);
        assertEq(vault.bnbCredit(address(actor)), 0);
    }

    // ---------- refundBnb ----------

    function test_RefundPaysExactlyCallersCreditAndEmits() public {
        _send(alice, 3 ether);
        _send(bob, 5 ether);
        uint256 aliceBefore = alice.balance;
        uint256 bobBefore = bob.balance;
        vm.expectEmit(true, false, false, true, address(vault));
        emit StackVault.BnbRefunded(alice, 3 ether);
        vm.prank(alice);
        vault.refundBnb();
        assertEq(alice.balance - aliceBefore, 3 ether);
        assertEq(bob.balance, bobBefore, "bob untouched");
        assertEq(vault.bnbCredit(alice), 0);
        assertEq(vault.bnbCredit(bob), 5 ether);
        assertEq(address(vault).balance, 5 ether);
    }

    function test_RefundNeverPaysSomeoneElsesCredit() public {
        _send(alice, 3 ether);
        _send(bob, 5 ether);
        address[3] memory others = [carol, mallory, address(this)];
        for (uint256 i; i < others.length; ++i) {
            uint256 before_ = others[i].balance;
            vm.prank(others[i]);
            vm.expectRevert(StackVault.NothingToRefund.selector);
            vault.refundBnb();
            assertEq(others[i].balance, before_);
        }
        assertEq(vault.bnbCredit(alice), 3 ether);
        assertEq(vault.bnbCredit(bob), 5 ether);
        assertEq(address(vault).balance, 8 ether);
        // alice refunding only ever moves alice's 3 ether, never bob's
        vm.prank(alice);
        vault.refundBnb();
        assertEq(address(vault).balance, 5 ether);
        assertEq(vault.bnbCredit(bob), 5 ether);
    }

    function test_DoubleRefundReverts() public {
        _send(alice, 1 ether);
        vm.prank(alice);
        vault.refundBnb();
        vm.prank(alice);
        vm.expectRevert(StackVault.NothingToRefund.selector);
        vault.refundBnb();
    }

    function test_RefundWithNoCreditEverReverts() public {
        vm.prank(alice);
        vm.expectRevert(StackVault.NothingToRefund.selector);
        vault.refundBnb();
    }

    function test_CreditCanBeRebuiltAfterRefund() public {
        _send(alice, 1 ether);
        vm.prank(alice);
        vault.refundBnb();
        _send(alice, 2 ether);
        assertEq(vault.bnbCredit(alice), 2 ether);
        uint256 before_ = alice.balance;
        vm.prank(alice);
        vault.refundBnb();
        assertEq(alice.balance - before_, 2 ether);
    }

    // ---------- rejecting recipient ----------

    function test_RefundToContractThatRejectsBnbRevertsAndKeepsCredit() public {
        actor.sendCall(2 ether);
        actor.setRx(CreditActor.Rx.Revert);
        vm.expectRevert(StackVault.BnbRefundFailed.selector);
        actor.doRefundBnb();
        assertEq(vault.bnbCredit(address(actor)), 2 ether, "credit restored by the revert");
        assertEq(address(vault).balance, 2 ether);
        // no event leaked out of the reverted call, and the credit is still claimable later
        actor.setRx(CreditActor.Rx.Accept);
        uint256 before_ = address(actor).balance;
        actor.doRefundBnb();
        assertEq(address(actor).balance - before_, 2 ether);
        assertEq(vault.bnbCredit(address(actor)), 0);
    }

    // ---------- reentrancy ----------

    function test_ReentrantRefundBnbIsBlockedAndPaidOnce() public {
        _fundActor(1 ether);
        actor.setRx(CreditActor.Rx.ReenterRefundBnb);
        uint256 before_ = address(actor).balance;
        actor.doRefundBnb();
        assertTrue(actor.reentered(), "receive ran");
        assertFalse(actor.reenterSucceeded(), "inner refund blocked");
        assertEq(actor.lastErr(), ReentrancyGuard.ReentrancyGuardReentrantCall.selector);
        assertEq(address(actor).balance - before_, 1 ether, "paid exactly once");
        assertEq(actor.received(), 1 ether);
        assertEq(vault.bnbCredit(address(actor)), 0);
        assertEq(address(vault).balance, 0);
    }

    function test_ReentrantRefundWithOtherUsersFundsPresentCannotDrainThem() public {
        _send(bob, 10 ether);
        _fundActor(1 ether);
        actor.setRx(CreditActor.Rx.ReenterRefundBnb);
        actor.doRefundBnb();
        assertEq(vault.bnbCredit(bob), 10 ether);
        assertEq(address(vault).balance, 10 ether, "bob's BNB intact");
    }

    function test_ReentrantResendIsHarmless() public {
        _fundActor(1 ether);
        actor.setRx(CreditActor.Rx.ResendToVault);
        uint256 before_ = address(actor).balance;
        actor.doRefundBnb();
        assertTrue(actor.resendOk(), "receive is unguarded, re-credit works");
        assertEq(address(actor).balance, before_, "net zero: refunded then re-sent");
        assertEq(vault.bnbCredit(address(actor)), 1 ether, "re-credited exactly what it re-sent");
        assertEq(address(vault).balance, 1 ether);
        // and it can still be withdrawn later, once
        actor.setRx(CreditActor.Rx.Accept);
        actor.doRefundBnb();
        assertEq(address(actor).balance - before_, 1 ether);
        assertEq(address(vault).balance, 0);
    }

    function test_RefundRecipientCannotReenterOtherGuardedFunctions() public {
        _fundActor(1 ether);
        usdc.mint(address(actor), 1_000e18);
        actor.setToken(address(usdc));
        CreditActor.Rx[3] memory modes =
            [CreditActor.Rx.ReenterRefundToken, CreditActor.Rx.ReenterDeposit, CreditActor.Rx.ReenterCreate];
        for (uint256 i; i < modes.length; ++i) {
            uint256 snap = vm.snapshotState();
            actor.setRx(modes[i]);
            actor.doRefundBnb();
            assertTrue(actor.reentered());
            assertFalse(actor.reenterSucceeded());
            assertEq(actor.lastErr(), ReentrancyGuard.ReentrancyGuardReentrantCall.selector);
            assertEq(vault.planCount(), 0);
            assertEq(usdc.balanceOf(address(vault)), 0);
            vm.revertToState(snap);
        }
    }

    function test_RefundRecipientCannotReenterStackOrWithdraw() public {
        uint256 id = _actorPlan();
        _fundActor(1 ether);
        CreditActor.Rx[2] memory modes = [CreditActor.Rx.ReenterStack, CreditActor.Rx.ReenterWithdraw];
        for (uint256 i; i < modes.length; ++i) {
            uint256 snap = vm.snapshotState();
            actor.setRx(modes[i]);
            actor.doRefundBnb();
            assertFalse(actor.reenterSucceeded());
            assertEq(actor.lastErr(), ReentrancyGuard.ReentrancyGuardReentrantCall.selector);
            assertEq(vault.getPlan(id).remaining, 1_000e18, "plan untouched");
            vm.revertToState(snap);
        }
    }

    // ---------- helpers ----------

    function _fundActor(uint256 amt) internal {
        assertTrue(actor.sendCall(amt));
        assertEq(vault.bnbCredit(address(actor)), amt);
    }

    function _actorPlan() internal returns (uint256 id) {
        usdc.mint(address(actor), 1_000e18);
        id = actor.doCreate(address(usdc), 1_000e18, 100e18);
        actor.setToken(address(usdc));
    }
}

// forge-lint: disable-end(unsafe-typecast, block-timestamp)
