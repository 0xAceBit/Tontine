// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {V2Base} from "./helpers/V2Base.sol";
import {Forwarder} from "./helpers/Aux.sol";
import {Circle} from "../../Circle.sol";
import {ReputationRegistry} from "../../ReputationRegistry.sol";
import {IReputationRegistry} from "../../interfaces/IReputationRegistry.sol";

/// GROUP 1: who may write to the registry. Only circles registered by the immutable factory may write records,
/// and a circle only ever passes its own seat holders (see test_CircleOnlyReportsItsOwnSeats).
contract RegistryPermissionsTest is V2Base {
    Forwarder internal fwd;
    address internal victim;

    function setUp() public override {
        super.setUp();
        fwd = new Forwarder();
        victim = u[7];
    }

    function _writers() internal view returns (bytes[5] memory w) {
        w[0] = abi.encodeCall(registry.recordOnTime, (victim));
        w[1] = abi.encodeCall(registry.recordDefault, (victim));
        w[2] = abi.encodeCall(registry.recordShortfallOpened, (victim));
        w[3] = abi.encodeCall(registry.recordShortfallResolved, (victim));
        w[4] = abi.encodeCall(registry.recordCompletion, (victim, C, 12));
    }

    /// Typed call of writer `which` (0..4) as the currently pranked caller.
    function _write(uint256 which) internal {
        if (which == 0) registry.recordOnTime(victim);
        else if (which == 1) registry.recordDefault(victim);
        else if (which == 2) registry.recordShortfallOpened(victim);
        else if (which == 3) registry.recordShortfallResolved(victim);
        else registry.recordCompletion(victim, C, 12);
    }

    function _assertRecordUntouched() internal view {
        assertEq(registry.stats(victim).onTimeContributions, 0);
        assertEq(registry.stats(victim).defaults, 0);
        assertEq(registry.stats(victim).completedCircles, 0);
        assertFalse(registry.hasActiveDefault(victim));
        assertEq(registry.stats(victim).largestCleanContribution, 0);
    }

    function test_EveryWriterRevertsForEOA() public {
        address[3] memory callers = [stranger, u[0], victim]; // victim writing about itself is still refused
        for (uint256 k; k < callers.length; ++k) {
            for (uint256 i; i < 5; ++i) {
                vm.prank(callers[k]);
                vm.expectRevert(ReputationRegistry.NotRegisteredCircle.selector);
                _write(i);
            }
        }
        _assertRecordUntouched();
    }

    function test_EveryWriterRevertsForFactoryItself() public {
        // The factory registers circles but is not itself a circle and cannot write records.
        for (uint256 i; i < 5; ++i) {
            vm.prank(address(factory));
            vm.expectRevert(ReputationRegistry.NotRegisteredCircle.selector);
            _write(i);
        }
        assertFalse(registry.isCircle(address(factory)));
        _assertRecordUntouched();
    }

    function test_EveryWriterRevertsForUnregisteredContract() public {
        bytes[5] memory w = _writers();
        for (uint256 i; i < 5; ++i) {
            (bool ok, bytes memory ret) = fwd.fwd(address(registry), w[i]);
            assertFalse(ok);
            assertEq(bytes4(ret), ReputationRegistry.NotRegisteredCircle.selector);
        }
        _assertRecordUntouched();
    }

    function test_UnregisteredCircleWithSameConfigCannotWrite() public {
        // A genuine Circle contract deployed directly (not through the factory) is not registered.
        Circle rogue = new Circle(
            Circle.Config(address(agent), address(registry), address(usdc), uint128(C), 3, D, G, bytes32(0), u[0])
        );
        assertFalse(registry.isCircle(address(rogue)));
        for (uint256 i; i < 3; ++i) {
            uint256 bond = rogue.requiredBond(u[i]);
            vm.startPrank(u[i]);
            usdc.approve(address(rogue), bond);
            rogue.join();
            vm.stopPrank();
        }
        // A rogue circle's own best-effort writes are silently refused: on-time credit is not recorded.
        vm.startPrank(u[0]);
        usdc.approve(address(rogue), C);
        rogue.contribute();
        vm.stopPrank();
        assertEq(registry.stats(u[0]).onTimeContributions, 0);
        // And after a default its recordDefault is refused too (notice stays pending, retryable).
        vm.warp(block.timestamp + 3 * D + G + 1);
        rogue.coverDefault(u[1]);
        assertEq(registry.stats(u[1]).defaults, 0);
        assertEq(rogue.memberStatus(u[1]).pendingNotices, 1);
    }

    function test_RegisterCircleOnlyFactory() public {
        address fake = makeAddr("fake");
        // the test contract deployed the registry; being the deployer grants no power
        vm.expectRevert(ReputationRegistry.NotFactory.selector);
        registry.registerCircle(fake);
        vm.prank(stranger);
        vm.expectRevert(ReputationRegistry.NotFactory.selector);
        registry.registerCircle(fake);
        vm.prank(address(fwd));
        vm.expectRevert(ReputationRegistry.NotFactory.selector);
        registry.registerCircle(fake);
        assertFalse(registry.isCircle(fake));
    }

    function test_RegisterCircleByFactoryAddressOnceOnly() public {
        // Pranking as the factory (it has no code path for arbitrary registration) proves the registry-side rules.
        address ci = makeAddr("ci");
        vm.startPrank(address(factory));
        vm.expectEmit(true, false, false, false, address(registry));
        emit ReputationRegistry.CircleRegistered(ci);
        registry.registerCircle(ci);
        assertTrue(registry.isCircle(ci));
        vm.expectRevert(ReputationRegistry.AlreadyRegistered.selector);
        registry.registerCircle(ci);
        vm.expectRevert(ReputationRegistry.ZeroAddress.selector);
        registry.registerCircle(address(0));
        vm.stopPrank();
    }

    function test_FactoryCreatesAndRegistersEachCircleExactlyOnce() public {
        Circle a = _mk(3);
        Circle b = _mk(3);
        assertTrue(registry.isCircle(address(a)));
        assertTrue(registry.isCircle(address(b)));
        assertTrue(address(a) != address(b));
        vm.prank(address(factory));
        vm.expectRevert(ReputationRegistry.AlreadyRegistered.selector);
        registry.registerCircle(address(a));
    }

    function test_FactoryExposesNoWayToRegisterOrWrite() public {
        string[8] memory probes = [
            "registerCircle(address)",
            "recordDefault(address)",
            "recordOnTime(address)",
            "recordCompletion(address,uint256,uint8)",
            "recordShortfallOpened(address)",
            "setRegistry(address)",
            "register(address)",
            "forceRegister(address)"
        ];
        for (uint256 i; i < probes.length; ++i) {
            assertFalse(_present(address(factory), probes[i]), probes[i]);
        }
    }

    function test_CircleOnlyReportsItsOwnSeats() public {
        // Enforceability: the registry cannot check that a registered circle reports a real member, so this is
        // a property of Circle's code. Prove it end-to-end: every registry write a circle makes names a seat
        // holder of that circle, and a bystander with an Agent ID is never touched.
        Circle c = _mk(3);
        _joinAll(c, 3);
        address bystander = u[10];
        vm.warp(_dl(c, 2) + 1);
        c.finalize();
        for (uint256 i; i < 3; ++i) {
            assertGt(registry.stats(u[i]).defaults, 0); // all three skipped everything
        }
        assertEq(registry.stats(bystander).defaults, 0);
        assertEq(registry.stats(bystander).onTimeContributions, 0);
        assertFalse(registry.hasActiveDefault(bystander));
        // coverDefault / syncReputation reject non-members before any registry interaction
        vm.expectRevert(Circle.NotMember.selector);
        c.coverDefault(bystander);
        vm.expectRevert(Circle.NotMember.selector);
        c.syncReputation(bystander);
    }

    function test_NoWriterReachableViaCircleForNonMembersOrOtherCircles() public {
        // A member of circle A cannot cause records for a member of circle B through circle A.
        Circle a = _mk(3);
        Circle b = _mk(3);
        _joinAll(a, 3);
        for (uint256 i = 3; i < 6; ++i) _join(b, i);
        vm.warp(_dl(a, 2) + 1);
        a.finalize();
        for (uint256 i = 3; i < 6; ++i) {
            vm.expectRevert(Circle.NotMember.selector);
            a.coverDefault(u[i]);
            assertEq(registry.stats(u[i]).defaults, 0);
        }
    }

    function test_SelectorProbesFindNoAdminOrSetterFunctions() public {
        string[26] memory probes = [
            "owner()",
            "admin()",
            "governance()",
            "operator()",
            "pause()",
            "unpause()",
            "paused()",
            "transferOwnership(address)",
            "renounceOwnership()",
            "setFactory(address)",
            "setOwner(address)",
            "setAdmin(address)",
            "setTiers(uint16[])",
            "setTier(uint256,uint16)",
            "setMinCreditMembers(uint8)",
            "setRecord(address,uint32)",
            "setDefaults(address,uint32)",
            "setCompleted(address,uint32)",
            "setScore(address,uint256)",
            "clearDefault(address)",
            "forgive(address)",
            "reset(address)",
            "upgradeTo(address)",
            "upgradeToAndCall(address,bytes)",
            "rescue(address,uint256)",
            "withdraw(uint256)"
        ];
        for (uint256 i; i < probes.length; ++i) {
            assertFalse(_present(address(registry), probes[i]), probes[i]);
        }
        // Same for a circle: nothing admin-like.
        Circle c = _mk(3);
        string[10] memory cp = [
            "owner()",
            "admin()",
            "pause()",
            "setRegistry(address)",
            "setToken(address)",
            "rescue(address,uint256)",
            "sweep(address)",
            "kick(address)",
            "forceWithdraw(address)",
            "transferSeat(address)"
        ];
        for (uint256 i; i < cp.length; ++i) {
            assertFalse(_present(address(c), cp[i]), cp[i]);
        }
    }

    /// Positive control: the same calls succeed for a circle the factory registered, so the reverts above are
    /// caused by the missing registration and not by a broken fixture.
    function test_RegisteredCircleCanWrite_PositiveControl() public {
        Circle c = _mk(3);
        assertTrue(registry.isCircle(address(c)));
        for (uint256 i; i < 5; ++i) {
            vm.prank(address(c));
            _write(i);
        }
        assertEq(registry.stats(victim).onTimeContributions, 1);
        assertEq(registry.stats(victim).defaults, 1);
        assertEq(registry.stats(victim).completedCircles, 1);
        assertFalse(registry.hasActiveDefault(victim), "opened then resolved");
    }

    function testFuzz_NoUnregisteredCallerCanWriteAnyRecord(address caller, address who, uint8 which, uint256 amount)
        public
    {
        vm.assume(!registry.isCircle(caller));
        vm.prank(caller);
        vm.expectRevert(ReputationRegistry.NotRegisteredCircle.selector);
        if (which % 5 == 0) registry.recordOnTime(who);
        else if (which % 5 == 1) registry.recordDefault(who);
        else if (which % 5 == 2) registry.recordShortfallOpened(who);
        else if (which % 5 == 3) registry.recordShortfallResolved(who);
        else registry.recordCompletion(who, amount, 12);
        IReputationRegistry.Stats memory s = registry.stats(who);
        assertEq(s.completedCircles + s.onTimeContributions + s.defaults, 0);
        assertFalse(s.activeDefault);
        assertEq(s.largestCleanContribution, 0);
    }

    function testFuzz_OnlyTheFactoryRegistersCircles(address caller, address circle) public {
        vm.assume(caller != address(factory));
        vm.prank(caller);
        vm.expectRevert(ReputationRegistry.NotFactory.selector);
        registry.registerCircle(circle);
        assertFalse(registry.isCircle(circle));
    }

    function test_FactoryAndRegistryAreImmutablyWired() public view {
        assertEq(registry.factory(), address(factory));
        assertEq(address(factory.registry()), address(registry));
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
