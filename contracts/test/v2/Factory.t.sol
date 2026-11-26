// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {Vm} from "forge-std/Vm.sol";
import {V2Base} from "./helpers/V2Base.sol";
import {DecimalsToken} from "./helpers/Aux.sol";
import {Circle} from "../../Circle.sol";
import {CircleFactory} from "../../CircleFactory.sol";
import {MockStable} from "../../mocks/MockStable.sol";
import {ReputationRegistry} from "../../ReputationRegistry.sol";

contract FactoryTest is V2Base {
    // ---------- constructor ----------

    function test_Ctor_StoresImmutables() public {
        assertEq(factory.agentId(), address(agent));
        assertEq(address(factory.registry()), address(registry));
        assertEq(factory.usdc(), address(usdc));
        assertEq(factory.usdt(), address(usdt));
        assertEq(factory.circleCount(), 0);
        assertTrue(factory.allowedToken(address(usdc)));
        assertTrue(factory.allowedToken(address(usdt)));
        assertFalse(factory.allowedToken(address(0)));
        assertFalse(factory.allowedToken(makeAddr("other")));
    }

    function test_Ctor_RejectsZeroAndCodelessDependencies() public {
        address eoa = makeAddr("eoa");
        address[3] memory bad = [address(0), eoa, address(0xdead)];
        for (uint256 i; i < bad.length; ++i) {
            vm.expectRevert(abi.encodeWithSelector(CircleFactory.InvalidAddress.selector, bad[i]));
            new CircleFactory(bad[i], address(registry), address(usdc), address(usdt));
            vm.expectRevert(abi.encodeWithSelector(CircleFactory.InvalidAddress.selector, bad[i]));
            new CircleFactory(address(agent), bad[i], address(usdc), address(usdt));
            vm.expectRevert(abi.encodeWithSelector(CircleFactory.InvalidAddress.selector, bad[i]));
            new CircleFactory(address(agent), address(registry), bad[i], address(usdt));
            vm.expectRevert(abi.encodeWithSelector(CircleFactory.InvalidAddress.selector, bad[i]));
            new CircleFactory(address(agent), address(registry), address(usdc), bad[i]);
        }
    }

    function test_Ctor_RejectsIdenticalTokens() public {
        vm.expectRevert(CircleFactory.IdenticalTokens.selector);
        new CircleFactory(address(agent), address(registry), address(usdc), address(usdc));
    }

    function test_Ctor_RejectsNon18DecimalTokens() public {
        uint8[6] memory decs = [0, 6, 8, 17, 19, 255];
        for (uint256 i; i < decs.length; ++i) {
            DecimalsToken bad = new DecimalsToken(decs[i]);
            vm.expectRevert(abi.encodeWithSelector(CircleFactory.UnsupportedDecimals.selector, address(bad)));
            new CircleFactory(address(agent), address(registry), address(bad), address(usdt));
            vm.expectRevert(abi.encodeWithSelector(CircleFactory.UnsupportedDecimals.selector, address(bad)));
            new CircleFactory(address(agent), address(registry), address(usdc), address(bad));
        }
    }

    function test_Ctor_Accepts18DecimalTokens() public {
        DecimalsToken ok = new DecimalsToken(18);
        CircleFactory f = new CircleFactory(address(agent), address(registry), address(ok), address(usdt));
        assertEq(f.usdc(), address(ok));
    }

    function test_Ctor_TokenWithoutDecimalsReverts() public {
        // A contract with no decimals() (the Agent ID mock) cannot be a stablecoin.
        vm.expectRevert();
        new CircleFactory(address(agent), address(registry), address(agent), address(usdt));
    }

    function test_Wiring_PrecomputedFactoryAddressMatchesAndRegistryBindsToIt() public view {
        assertEq(registry.factory(), address(factory));
        assertEq(registry.minCreditMembers(), 5);
        assertEq(registry.tierCount(), 5);
    }

    function test_Wiring_RegistryBoundToAnotherFactoryMakesCreationFailSafely() public {
        // A registry whose factory is somebody else cannot register this factory's circles: creation reverts as a
        // whole (no unregistered, write-incapable circle is ever left behind) and nothing is counted.
        ReputationRegistry wrong = new ReputationRegistry(makeAddr("elsewhere"), _tiers(), 5);
        CircleFactory f = new CircleFactory(address(agent), address(wrong), address(usdc), address(usdt));
        vm.expectRevert(ReputationRegistry.NotFactory.selector);
        f.createCircle(address(usdc), C, 3, D, G);
        vm.expectRevert(ReputationRegistry.NotFactory.selector);
        f.createPrivateCircle(address(usdc), C, 3, D, G, bytes32(uint256(1)));
        assertEq(f.circleCount(), 0);
    }

    // ---------- createCircle ----------

    function test_CreateCircle_DeploysConfiguredRegisteredOpenCircle() public {
        vm.expectEmit(false, true, true, true, address(factory));
        emit CircleFactory.CircleCreated(address(0), u[3], address(usdc), C, 5, D, G, false);
        Circle c = _make(address(usdc), C, 5, D, G, u[3]);
        assertEq(address(c.agentId()), address(agent));
        assertEq(address(c.registry()), address(registry));
        assertEq(address(c.token()), address(usdc));
        assertEq(c.contribution(), C);
        assertEq(c.memberCount(), 5);
        assertEq(c.roundDuration(), D);
        assertEq(c.graceDuration(), G);
        assertEq(c.inviteHash(), bytes32(0));
        assertTrue(registry.isCircle(address(c)));
        assertTrue(factory.isCircle(address(c)));
        assertEq(factory.circleCount(), 1);
        assertFalse(c.state().inviteOnly);
    }

    function test_CreateCircle_EmitsCircleInitializedWithCreatorAndEnrollsNobody() public {
        vm.recordLogs();
        Circle c = _make(address(usdt), 7e18, 3, 1 days, 0, u[4]);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bool found;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == address(c) && logs[i].topics[0] == Circle.CircleInitialized.selector) {
                assertEq(logs[i].topics[1], bytes32(uint256(uint160(u[4]))));
                found = true;
            }
        }
        assertTrue(found, "CircleInitialized(creator) emitted by the circle");
        assertEq(c.getMembers().length, 0, "creator is not enrolled");
        assertFalse(c.memberStatus(u[4]).isMember);
        assertEq(address(c.token()), address(usdt));
        assertEq(c.graceDuration(), 0);
    }

    function test_CreateCircle_CreatorGetsNoPrivilege() public {
        Circle c = _make(address(usdc), C, 3, D, G, u[0]);
        // creator must join like anyone else, and cannot act as a member before joining
        vm.startPrank(u[0]);
        vm.expectRevert(Circle.NotMember.selector);
        c.leave();
        vm.expectRevert(Circle.NotMember.selector);
        c.claimPayout();
        vm.expectRevert(Circle.NotMember.selector);
        c.withdrawBond();
        vm.stopPrank();
    }

    function test_CreateCircle_TokenNotAllowed() public {
        MockStable other = new MockStable();
        vm.expectRevert(abi.encodeWithSelector(CircleFactory.TokenNotAllowed.selector, address(other)));
        factory.createCircle(address(other), C, 3, D, G);
        vm.expectRevert(abi.encodeWithSelector(CircleFactory.TokenNotAllowed.selector, address(0)));
        factory.createCircle(address(0), C, 3, D, G);
    }

    function test_CreateCircle_ContributionAboveUint128Rejected() public {
        vm.expectRevert(CircleFactory.InvalidContribution.selector);
        factory.createCircle(address(usdc), uint256(type(uint128).max) + 1, 3, D, G);
        vm.expectRevert(CircleFactory.InvalidContribution.selector);
        factory.createCircle(address(usdc), type(uint256).max, 3, D, G);
    }

    function test_CreateCircle_PropagatesCircleParameterValidation() public {
        vm.expectRevert(Circle.InvalidParameters.selector);
        factory.createCircle(address(usdc), 0, 3, D, G); // zero contribution
        vm.expectRevert(Circle.InvalidParameters.selector);
        factory.createCircle(address(usdc), C, 2, D, G); // too few
        vm.expectRevert(Circle.InvalidParameters.selector);
        factory.createCircle(address(usdc), C, 13, D, G); // too many
        vm.expectRevert(Circle.InvalidParameters.selector);
        factory.createCircle(address(usdc), C, 3, 1 days - 1, 0); // round too short
        vm.expectRevert(Circle.InvalidParameters.selector);
        factory.createCircle(address(usdc), C, 3, 90 days + 1, 0); // round too long
        vm.expectRevert(Circle.InvalidParameters.selector);
        factory.createCircle(address(usdc), C, 3, 2 days, 2 days + 1); // grace > round
        vm.expectRevert(Circle.InvalidParameters.selector);
        factory.createCircle(address(usdc), C, 3, 30 days, 7 days + 1); // grace > 7 days
        vm.expectRevert(Circle.InvalidParameters.selector);
        factory.createCircle(address(usdc), uint256(type(uint128).max), 12, D, G); // pot overflow
        assertEq(factory.circleCount(), 0, "failed creations register nothing");
    }

    function test_CreateCircle_BoundaryParametersAccepted() public {
        factory.createCircle(address(usdc), 1, 3, 1 days, 0);
        factory.createCircle(address(usdc), C, 12, 90 days, 7 days);
        factory.createCircle(address(usdc), C, 12, 1 days, 1 days);
        factory.createCircle(address(usdc), type(uint128).max / 12, 12, D, G);
        assertEq(factory.circleCount(), 4);
    }

    // ---------- createPrivateCircle ----------

    function test_CreatePrivateCircle_SetsHashAndEmits() public {
        bytes32 hash = keccak256(abi.encodePacked(bytes32("secret")));
        vm.expectEmit(false, true, true, true, address(factory));
        emit CircleFactory.CircleCreated(address(0), u[1], address(usdt), C, 4, D, G, true);
        vm.prank(u[1]);
        Circle c = Circle(factory.createPrivateCircle(address(usdt), C, 4, D, G, hash));
        assertEq(c.inviteHash(), hash);
        assertTrue(c.state().inviteOnly);
        assertTrue(registry.isCircle(address(c)));
        assertTrue(factory.isCircle(address(c)));
    }

    function test_CreatePrivateCircle_ZeroHashRejected() public {
        vm.expectRevert(CircleFactory.InvalidInviteHash.selector);
        factory.createPrivateCircle(address(usdc), C, 3, D, G, bytes32(0));
    }

    function test_CreatePrivateCircle_SharesTokenAndParameterValidation() public {
        MockStable other = new MockStable();
        vm.expectRevert(abi.encodeWithSelector(CircleFactory.TokenNotAllowed.selector, address(other)));
        factory.createPrivateCircle(address(other), C, 3, D, G, bytes32(uint256(1)));
        vm.expectRevert(CircleFactory.InvalidContribution.selector);
        factory.createPrivateCircle(address(usdc), uint256(type(uint128).max) + 1, 3, D, G, bytes32(uint256(1)));
        vm.expectRevert(Circle.InvalidParameters.selector);
        factory.createPrivateCircle(address(usdc), C, 2, D, G, bytes32(uint256(1)));
    }

    function test_CircleCountAndIsCircleAcrossManyCreations() public {
        address[] memory made = new address[](5);
        for (uint256 i; i < 5; ++i) {
            made[i] = address(_mk(3));
            assertEq(factory.circleCount(), i + 1);
        }
        for (uint256 i; i < 5; ++i) {
            assertTrue(factory.isCircle(made[i]));
            for (uint256 j = i + 1; j < 5; ++j) assertTrue(made[i] != made[j]);
        }
        assertFalse(factory.isCircle(makeAddr("random")));
        assertFalse(factory.isCircle(address(registry)));
    }

    function test_FactoryHasNoAdminSurface() public {
        string[9] memory probes = [
            "owner()",
            "admin()",
            "pause()",
            "setAllowedToken(address,bool)",
            "setRegistry(address)",
            "setAgentId(address)",
            "upgradeTo(address)",
            "rescue(address,uint256)",
            "transferOwnership(address)"
        ];
        for (uint256 i; i < probes.length; ++i) {
            assertFalse(_present(address(factory), probes[i]), probes[i]);
        }
        assertTrue(_present(address(factory), "circleCount()"), "probe helper positive control");
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
