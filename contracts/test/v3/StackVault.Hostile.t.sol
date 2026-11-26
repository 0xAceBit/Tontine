// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {V3Base} from "./helpers/V3Base.sol";
import {QuirkToken, StubRouter, PlanOwnerActor} from "./helpers/V3Stubs.sol";
import {StackVault} from "../../StackVault.sol";
import {MockRouter} from "../../mocks/MockRouter.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

contract StackVaultHostileTest is V3Base {
    uint256 internal constant TOTAL = 300e18;
    uint256 internal constant PER = 100e18;

    StubRouter internal stub;
    QuirkToken internal quirk;
    StackVault internal sv; // vault wired to the stub router and the quirk token

    function _stubSetup() internal returns (uint256 id) {
        stub = new StubRouter(address(wbnb));
        vm.deal(address(stub), 1_000 ether);
        quirk = new QuirkToken();
        sv = new StackVault(address(stub), address(wbnb), address(quirk), address(usdt));
        quirk.mint(alice, 1_000e18);
        vm.startPrank(alice);
        quirk.approve(address(sv), TOTAL);
        id = sv.createPlan(address(quirk), TOTAL, PER, 0, 100);
        vm.stopPrank();
    }

    function _stackSv(uint256 id) internal {
        vm.prank(alice);
        sv.stack(id, 0, 0, block.timestamp + 1);
    }

    // ---------- misbehaving router / token ----------

    function test_StubRouterNormalModeWorks() public {
        uint256 id = _stubSetup();
        _stackSv(id);
        assertEq(sv.getPlan(id).remaining, TOTAL - PER);
        assertEq(alice.balance, PER); // stub rate 1:1
        assertEq(quirk.allowance(address(sv), address(stub)), 0);
    }

    function test_InexactSpendWhenRouterPullsLess() public {
        uint256 id = _stubSetup();
        stub.setMode(StubRouter.Mode.PullLess);
        vm.expectRevert(StackVault.InexactSpend.selector);
        _stackSv(id);
        assertEq(sv.getPlan(id).remaining, TOTAL, "rolled back");
        assertEq(quirk.balanceOf(address(sv)), TOTAL);
        assertEq(quirk.allowance(address(sv), address(stub)), 0);
    }

    function test_InexactSpendWhenTokenDebitsMore() public {
        uint256 id = _stubSetup();
        quirk.setExtraDebit(1);
        vm.expectRevert(StackVault.InexactSpend.selector);
        _stackSv(id);
        assertEq(sv.getPlan(id).remaining, TOTAL, "rolled back");
        assertEq(quirk.balanceOf(address(sv)), TOTAL);
    }

    function test_OutputBelowMinimumWhenRouterLies() public {
        uint256 id = _stubSetup();
        stub.setMode(StubRouter.Mode.LieOutput);
        vm.expectRevert(StackVault.OutputBelowMinimum.selector);
        _stackSv(id);
        assertEq(sv.getPlan(id).remaining, TOTAL);
        assertEq(alice.balance, 0, "whole tx rolled back incl. payout");
    }

    function test_OutputBelowCallerMinimumWhenRouterUnderReports() public {
        uint256 id = _stubSetup();
        stub.setMode(StubRouter.Mode.LieOutput);
        vm.expectRevert(StackVault.OutputBelowMinimum.selector);
        vm.prank(alice);
        sv.stack(id, 0, 1, block.timestamp + 1);
    }

    function test_InvalidRouterAmountsFromSwap() public {
        uint256 id = _stubSetup();
        stub.setMode(StubRouter.Mode.BadLenSwap);
        vm.expectRevert(StackVault.InvalidRouterAmounts.selector);
        _stackSv(id);
        assertEq(sv.getPlan(id).remaining, TOTAL);
    }

    function test_InvalidRouterAmountsFromQuote() public {
        uint256 id = _stubSetup();
        stub.setBadQuoteLen(true);
        vm.expectRevert(StackVault.InvalidRouterAmounts.selector);
        _stackSv(id);
        vm.expectRevert(StackVault.InvalidRouterAmounts.selector);
        sv.previewStack(id, 0);
    }

    function test_WithdrawStillWorksWhenRouterIsBroken() public {
        uint256 id = _stubSetup();
        stub.setBadQuoteLen(true);
        vm.prank(alice);
        sv.withdrawRemaining(id);
        assertEq(quirk.balanceOf(alice), 1_000e18);
    }

    // ---------- plan owner is a contract ----------

    function _actorPlan(PlanOwnerActor a) internal returns (uint256 id) {
        usdc.mint(address(a), TOTAL);
        id = a.create(address(usdc), TOTAL, PER, 0, 100);
    }

    function test_ContractOwnerCanStackAndReceivesBnb() public {
        PlanOwnerActor a = new PlanOwnerActor(vault);
        uint256 id = _actorPlan(a);
        a.doStack(id, 0, 0, block.timestamp + 1);
        assertEq(address(a).balance, PER * RATE / 1e18);
        assertEq(vault.getPlan(id).remaining, TOTAL - PER);
        _assertClean();
    }

    function test_OwnerThatRejectsBnbStackRevertsAtomically() public {
        PlanOwnerActor a = new PlanOwnerActor(vault);
        uint256 id = _actorPlan(a);
        a.setRx(PlanOwnerActor.Rx.Revert);
        vm.expectRevert(MockRouter.NativeTransferFailed.selector);
        a.doStack(id, 0, 0, block.timestamp + 1);
        StackVault.Plan memory p = vault.getPlan(id);
        assertEq(p.remaining, TOTAL, "remaining unchanged");
        assertEq(p.lastStackedAt, 0, "lastStackedAt unchanged");
        assertEq(usdc.balanceOf(address(vault)), TOTAL);
        assertEq(usdc.balanceOf(address(router)), 0);
        _assertClean();
    }

    function test_OwnerThatRejectsBnbStillWithdraws() public {
        PlanOwnerActor a = new PlanOwnerActor(vault);
        uint256 id = _actorPlan(a);
        a.setRx(PlanOwnerActor.Rx.Revert);
        vm.expectRevert(MockRouter.NativeTransferFailed.selector);
        a.doStack(id, 0, 0, block.timestamp + 1);
        a.doWithdraw(id);
        assertEq(usdc.balanceOf(address(a)), TOTAL);
        assertEq(vault.getPlan(id).remaining, 0);
        assertEq(usdc.balanceOf(address(vault)), 0);
    }

    function _reentrancyCase(PlanOwnerActor.Rx mode) internal {
        PlanOwnerActor a = new PlanOwnerActor(vault);
        uint256 id = _actorPlan(a);
        a.setRx(mode);
        a.doStack(id, 0, 0, block.timestamp + 1);
        assertTrue(a.reentered(), "receive ran");
        assertFalse(a.reenterSucceeded(), "re-entry must not succeed");
        assertEq(a.lastErr(), ReentrancyGuard.ReentrancyGuardReentrantCall.selector, "blocked by the guard");
        assertEq(vault.getPlan(id).remaining, TOTAL - PER, "exactly one installment spent");
        assertEq(vault.planCount(), 1, "no plan created by re-entry");
        assertEq(address(a).balance, PER * RATE / 1e18);
        assertEq(usdc.balanceOf(address(vault)), TOTAL - PER);
        _assertClean();
    }

    function test_ReenterStackBlocked() public {
        _reentrancyCase(PlanOwnerActor.Rx.ReenterStack);
    }

    function test_ReenterWithdrawBlocked() public {
        _reentrancyCase(PlanOwnerActor.Rx.ReenterWithdraw);
    }

    function test_ReenterCreatePlanBlocked() public {
        _reentrancyCase(PlanOwnerActor.Rx.ReenterCreate);
    }

    function test_ReentrantReceiverCanStillActNormallyAfterwards() public {
        PlanOwnerActor a = new PlanOwnerActor(vault);
        uint256 id = _actorPlan(a);
        a.setRx(PlanOwnerActor.Rx.ReenterStack);
        a.doStack(id, 0, 0, block.timestamp + 1);
        a.setRx(PlanOwnerActor.Rx.Accept);
        a.doStack(id, 0, 0, block.timestamp + 1); // guard released after the first call
        a.doWithdraw(id);
        assertEq(usdc.balanceOf(address(a)), PER);
    }
}

// forge-lint: disable-end(unsafe-typecast, block-timestamp)
