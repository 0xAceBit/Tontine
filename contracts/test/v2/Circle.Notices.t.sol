// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {StubBase} from "./helpers/StubBase.sol";
import {Circle} from "../../Circle.sol";

/// Pending reputation notices (bitmask 1 default, 2 shortfall opened, 4 shortfall resolved, 8 completion):
/// registry failures never block settlement, notices are retried IN ORDER through syncReputation, and every
/// attempt is gas-guarded (InsufficientGas) so a caller cannot starve a notice into being silently skipped.
contract CircleNoticesTest is StubBase {
    uint8 internal constant ALL = 0x0F;

    /// The circle's documented per-attempt gas requirement: cap * 64 / 63 + 30000.
    function _required() internal pure returns (uint256) {
        uint256 cap = 150_000;
        return cap * 64 / 63 + 30_000;
    }

    function test_GasConstantMatchesDocumentedCap() public {
        assertEq(_direct(3).REPUTATION_WRITE_GAS(), 150_000);
    }

    /// N=4 at a 50% bond (150): u1 skipping everything covers r0, owes r2 (50) and r3 (100).
    function _skipperCircle() internal returns (Circle ci) {
        stub.setFactor(5000);
        ci = _direct(4);
        _joinN(ci, 4);
        for (uint256 r; r < 4; ++r) {
            vm.warp(uint256(ci.startTime()) + r * D);
            _pay(ci, 0);
            _pay(ci, 2);
            _pay(ci, 3);
        }
        vm.warp(_dl(ci, 3) + 1);
    }

    function test_RegistryDown_CoverStillSettlesAndNoticesStayPending() public {
        Circle ci = _skipperCircle();
        stub.setFail(ALL);
        ci.coverDefault(u[1]); // r0: first default
        assertEq(ci.memberStatus(u[1]).pendingNotices, 1);
        ci.coverDefault(u[1]); // r1 own
        ci.coverDefault(u[1]); // r2: opens a shortfall
        assertEq(ci.memberStatus(u[1]).pendingNotices, 3);
        assertEq(ci.memberStatus(u[1]).owed, 50e18, "local accounting is unaffected by registry faults");
        assertEq(stub.defaultCalls() + stub.openCalls(), 0);
    }

    function test_Sync_DeliversPendingInOrderAfterRecovery() public {
        Circle ci = _skipperCircle();
        stub.setFail(ALL);
        ci.coverDefault(u[1]);
        ci.coverDefault(u[1]);
        ci.coverDefault(u[1]);
        stub.clearFaults();
        uint256 base = stub.logLength();
        vm.expectEmit(true, false, false, true, address(ci));
        emit Circle.ReputationNoticeDelivered(u[1], 1);
        vm.expectEmit(true, false, false, true, address(ci));
        emit Circle.ReputationNoticeDelivered(u[1], 2);
        vm.prank(makeAddr("rando"));
        ci.syncReputation(u[1]); // anyone may retry
        assertEq(ci.memberStatus(u[1]).pendingNotices, 0);
        assertEq(stub.logLength() - base, 2);
        assertEq(stub.callLog(base), 1);
        assertEq(stub.callLog(base + 1), 2);
        assertEq(stub.activeCount(u[1]), 1);
    }

    function test_Sync_StopsAtFirstFailureAndKeepsLaterBitsOrdered() public {
        Circle ci = _skipperCircle();
        stub.setFail(ALL);
        ci.coverDefault(u[1]);
        ci.coverDefault(u[1]);
        ci.coverDefault(u[1]); // pending 1|2
        stub.setFail(2); // DEFAULT can be delivered, OPEN still fails
        ci.syncReputation(u[1]);
        assertEq(ci.memberStatus(u[1]).pendingNotices, 2);
        assertEq(stub.defaultCalls(), 1);
        assertEq(stub.openCalls(), 0);
        stub.setFail(0);
        ci.syncReputation(u[1]);
        assertEq(ci.memberStatus(u[1]).pendingNotices, 0);
        assertEq(stub.openCalls(), 1);
    }

    function test_Sync_LaterBitsWaitBehindAFailingEarlierBit() public {
        Circle ci = _skipperCircle();
        stub.setFail(ALL);
        ci.coverDefault(u[1]);
        ci.coverDefault(u[1]);
        ci.coverDefault(u[1]);
        stub.setFail(1); // DEFAULT keeps failing; OPEN would succeed but must not jump the queue
        ci.syncReputation(u[1]);
        assertEq(ci.memberStatus(u[1]).pendingNotices, 3);
        assertEq(stub.openCalls(), 0, "order is preserved: OPEN never precedes DEFAULT");
    }

    function test_Repay_ResolutionNoticeRetriedAfterFailure() public {
        Circle ci = _skipperCircle();
        ci.coverDefault(u[1]);
        ci.coverDefault(u[1]);
        ci.coverDefault(u[1]); // delivered live: counter 1
        assertEq(stub.activeCount(u[1]), 1);
        stub.setFail(4);
        _repay(ci, 1); // pulls tokens, funds top-up, local state resolved, notice pending
        assertEq(ci.memberStatus(u[1]).pendingNotices, 4);
        assertFalse(ci.memberStatus(u[1]).shortfallOpen);
        assertEq(ci.roundInfo(2).topUpFunded, 50e18);
        assertEq(stub.activeCount(u[1]), 1, "registry still thinks it is open until the retry lands");
        stub.setFail(0);
        vm.expectEmit(true, false, false, true, address(ci));
        emit Circle.ReputationNoticeDelivered(u[1], 4);
        ci.syncReputation(u[1]);
        assertEq(stub.activeCount(u[1]), 0);
    }

    function test_Redefault_BeforeQueuedResolutionCancelsItAndKeepsRegistryOpen() public {
        Circle ci = _skipperCircle();
        ci.coverDefault(u[1]); // r0 covered; DEFAULT delivered
        ci.coverDefault(u[1]); // r1 own
        ci.coverDefault(u[1]); // r2: OPEN delivered, counter 1
        stub.setFail(ALL);
        _repay(ci, 1); // RESOLVED queued but undeliverable
        assertEq(ci.memberStatus(u[1]).pendingNotices, 4);
        ci.coverDefault(u[1]); // r3: debt recurs while the resolution is still queued
        Circle.MemberStatus memory s = ci.memberStatus(u[1]);
        assertTrue(s.shortfallOpen);
        assertEq(s.owed, 100e18);
        assertEq(s.pendingNotices, 0, "queued RESOLVED cancelled; no duplicate OPEN needed");
        stub.clearFaults();
        ci.syncReputation(u[1]);
        assertEq(stub.activeCount(u[1]), 1, "registry stays open exactly once");
        assertEq(stub.openCalls(), 1);
        assertEq(stub.resolvedCalls(), 0);
        _repay(ci, 1);
        assertEq(stub.activeCount(u[1]), 0);
        assertEq(ci.memberStatus(u[1]).pendingNotices, 0);
    }

    function test_Redefault_AfterDeliveredResolutionReopens() public {
        Circle ci = _skipperCircle();
        ci.coverDefault(u[1]);
        ci.coverDefault(u[1]);
        ci.coverDefault(u[1]);
        _repay(ci, 1);
        assertEq(stub.activeCount(u[1]), 0);
        ci.coverDefault(u[1]);
        assertEq(stub.activeCount(u[1]), 1);
        assertEq(stub.openCalls(), 2);
    }

    function test_Repay_WhileOpenStillPending_RetryDeliversDefaultOpenResolvedInOrder() public {
        Circle ci = _skipperCircle();
        stub.setFail(ALL);
        ci.coverDefault(u[1]);
        ci.coverDefault(u[1]);
        ci.coverDefault(u[1]); // DEFAULT | OPEN pending
        _repay(ci, 1); // the repayment itself never needs the registry
        Circle.MemberStatus memory s = ci.memberStatus(u[1]);
        assertEq(s.pendingNotices, 7, "DEFAULT | OPEN | RESOLVED queued");
        assertEq(s.owed, 0);
        assertFalse(s.shortfallOpen);
        stub.clearFaults();
        uint256 base = stub.logLength();
        ci.syncReputation(u[1]);
        assertEq(ci.memberStatus(u[1]).pendingNotices, 0);
        assertEq(stub.logLength() - base, 3);
        assertEq(stub.callLog(base), 1);
        assertEq(stub.callLog(base + 1), 2);
        assertEq(stub.callLog(base + 2), 4);
        assertEq(stub.activeCount(u[1]), 0, "opened then resolved: net zero");
    }

    function test_Redefault_WithOpenAndResolvedBothPending_LeavesASingleOpenNotice() public {
        Circle ci = _skipperCircle();
        stub.setFail(ALL);
        ci.coverDefault(u[1]);
        ci.coverDefault(u[1]);
        ci.coverDefault(u[1]);
        _repay(ci, 1); // pending 7
        ci.coverDefault(u[1]); // r3: debt recurs; RESOLVED is cancelled, the queued OPEN now describes reality
        Circle.MemberStatus memory s = ci.memberStatus(u[1]);
        assertTrue(s.shortfallOpen);
        assertEq(s.owed, 100e18);
        assertEq(s.pendingNotices, 3);
        stub.clearFaults();
        ci.syncReputation(u[1]);
        assertEq(stub.openCalls(), 1, "one episode, one open");
        assertEq(stub.resolvedCalls(), 0);
        assertEq(stub.activeCount(u[1]), 1);
        _repay(ci, 1);
        assertEq(stub.resolvedCalls(), 1);
        assertEq(stub.activeCount(u[1]), 0);
        assertEq(ci.memberStatus(u[1]).pendingNotices, 0);
    }

    function test_InsufficientGas_StarvedBeforeASecondNoticeRevertsTheWholeSync() public {
        Circle ci = _skipperCircle();
        stub.setFail(ALL);
        ci.coverDefault(u[1]);
        ci.coverDefault(u[1]);
        ci.coverDefault(u[1]); // DEFAULT | OPEN pending
        stub.clearFaults();
        // enough for the first attempt's guard, not for the guard in front of the second attempt
        (bool ok, bytes4 sel) = _callGas(address(ci), abi.encodeCall(Circle.syncReputation, (u[1])), 200_000);
        assertFalse(ok);
        assertEq(sel, Circle.InsufficientGas.selector);
        assertEq(stub.defaultCalls(), 0, "the first delivery was rolled back with the revert; nothing half-applied");
        assertEq(ci.memberStatus(u[1]).pendingNotices, 3);
        (ok,) = _callGas(address(ci), abi.encodeCall(Circle.syncReputation, (u[1])), 1_000_000);
        assertTrue(ok);
        assertEq(ci.memberStatus(u[1]).pendingNotices, 0);
    }

    function test_Completion_QueuedAndRetriedWhenRegistryFails() public {
        stub.setFail(ALL);
        Circle ci = _direct(3);
        _joinN(ci, 3);
        for (uint256 r; r < 3; ++r) {
            vm.warp(uint256(ci.startTime()) + r * D);
            for (uint256 i; i < 3; ++i) _pay(ci, i);
        }
        ci.finalize();
        assertTrue(ci.finalized(), "finalization is never blocked by registry faults");
        for (uint256 i; i < 3; ++i) assertEq(ci.memberStatus(u[i]).pendingNotices, 8);
        for (uint256 i; i < 3; ++i) {
            vm.prank(u[i]);
            ci.withdrawBond(); // exits unaffected
        }
        stub.clearFaults();
        for (uint256 i; i < 3; ++i) {
            ci.syncReputation(u[i]);
            assertEq(ci.memberStatus(u[i]).pendingNotices, 0);
        }
        assertEq(stub.completionCalls(), 3);
    }

    function test_Sync_NoPendingIsHarmlessAndNonMemberReverts() public {
        Circle ci = _skipperCircle();
        vm.recordLogs();
        ci.syncReputation(u[0]);
        assertEq(vm.getRecordedLogs().length, 0);
        vm.expectRevert(Circle.NotMember.selector);
        ci.syncReputation(u[5]);
    }

    // ---------- fault flavours never block value flows ----------

    function test_BurnAndHeavyRegistryNeverBlockClaimWithdrawLeaveTopUp() public {
        stub.setFactor(5000);
        Circle ci = _direct(4);
        _joinN(ci, 3);
        vm.prank(u[2]);
        ci.leave(); // pre-start exit with a hostile registry later
        _joinN4Rest(ci);
        stub.setBurn(ALL);
        for (uint256 r; r < 4; ++r) {
            vm.warp(uint256(ci.startTime()) + r * D);
            for (uint256 i; i < 4; ++i) if (i != 1) _pay(ci, i);
        }
        vm.warp(_dl(ci, 3) + 1);
        vm.prank(u[3]);
        ci.claimPayout(); // settles everything, registry burns all forwarded gas on each notice
        assertTrue(ci.memberStatus(u[1]).owed > 0);
        assertEq(stub.defaultCalls(), 0);
        stub.setBurn(0);
        stub.setHeavy(ALL);
        _repay(ci, 1);
        vm.prank(u[3]);
        ci.claimTopUp();
        vm.prank(u[0]);
        ci.withdrawBond();
        assertTrue(ci.finalized());
        stub.clearFaults();
        ci.syncReputation(u[1]);
        assertEq(ci.memberStatus(u[1]).pendingNotices, 0);
    }

    function _joinN4Rest(Circle ci) internal {
        // After u2 left, members are [u0,u1]; join u2 again and u3 to reach 4
        for (uint256 k = 2; k < 4; ++k) {
            uint256 bond = ci.requiredBond(u[k]);
            vm.startPrank(u[k]);
            tok.approve(address(ci), bond);
            ci.join();
            vm.stopPrank();
        }
    }

    function test_HeavyRegistryFitsOnlyWhenFullCapForwarded() public {
        // a registry write costing well over 100k gas (3 fresh SSTOREs plus its own bookkeeping) fits inside
        // the 150k cap that the guard guarantees is available
        stub.setHeavy(ALL);
        stub.setHeavyWrites(3);
        Circle ci = _skipperCircle();
        ci.coverDefault(u[1]);
        assertEq(stub.defaultCalls(), 1, "a registry needing >100k gas still receives a full cap");
        assertEq(ci.memberStatus(u[1]).pendingNotices, 0);
        // a registry needing more than the cap fails and leaves the notice pending
        stub.setHeavyWrites(10);
        ci.coverDefault(u[1]);
        ci.coverDefault(u[1]); // r2 opens a shortfall; OPEN cannot be delivered
        assertEq(ci.memberStatus(u[1]).pendingNotices, 2);
    }

    // ---------- gas guard: InsufficientGas ----------

    function test_InsufficientGas_SyncWithTooLittleGasRevertsInsteadOfSkipping() public {
        Circle ci = _skipperCircle();
        stub.setFail(ALL);
        ci.coverDefault(u[1]);
        stub.clearFaults();
        uint256 required = _required();
        uint256[3] memory budgets = [uint256(80_000), 120_000, 175_000];
        for (uint256 i; i < budgets.length; ++i) {
            (bool ok, bytes4 sel) = _callGas(address(ci), abi.encodeCall(Circle.syncReputation, (u[1])), budgets[i]);
            assertFalse(ok);
            assertEq(sel, Circle.InsufficientGas.selector, "starved sync reverts with InsufficientGas");
        }
        assertEq(ci.memberStatus(u[1]).pendingNotices, 1, "nothing was lost");
        (bool done,) = _callGas(address(ci), abi.encodeCall(Circle.syncReputation, (u[1])), required + 60_000);
        assertTrue(done);
        assertEq(ci.memberStatus(u[1]).pendingNotices, 0);
    }

    function test_InsufficientGas_ErrorCarriesRequiredAndAvailable() public {
        Circle ci = _skipperCircle();
        (bool ok, bytes memory ret) =
            address(ci).call{gas: 120_000}(abi.encodeCall(Circle.syncReputation, (u[0])));
        assertFalse(ok);
        assertEq(bytes4(ret), Circle.InsufficientGas.selector);
        uint256 required;
        uint256 available;
        assembly {
            required := mload(add(ret, 36))
            available := mload(add(ret, 68))
        }
        assertEq(required, _required());
        assertLt(available, required);
    }

    function test_InsufficientGas_CoverDefaultRevertsWholeCallWhenNoticesNeeded() public {
        Circle ci = _skipperCircle();
        (bool ok, bytes4 sel) = _callGas(address(ci), abi.encodeCall(Circle.coverDefault, (u[1])), 170_000);
        assertFalse(ok);
        assertEq(sel, Circle.InsufficientGas.selector);
        assertEq(ci.memberStatus(u[1]).nextRound, 0, "the cover rolled back; it cannot be forced through unnotified");
        assertFalse(ci.memberStatus(u[1]).defaulted);
        (ok,) = _callGas(address(ci), abi.encodeCall(Circle.coverDefault, (u[1])), 1_000_000);
        assertTrue(ok);
        assertEq(stub.defaultCalls(), 1);
    }

    function test_InsufficientGas_CoverWithoutNoticesNeedsNoSpecialGas() public {
        Circle ci = _skipperCircle();
        ci.coverDefault(u[1]); // DEFAULT delivered
        // r1 is u1's own round: already defaulted, no shortfall => no notices => cheap call is fine
        (bool ok,) = _callGas(address(ci), abi.encodeCall(Circle.coverDefault, (u[1])), 120_000);
        assertTrue(ok, "no pending notice, no gas requirement");
    }

    function test_InsufficientGas_RepayRevertsAtomicallyWhenStarved() public {
        Circle ci = _skipperCircle();
        ci.coverDefault(u[1]);
        ci.coverDefault(u[1]);
        ci.coverDefault(u[1]);
        uint256 bal = tok.balanceOf(u[1]);
        vm.startPrank(u[1]);
        tok.approve(address(ci), 50e18);
        (bool ok, bytes4 sel) = _callGas(address(ci), abi.encodeCall(Circle.repayShortfall, ()), 190_000);
        vm.stopPrank();
        assertFalse(ok);
        assertEq(sel, Circle.InsufficientGas.selector);
        assertEq(tok.balanceOf(u[1]), bal, "no tokens moved");
        assertEq(ci.memberStatus(u[1]).owed, 50e18, "debt still recorded");
        assertTrue(ci.memberStatus(u[1]).shortfallOpen);
        vm.startPrank(u[1]);
        (ok,) = _callGas(address(ci), abi.encodeCall(Circle.repayShortfall, ()), 1_000_000);
        vm.stopPrank();
        assertTrue(ok);
        assertEq(stub.activeCount(u[1]), 0);
    }

    function test_InsufficientGas_FinalizeCannotSkipCompletionNotices() public {
        Circle ci = _direct(3);
        _joinN(ci, 3);
        for (uint256 r; r < 3; ++r) {
            vm.warp(uint256(ci.startTime()) + r * D);
            for (uint256 i; i < 3; ++i) _pay(ci, i);
        }
        (bool ok, bytes4 sel) = _callGas(address(ci), abi.encodeCall(Circle.finalize, ()), 190_000);
        assertFalse(ok);
        assertEq(sel, Circle.InsufficientGas.selector);
        assertFalse(ci.finalized(), "starved finalization reverts; it is not silently completed");
        (ok,) = _callGas(address(ci), abi.encodeCall(Circle.finalize, ()), 2_000_000);
        assertTrue(ok);
        assertTrue(ci.finalized());
        assertEq(stub.completionCalls(), 3);
    }

    function test_OnTimeWritesAreBestEffortWithNoGasGuard() public {
        Circle ci = _direct(3);
        _joinN(ci, 3);
        stub.setBurn(16); // recordOnTime burns the whole 150k cap
        _pay(ci, 0);
        assertEq(ci.memberStatus(u[0]).nextRound, 1);
        assertEq(ci.roundInfo(0).pot, C);
        stub.setBurn(0);
        stub.setFail(16); // and plain reverts are swallowed too
        _pay(ci, 1);
        assertEq(ci.memberStatus(u[1]).nextRound, 1);
        assertEq(stub.onTimeCalls(), 0);
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
