// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {Test, Vm} from "forge-std/Test.sol";
import {ReputationRegistry} from "../../ReputationRegistry.sol";
import {IReputationRegistry} from "../../interfaces/IReputationRegistry.sol";

/// Registry record semantics: events for every state change, score, stats, completion credit threshold,
/// on-time counting, active-default counter edge cases and saturation. Writers are driven as a registered circle.
contract RegistryRecordsTest is Test {
    address internal circ = makeAddr("circ");
    address internal m = makeAddr("member");
    ReputationRegistry internal reg;

    function setUp() public {
        uint16[] memory t = new uint16[](5);
        t[0] = 10000;
        t[1] = 7500;
        t[2] = 5000;
        t[3] = 3000;
        t[4] = 1500;
        reg = new ReputationRegistry(address(this), t, 5);
        reg.registerCircle(circ);
    }

    /// Packed Record layout (slot 1 mapping): completed[0..31] onTime[32..63] defaults[64..95]
    /// activeDefaults[96..111] largestClean[112..239]. Used ONLY to reach saturation values that would need
    /// billions of calls.
    function _poke(address who, uint256 completed, uint256 onTime, uint256 defaults_, uint256 active) internal {
        bytes32 slot = keccak256(abi.encode(who, uint256(1)));
        uint256 old = uint256(vm.load(address(reg), slot));
        uint256 largest = old >> 112;
        vm.store(address(reg), slot, bytes32(completed | (onTime << 32) | (defaults_ << 64) | (active << 96) | (largest << 112)));
    }

    // ---------- events: every state change emits ----------

    function test_RecordOnTime_CountsAndEmits() public {
        vm.startPrank(circ);
        vm.expectEmit(true, false, false, true, address(reg));
        emit ReputationRegistry.OnTimeRecorded(m, 1);
        reg.recordOnTime(m);
        vm.expectEmit(true, false, false, true, address(reg));
        emit ReputationRegistry.OnTimeRecorded(m, 2);
        reg.recordOnTime(m);
        vm.stopPrank();
        assertEq(reg.stats(m).onTimeContributions, 2);
    }

    function test_RecordDefault_CountsAndEmits() public {
        vm.startPrank(circ);
        vm.expectEmit(true, false, false, true, address(reg));
        emit ReputationRegistry.DefaultRecorded(m, 1);
        reg.recordDefault(m);
        vm.expectEmit(true, false, false, true, address(reg));
        emit ReputationRegistry.DefaultRecorded(m, 2);
        reg.recordDefault(m);
        vm.stopPrank();
        assertEq(reg.stats(m).defaults, 2);
        // a plain default (no shortfall) never blocks joins
        assertFalse(reg.hasActiveDefault(m));
    }

    function test_ShortfallOpenAndResolve_CountAndEmit() public {
        vm.startPrank(circ);
        vm.expectEmit(true, false, false, true, address(reg));
        emit ReputationRegistry.ShortfallOpened(m, 1);
        reg.recordShortfallOpened(m);
        assertTrue(reg.hasActiveDefault(m));
        vm.expectEmit(true, false, false, true, address(reg));
        emit ReputationRegistry.ShortfallOpened(m, 2);
        reg.recordShortfallOpened(m);
        vm.expectEmit(true, false, false, true, address(reg));
        emit ReputationRegistry.ShortfallResolved(m, 1);
        reg.recordShortfallResolved(m);
        assertTrue(reg.hasActiveDefault(m), "one circle still unresolved");
        vm.expectEmit(true, false, false, true, address(reg));
        emit ReputationRegistry.ShortfallResolved(m, 0);
        reg.recordShortfallResolved(m);
        vm.stopPrank();
        assertFalse(reg.hasActiveDefault(m));
    }

    function test_ResolveAtZero_IsSilentNoOp() public {
        vm.recordLogs();
        vm.prank(circ);
        reg.recordShortfallResolved(m);
        assertEq(vm.getRecordedLogs().length, 0, "no event when nothing to resolve");
        assertFalse(reg.hasActiveDefault(m));
    }

    function test_RecordCompletion_CreditsAndEmits() public {
        vm.startPrank(circ);
        vm.expectEmit(true, false, false, true, address(reg));
        emit ReputationRegistry.CompletionRecorded(m, 1, 100e18);
        reg.recordCompletion(m, 100e18, 5);
        vm.expectEmit(true, false, false, true, address(reg));
        emit ReputationRegistry.CompletionRecorded(m, 2, 100e18); // smaller circle keeps the larger limit
        reg.recordCompletion(m, 40e18, 12);
        vm.stopPrank();
        IReputationRegistry.Stats memory s = reg.stats(m);
        assertEq(s.completedCircles, 2);
        assertEq(s.largestCleanContribution, 100e18);
        assertEq(s.tierBps, 5000);
    }

    function test_Completion_ThresholdBoundaryAtMinCreditMembers() public {
        vm.recordLogs();
        vm.startPrank(circ);
        for (uint8 n = 3; n < 5; ++n) reg.recordCompletion(m, 1e18, n); // 3 and 4 members: no credit
        assertEq(vm.getRecordedLogs().length, 0, "ignored completions emit nothing");
        assertEq(reg.stats(m).completedCircles, 0);
        reg.recordCompletion(m, 1e18, 5); // exactly the threshold: credit
        vm.stopPrank();
        assertEq(reg.stats(m).completedCircles, 1);
    }

    function test_Completion_ContributionAboveUint128IsIgnored() public {
        vm.recordLogs();
        vm.prank(circ);
        reg.recordCompletion(m, uint256(type(uint128).max) + 1, 12);
        assertEq(vm.getRecordedLogs().length, 0);
        assertEq(reg.stats(m).completedCircles, 0);
        vm.prank(circ);
        reg.recordCompletion(m, type(uint128).max, 12); // the maximum representable value is accepted
        assertEq(reg.stats(m).largestCleanContribution, type(uint128).max);
    }

    // ---------- score / stats ----------

    function test_Score_IsMin10CompletedTimes100_AndZeroWhileActiveDefault() public {
        assertEq(reg.score(m), 0);
        vm.startPrank(circ);
        for (uint256 n = 1; n <= 12; ++n) {
            reg.recordCompletion(m, 1e18, 5);
            assertEq(reg.score(m), (n > 10 ? 10 : n) * 100);
        }
        reg.recordShortfallOpened(m);
        assertEq(reg.score(m), 0, "zero while a shortfall is unresolved");
        reg.recordShortfallResolved(m);
        assertEq(reg.score(m), 1000, "restored after resolution, capped at 1000");
        reg.recordDefault(m);
        assertEq(reg.score(m), 1000, "a lifetime default alone does not zero the score");
        vm.stopPrank();
    }

    function test_Score_ZeroWithAnyOfSeveralOpenShortfalls() public {
        vm.startPrank(circ);
        reg.recordCompletion(m, 1e18, 5);
        reg.recordShortfallOpened(m);
        reg.recordShortfallOpened(m);
        reg.recordShortfallResolved(m);
        assertEq(reg.score(m), 0);
        reg.recordShortfallResolved(m);
        assertEq(reg.score(m), 100);
        vm.stopPrank();
    }

    function test_Stats_StructReflectsAllFields() public {
        vm.startPrank(circ);
        reg.recordOnTime(m);
        reg.recordOnTime(m);
        reg.recordDefault(m);
        reg.recordCompletion(m, 7e18, 8);
        reg.recordShortfallOpened(m);
        vm.stopPrank();
        IReputationRegistry.Stats memory s = reg.stats(m);
        assertEq(s.completedCircles, 1);
        assertEq(s.onTimeContributions, 2);
        assertEq(s.defaults, 1);
        assertTrue(s.activeDefault);
        assertEq(s.largestCleanContribution, 7e18);
        assertEq(s.tierBps, 10000); // lifetime default pins the tier
    }

    function test_Views_DefaultsForUnknownWallet() public {
        IReputationRegistry.Stats memory s = reg.stats(makeAddr("nobody"));
        assertEq(s.completedCircles + s.onTimeContributions + s.defaults, 0);
        assertFalse(s.activeDefault);
        assertEq(s.largestCleanContribution, 0);
        assertEq(s.tierBps, 10000);
        assertEq(reg.score(makeAddr("nobody")), 0);
    }

    function test_RecordsAreKeyedByAddress_NotShared() public {
        address other = makeAddr("other");
        vm.startPrank(circ);
        reg.recordDefault(m);
        reg.recordShortfallOpened(m);
        reg.recordOnTime(m);
        reg.recordCompletion(m, 1e18, 5);
        vm.stopPrank();
        IReputationRegistry.Stats memory s = reg.stats(other);
        assertEq(s.defaults + s.onTimeContributions + s.completedCircles, 0);
        assertFalse(reg.hasActiveDefault(other));
    }

    // ---------- saturation / overflow ----------

    function test_Counters_SaturateInsteadOfOverflowing() public {
        _poke(m, type(uint32).max, type(uint32).max, type(uint32).max, 0);
        vm.startPrank(circ);
        vm.expectEmit(true, false, false, true, address(reg));
        emit ReputationRegistry.OnTimeRecorded(m, type(uint32).max);
        reg.recordOnTime(m);
        vm.expectEmit(true, false, false, true, address(reg));
        emit ReputationRegistry.DefaultRecorded(m, type(uint32).max);
        reg.recordDefault(m);
        reg.recordCompletion(m, 1e18, 5);
        vm.stopPrank();
        IReputationRegistry.Stats memory s = reg.stats(m);
        assertEq(s.onTimeContributions, type(uint32).max);
        assertEq(s.defaults, type(uint32).max);
        assertEq(s.completedCircles, type(uint32).max);
        assertEq(s.largestCleanContribution, 1e18, "limit still updates when the count is saturated");
    }

    function test_ShortfallCounter_RevertsAtUint16Max_AndResolvesBack() public {
        _poke(m, 0, 0, 0, type(uint16).max);
        vm.startPrank(circ);
        vm.expectRevert(ReputationRegistry.ActiveDefaultsOverflow.selector);
        reg.recordShortfallOpened(m);
        vm.expectEmit(true, false, false, true, address(reg));
        emit ReputationRegistry.ShortfallResolved(m, type(uint16).max - 1);
        reg.recordShortfallResolved(m);
        reg.recordShortfallOpened(m); // room again
        vm.stopPrank();
        assertTrue(reg.hasActiveDefault(m));
    }

    function test_ReaderViewsDoNotRevertForExtremeInputs() public view {
        assertEq(reg.bondFactorBps(m, type(uint256).max), 10000);
        assertEq(reg.bondFactorBps(address(0), 0), 10000);
        assertEq(reg.tierOf(address(0)), 10000);
    }

    function testFuzz_ActiveCounterNeverUnderflowsUnderRandomOpenResolve(uint256 seed) public {
        uint256 model;
        vm.startPrank(circ);
        for (uint256 i; i < 40; ++i) {
            seed = uint256(keccak256(abi.encode(seed, i)));
            if (seed & 1 == 1) {
                reg.recordShortfallOpened(m);
                ++model;
            } else {
                reg.recordShortfallResolved(m);
                if (model != 0) --model;
            }
            assertEq(reg.hasActiveDefault(m), model != 0);
        }
        vm.stopPrank();
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
