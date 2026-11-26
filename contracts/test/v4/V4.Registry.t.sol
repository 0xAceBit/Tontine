// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {Vm} from "forge-std/Vm.sol";
import {V4Base} from "./helpers/V4Base.sol";
import {Circle} from "../../Circle.sol";
import {ReputationRegistry} from "../../ReputationRegistry.sol";
import {IReputationRegistry} from "../../interfaces/IReputationRegistry.sol";

/// REGISTRY on the BSC fork: write permissions, every event driven by a real circle,
/// tier/score boundaries, minCreditMembers gating and a "no admin surface" selector probe.
contract V4RegistryTest is V4Base {
    uint8 internal constant N = 4;

    // ------------------------------------------------------------------ helpers
    function _write(uint8 which, address member) internal {
        if (which == 0) registry.recordOnTime(member);
        else if (which == 1) registry.recordDefault(member);
        else if (which == 2) registry.recordShortfallOpened(member);
        else if (which == 3) registry.recordShortfallResolved(member);
        else registry.recordCompletion(member, C, N);
    }

    /// Approve first, so the next expectEmit sees the contribute() logs rather than the token's Approval.
    function _approvePay(Circle c, uint256 i) internal {
        vm.startPrank(u[i]);
        _tok(c).approve(address(c), c.contribution());
        vm.stopPrank();
    }

    function _approveRepay(Circle c, uint256 i) internal {
        uint128 owed = c.memberStatus(u[i]).owed;
        vm.startPrank(u[i]);
        _tok(c).approve(address(c), owed);
        vm.stopPrank();
    }

    function _regCircle() internal returns (address) {
        return address(_mk(USDC, N));
    }

    function _complete(address circle, address m, uint256 n) internal {
        vm.startPrank(circle);
        for (uint256 i; i < n; ++i) registry.recordCompletion(m, C, N);
        vm.stopPrank();
    }

    function _registryLogs(Vm.Log[] memory logs) internal view returns (uint256 n) {
        for (uint256 i; i < logs.length; ++i) if (logs[i].emitter == address(registry)) ++n;
    }

    function _rogue() internal returns (Circle) {
        return new Circle(
            Circle.Config({
                agentId: AGENT,
                registry: address(registry),
                token: USDC,
                contribution: uint128(C),
                memberCount: N,
                roundDuration: D,
                graceDuration: G,
                inviteHash: bytes32(0),
                creator: address(this)
            })
        );
    }

    // ------------------------------------------------------------------ registerCircle permissions
    function test_RegisterCircle_OnlyFactory_OncePerCircle() public {
        address fresh = _w("fresh-circle");
        address[4] memory bad = [stranger, address(this), u[0], address(registry)];
        for (uint256 i; i < bad.length; ++i) {
            vm.prank(bad[i]);
            vm.expectRevert(ReputationRegistry.NotFactory.selector);
            registry.registerCircle(fresh);
        }
        assertFalse(registry.isCircle(fresh));
        vm.prank(address(factory));
        vm.expectRevert(ReputationRegistry.ZeroAddress.selector);
        registry.registerCircle(address(0));

        vm.expectEmit(address(registry));
        emit ReputationRegistry.CircleRegistered(fresh);
        vm.prank(address(factory));
        registry.registerCircle(fresh);
        assertTrue(registry.isCircle(fresh));

        vm.prank(address(factory));
        vm.expectRevert(ReputationRegistry.AlreadyRegistered.selector);
        registry.registerCircle(fresh);
        assertEq(registry.factory(), address(factory));
        assertFalse(registry.isCircle(address(factory)), "the factory is not itself a circle");
    }

    function test_RegisterCircle_RealCircleCannotBeReRegistered() public {
        address c = _regCircle();
        assertTrue(registry.isCircle(c));
        assertTrue(factory.isCircle(c));
        vm.prank(address(factory));
        vm.expectRevert(ReputationRegistry.AlreadyRegistered.selector);
        registry.registerCircle(c);
        vm.prank(c); // a circle cannot register another circle
        vm.expectRevert(ReputationRegistry.NotFactory.selector);
        registry.registerCircle(_w("other"));
    }

    function test_CircleRegistered_EventOnCreate() public {
        address predicted = vm.computeCreateAddress(address(factory), vm.getNonce(address(factory)));
        assertFalse(registry.isCircle(predicted));
        vm.expectEmit(address(registry));
        emit ReputationRegistry.CircleRegistered(predicted);
        vm.prank(u[0]);
        address c = factory.createCircle(USDC, C, N, D, G);
        assertEq(c, predicted);
        assertTrue(registry.isCircle(c));
        assertEq(factory.circleCount(), 1);
    }

    // ------------------------------------------------------------------ record* permissions
    function test_Writes_RevertNotRegisteredCircle_ForEveryNonCircleCaller() public {
        Circle rogue = _rogue(); // a real Circle contract that the factory never registered
        assertFalse(registry.isCircle(address(rogue)));
        address[8] memory callers =
            [stranger, address(factory), address(this), address(rogue), address(registry), u[0], address(0xdead), AGENT];
        for (uint8 which; which < 5; ++which) {
            for (uint256 k; k < callers.length; ++k) {
                vm.prank(callers[k]);
                vm.expectRevert(ReputationRegistry.NotRegisteredCircle.selector);
                _write(which, u[1]);
            }
        }
        IReputationRegistry.Stats memory s = _stats(u[1]);
        assertEq(s.completedCircles + s.onTimeContributions + s.defaults, 0, "nothing was written");
        assertFalse(s.activeDefault);
    }

    function test_FactoryCreatedCircle_CanWrite_AllFiveEvents() public {
        address c = _regCircle();
        address m = u[5];
        vm.startPrank(c);
        vm.expectEmit(address(registry));
        emit ReputationRegistry.OnTimeRecorded(m, 1);
        registry.recordOnTime(m);
        vm.expectEmit(address(registry));
        emit ReputationRegistry.DefaultRecorded(m, 1);
        registry.recordDefault(m);
        vm.expectEmit(address(registry));
        emit ReputationRegistry.ShortfallOpened(m, 1);
        registry.recordShortfallOpened(m);
        vm.expectEmit(address(registry));
        emit ReputationRegistry.ShortfallResolved(m, 0);
        registry.recordShortfallResolved(m);
        vm.expectEmit(address(registry));
        emit ReputationRegistry.CompletionRecorded(m, 1, uint128(C));
        registry.recordCompletion(m, C, N);
        vm.stopPrank();
        IReputationRegistry.Stats memory s = _stats(m);
        assertEq(s.onTimeContributions, 1);
        assertEq(s.defaults, 1);
        assertEq(s.completedCircles, 1);
        assertFalse(s.activeDefault);
        assertEq(s.largestCleanContribution, C);
    }

    function test_UnregisteredCircle_OnTimeWriteIsSilentlyIgnored() public {
        Circle rogue = _rogue();
        for (uint256 i; i < N; ++i) {
            uint256 bond = rogue.requiredBond(u[i]);
            vm.startPrank(u[i]);
            _tok(rogue).approve(address(rogue), bond);
            rogue.join();
            vm.stopPrank();
        }
        _warpTo(_open(rogue, 0));
        _pay(rogue, 0); // best-effort write reverts inside the registry and is swallowed
        assertEq(rogue.memberStatus(u[0]).nextRound, 1, "payment itself succeeded");
        assertEq(_stats(u[0]).onTimeContributions, 0, "no reputation from an unregistered circle");
    }

    // ------------------------------------------------------------------ events driven by REAL circles
    function test_Event_OnTimeRecorded_OnlyByScheduledEnd() public {
        Circle ci = _mk(USDC, N);
        _joinAll(ci, N);
        _warpTo(_open(ci, 0));
        _approvePay(ci, 0);
        vm.expectEmit(address(registry));
        emit ReputationRegistry.OnTimeRecorded(u[0], 1);
        vm.prank(u[0]);
        ci.contribute();
        _warpTo(_end(ci, 0) + 1); // inside grace: accepted, but no registry event at all
        vm.recordLogs();
        _pay(ci, 1);
        assertEq(_registryLogs(vm.getRecordedLogs()), 0, "grace payment writes nothing to the registry");
        _warpTo(_open(ci, 1));
        _approvePay(ci, 0);
        vm.expectEmit(address(registry));
        emit ReputationRegistry.OnTimeRecorded(u[0], 2);
        vm.prank(u[0]);
        ci.contribute();
        assertEq(_stats(u[0]).onTimeContributions, 2);
        assertEq(_stats(u[1]).onTimeContributions, 0);
    }

    function test_Events_Default_ShortfallOpened_Resolved_FromRealCircle() public {
        _cleanCircle(USDT, C, N);
        _cleanCircle(USDT, C, N); // tier 5000 -> flat bond 150
        Circle ci = _mk(USDT, N);
        _joinAll(ci, N);
        assertEq(ci.memberStatus(u[3]).bond, 150e18);
        _warpTo(_dl(ci, N - 1) + 1);

        vm.expectEmit(address(registry));
        emit ReputationRegistry.DefaultRecorded(u[3], 1);
        _cover(ci, 3); // round 0: the bond covers it, so a default but no shortfall yet
        assertFalse(registry.hasActiveDefault(u[3]));
        assertEq(registry.score(u[3]), 200, "score untouched by a covered default");

        vm.expectEmit(address(registry));
        emit ReputationRegistry.ShortfallOpened(u[3], 1);
        _cover(ci, 3); // round 1: bond exhausted -> shortfall opens
        assertTrue(registry.hasActiveDefault(u[3]));
        assertEq(registry.score(u[3]), 0, "score 0 while activeDefaults > 0");
        assertEq(registry.tierOf(u[3]), 10000);
        assertEq(registry.bondFactorBps(u[3], C), 10000);

        vm.recordLogs();
        _cover(ci, 3); // round 2: more debt in the same episode, no second registry notice
        _cover(ci, 3); // round 3: own round
        assertEq(_registryLogs(vm.getRecordedLogs()), 0, "one default + one open episode per circle");
        assertEq(ci.memberStatus(u[3]).owed, 150e18);

        _approveRepay(ci, 3);
        vm.expectEmit(address(registry));
        emit ReputationRegistry.ShortfallResolved(u[3], 0);
        vm.prank(u[3]);
        ci.repayShortfall();
        assertFalse(registry.hasActiveDefault(u[3]));
        assertEq(registry.score(u[3]), 200, "score restored after repayment");
        assertEq(registry.tierOf(u[3]), 10000, "tier stays full forever after a default");
        assertEq(_stats(u[3]).defaults, 1);
    }

    function test_Event_CompletionRecorded_PerMemberOnFinalize() public {
        for (uint256 k = 1; k <= 2; ++k) {
            Circle ci = _make(USDT, C, N, D, G, u[0]);
            _joinAll(ci, N);
            _playClean(ci, N);
            for (uint256 i; i < N; ++i) {
                vm.expectEmit(address(registry));
                emit ReputationRegistry.CompletionRecorded(u[i], uint32(k), uint128(C));
            }
            ci.finalize();
            _withdrawAll(ci, N);
            for (uint256 i; i < N; ++i) assertEq(_stats(u[i]).completedCircles, k);
        }
    }

    // ------------------------------------------------------------------ minCreditMembers gating
    function test_MinCreditMembers_ThreeMemberCircleEarnsNothing() public {
        assertEq(registry.minCreditMembers(), 4);
        Circle ci = _make(USDT, C, 3, D, G, u[0]);
        _joinAll(ci, 3);
        _playClean(ci, 3);
        vm.recordLogs();
        ci.finalize();
        assertEq(_registryLogs(vm.getRecordedLogs()), 0, "no CompletionRecorded for an undersized circle");
        _withdrawAll(ci, 3);
        for (uint256 i; i < 3; ++i) {
            IReputationRegistry.Stats memory s = _stats(u[i]);
            assertEq(s.completedCircles, 0);
            assertEq(s.largestCleanContribution, 0);
            assertEq(s.onTimeContributions, 3, "on-time credit is independent of size");
            assertEq(registry.tierOf(u[i]), 10000);
            assertEq(registry.score(u[i]), 0);
        }
        assertEq(_bal(USDT, address(ci)), 0, "funds still settle perfectly");
        assertEq(_mk(USDT, N).requiredBond(u[0]), 3 * C, "still a full bond");
    }

    function test_MinCreditMembers_DirectBoundary() public {
        address c = _regCircle();
        address m = u[6];
        vm.startPrank(c);
        vm.recordLogs();
        registry.recordCompletion(m, C, 3);
        registry.recordCompletion(m, C, 2);
        registry.recordCompletion(m, uint256(type(uint128).max) + 1, 12); // too large: ignored
        assertEq(_registryLogs(vm.getRecordedLogs()), 0);
        assertEq(_stats(m).completedCircles, 0);
        vm.expectEmit(address(registry));
        emit ReputationRegistry.CompletionRecorded(m, 1, uint128(C));
        registry.recordCompletion(m, C, 4); // exactly the threshold
        registry.recordCompletion(m, C, 12);
        vm.stopPrank();
        assertEq(_stats(m).completedCircles, 2);
    }

    // ------------------------------------------------------------------ stats / score / tier boundaries
    function test_TierScoreBoundaries_AtCompletedCounts() public {
        address c = _regCircle();
        uint256[7] memory counts = [uint256(0), 1, 2, 3, 4, 5, 100];
        uint16[7] memory tierExp = [uint16(10000), 7500, 5000, 3000, 1500, 1500, 1500];
        uint256[7] memory scoreExp = [uint256(0), 100, 200, 300, 400, 500, 1000];
        address m = _w("tier-walker");
        uint256 done;
        for (uint256 k; k < counts.length; ++k) {
            _complete(c, m, counts[k] - done);
            done = counts[k];
            IReputationRegistry.Stats memory s = _stats(m);
            assertEq(s.completedCircles, counts[k]);
            assertEq(registry.tierOf(m), tierExp[k], "tierOf");
            assertEq(s.tierBps, tierExp[k], "stats.tierBps");
            assertEq(registry.bondFactorBps(m, C), tierExp[k], "bondFactorBps");
            assertEq(registry.score(m), scoreExp[k], "score");
            assertEq(s.defaults, 0);
            assertFalse(s.activeDefault);
        }
        for (uint256 i; i < 5; ++i) assertEq(registry.tierBpsAt(i), tierExp[i]);
        vm.expectRevert(ReputationRegistry.InvalidTierIndex.selector);
        registry.tierBpsAt(5);
        assertEq(registry.tierCount(), 5);
    }

    function test_ScoreCapsAtTenCompletions() public {
        address c = _regCircle();
        address m = _w("score-cap");
        _complete(c, m, 9);
        assertEq(registry.score(m), 900);
        _complete(c, m, 1);
        assertEq(registry.score(m), 1000);
        _complete(c, m, 2);
        assertEq(registry.score(m), 1000, "capped");
        assertEq(_stats(m).completedCircles, 12);
    }

    function test_AnyDefault_ForcesTier10000_AtEveryCount() public {
        address c = _regCircle();
        uint256[7] memory counts = [uint256(0), 1, 2, 3, 4, 5, 100];
        for (uint256 k; k < counts.length; ++k) {
            address m = _w(string.concat("defaulter", vm.toString(k)));
            _complete(c, m, counts[k]);
            vm.prank(c);
            registry.recordDefault(m);
            assertEq(registry.tierOf(m), 10000, "tierOf forced to 10000");
            assertEq(registry.bondFactorBps(m, C), 10000);
            assertEq(registry.bondFactorBps(m, 1), 10000, "even below the clean contribution");
            IReputationRegistry.Stats memory s = _stats(m);
            assertEq(s.tierBps, 10000);
            assertEq(s.defaults, 1);
            assertEq(s.completedCircles, counts[k], "completions are still counted");
            assertFalse(s.activeDefault, "a covered default is not an active default");
            uint256 expectScore = counts[k] > 10 ? 1000 : counts[k] * 100;
            assertEq(registry.score(m), expectScore);
        }
    }

    function test_ScoreZeroWhileActiveDefaults_CountedPerCircle() public {
        address c = _regCircle();
        address m = _w("active-default");
        _complete(c, m, 100);
        assertEq(registry.score(m), 1000);
        vm.startPrank(c);
        registry.recordShortfallOpened(m);
        registry.recordShortfallOpened(m);
        assertEq(registry.score(m), 0);
        assertTrue(registry.hasActiveDefault(m));
        assertTrue(_stats(m).activeDefault);
        vm.expectEmit(address(registry));
        emit ReputationRegistry.ShortfallResolved(m, 1);
        registry.recordShortfallResolved(m);
        assertEq(registry.score(m), 0, "still one unresolved circle");
        registry.recordShortfallResolved(m);
        assertEq(registry.score(m), 1000);
        assertFalse(registry.hasActiveDefault(m));
        vm.recordLogs();
        registry.recordShortfallResolved(m); // resolving at zero is a silent no-op
        vm.stopPrank();
        assertEq(_registryLogs(vm.getRecordedLogs()), 0);
        assertEq(registry.score(m), 1000);
    }

    function test_FarmingGuard_LargestCleanContribution() public {
        address c = _regCircle();
        address m = _w("farmer");
        vm.startPrank(c);
        registry.recordCompletion(m, C, N);
        registry.recordCompletion(m, C / 2, N);
        vm.stopPrank();
        assertEq(_stats(m).largestCleanContribution, C, "smaller clean circle never lowers the limit");
        assertEq(registry.bondFactorBps(m, C), 7500 - 2500, "2 completions -> tier 5000 at the limit");
        assertEq(registry.bondFactorBps(m, C + 1), 10000, "above the limit: full bond");
        vm.prank(c);
        registry.recordCompletion(m, 2 * C, N);
        assertEq(_stats(m).largestCleanContribution, 2 * C);
        assertEq(registry.bondFactorBps(m, 2 * C), 3000);
    }

    function test_ActiveDefaultsOverflow_Reverts() public {
        address c = _regCircle();
        address m = _w("overflow");
        vm.startPrank(c);
        for (uint256 i; i < type(uint16).max; ++i) registry.recordShortfallOpened(m);
        vm.expectRevert(ReputationRegistry.ActiveDefaultsOverflow.selector);
        registry.recordShortfallOpened(m);
        vm.stopPrank();
        assertTrue(registry.hasActiveDefault(m));
    }

    // ------------------------------------------------------------------ no admin surface
    function _sigs() internal pure returns (string[40] memory s) {
        s = [
            "owner()", "admin()", "pendingOwner()", "transferOwnership(address)", "renounceOwnership()",
            "acceptOwnership()", "setOwner(address)", "setAdmin(address)", "setFactory(address)",
            "setRegistry(address)", "setTiers(uint16[])", "setMinCreditMembers(uint8)", "setScore(address,uint256)",
            "setStats(address,uint32,uint32,uint32)", "resetRecord(address)", "clearDefault(address)",
            "forgiveDefault(address)", "pause()", "unpause()", "paused()", "upgradeTo(address)",
            "upgradeToAndCall(address,bytes)", "initialize()", "withdraw()", "withdraw(address)",
            "rescue(address,uint256)", "rescueTokens(address)", "sweep(address)", "grantRole(bytes32,address)",
            "revokeRole(bytes32,address)", "hasRole(bytes32,address)", "setToken(address)", "setAgentId(address)",
            "setAllowedToken(address,bool)", "execute(address,bytes)", "multicall(bytes[])",
            "delegatecall(address,bytes)", "kill()", "destroy()", "emergencyWithdraw()"
        ];
    }

    function _hasSelector(address target, bytes4 sel) internal view returns (bool) {
        bytes memory code = target.code;
        for (uint256 i; i + 4 <= code.length; ++i) {
            if (code[i] == sel[0] && code[i + 1] == sel[1] && code[i + 2] == sel[2] && code[i + 3] == sel[3]) {
                return true;
            }
        }
        return false;
    }

    function _probe(address target, address caller, string[40] memory sigs) internal {
        for (uint256 i; i < sigs.length; ++i) {
            bytes4 sel = bytes4(keccak256(bytes(sigs[i])));
            vm.prank(caller);
            (bool ok,) = target.call(abi.encodePacked(sel, bytes32(uint256(uint160(caller))), bytes32(0), bytes32(0)));
            assertFalse(ok, sigs[i]);
            assertFalse(_hasSelector(target, sel), sigs[i]);
        }
    }

    function test_NoAdminOrSetterSurface_RegistryFactoryCircle() public {
        string[40] memory sigs = _sigs();
        address c = _regCircle();
        _probe(address(registry), address(this), sigs); // deployer
        _probe(address(registry), address(factory), sigs); // the only privileged address
        _probe(address(registry), c, sigs); // a registered circle
        _probe(address(factory), address(this), sigs);
        _probe(c, u[0], sigs); // the circle's creator
        vm.deal(address(this), 1 ether);
        (bool ok,) = address(registry).call{value: 1}("");
        assertFalse(ok, "registry has no receive");
        (ok,) = address(registry).call(hex"deadbeef");
        assertFalse(ok, "registry has no fallback");
        (ok,) = c.call{value: 1}("");
        assertFalse(ok, "circle has no receive");
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
