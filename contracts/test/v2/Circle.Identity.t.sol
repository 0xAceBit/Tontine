// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {Test} from "forge-std/Test.sol";
import {Circle} from "../../Circle.sol";
import {MockStable} from "../../mocks/MockStable.sol";
import {RevocableAgentId} from "./helpers/Aux.sol";
import {StubRegistry} from "./helpers/StubRegistry.sol";

/// The Agent ID gate: required to join and to contribute, never required to exit, repay, claim or settle.
/// Also: registry read faults block only joins. Direct circle, 50% bond so shortfalls exist.
contract CircleIdentityTest is Test {
    uint256 internal constant C = 100e18;
    uint32 internal constant D = 7 days;
    uint32 internal constant G = 2 days;

    RevocableAgentId internal ids;
    MockStable internal tok;
    StubRegistry internal stub;
    Circle internal ci;
    address[] internal u;

    function setUp() public {
        vm.warp(1_700_000_000);
        ids = new RevocableAgentId();
        tok = new MockStable();
        stub = new StubRegistry();
        stub.setFactor(5000);
        for (uint256 i; i < 4; ++i) {
            address a = makeAddr(string.concat("i", vm.toString(i)));
            u.push(a);
            ids.mint(a);
            tok.mint(a, 1_000_000e18);
        }
        ci = new Circle(
            Circle.Config(address(ids), address(stub), address(tok), uint128(C), 3, D, G, bytes32(0), address(this))
        );
    }

    function _join(uint256 i) internal {
        uint256 bond = ci.requiredBond(u[i]);
        vm.startPrank(u[i]);
        tok.approve(address(ci), bond);
        ci.join();
        vm.stopPrank();
    }

    function _pay(uint256 i) internal {
        vm.startPrank(u[i]);
        tok.approve(address(ci), C);
        ci.contribute();
        vm.stopPrank();
    }

    function _dl(uint256 r) internal view returns (uint256) {
        return uint256(ci.startTime()) + (r + 1) * D + G;
    }

    function _start() internal {
        for (uint256 i; i < 3; ++i) _join(i);
    }

    // ---------- required to join ----------

    function test_Join_NeedsAnAgentIdAndIsRefusedAfterRevocation() public {
        ids.burnAll(u[0]);
        uint256 bond = ci.requiredBond(u[0]);
        vm.startPrank(u[0]);
        tok.approve(address(ci), bond);
        vm.expectRevert(Circle.NoAgentId.selector);
        ci.join();
        vm.stopPrank();
        ids.mint(u[0]);
        _join(0);
        assertTrue(ci.memberStatus(u[0]).isMember);
    }

    function test_Join_IdentityContractFailureBlocksJoin() public {
        ids.setBroken(true);
        uint256 bond = ci.requiredBond(u[0]);
        vm.startPrank(u[0]);
        tok.approve(address(ci), bond);
        vm.expectRevert(bytes("agent id broken"));
        ci.join();
        vm.stopPrank();
    }

    // ---------- required to contribute ----------

    function test_Contribute_RequiresIdHeldNow() public {
        _start();
        ids.burnAll(u[0]);
        vm.startPrank(u[0]);
        tok.approve(address(ci), C);
        vm.expectRevert(Circle.AgentIdNotHeld.selector);
        ci.contribute();
        vm.stopPrank();
        assertEq(ci.memberStatus(u[0]).nextRound, 0);
        ids.mint(u[0]);
        _pay(0);
        assertEq(ci.memberStatus(u[0]).nextRound, 1);
    }

    function test_Contribute_IdentityContractFailureBlocksPaymentOnly() public {
        _start();
        ids.setBroken(true);
        vm.startPrank(u[0]);
        tok.approve(address(ci), C);
        vm.expectRevert(bytes("agent id broken"));
        ci.contribute();
        vm.stopPrank();
    }

    // ---------- never required to exit / settle / repay ----------

    function test_EverythingElseWorksWithoutAnyAgentId() public {
        _start();
        for (uint256 r; r < 3; ++r) {
            vm.warp(uint256(ci.startTime()) + r * D);
            _pay(1);
            _pay(2);
        }
        for (uint256 i; i < 4; ++i) ids.burnAll(u[i]); // everyone loses their ID mid-circle
        ids.setBroken(true); // and the identity contract itself becomes unreadable
        vm.warp(_dl(2) + 1);
        for (uint256 k; k < 3; ++k) ci.coverDefault(u[0]); // permissionless settle
        assertEq(ci.memberStatus(u[0]).owed, C);

        vm.startPrank(u[0]);
        tok.approve(address(ci), C);
        ci.repayShortfall(); // repay without identity
        vm.stopPrank();

        vm.prank(u[2]);
        ci.claimTopUp(); // slot 2 is the shortfall round's recipient
        for (uint256 i; i < 3; ++i) {
            vm.prank(u[i]);
            ci.claimPayout();
        }
        ci.finalize();
        assertTrue(ci.finalized());
        vm.prank(u[1]);
        ci.withdrawBond();
        ci.syncReputation(u[0]);
    }

    function test_LeaveWorksWithoutIdentityBeforeStart() public {
        _join(0);
        ids.burnAll(u[0]);
        ids.setBroken(true);
        uint256 before = tok.balanceOf(u[0]);
        vm.prank(u[0]);
        ci.leave();
        assertGt(tok.balanceOf(u[0]), before);
    }

    // ---------- registry read faults ----------

    function test_RegistryReadFaultsNeverBlockAnythingAfterJoin() public {
        _start();
        stub.setRevertFactor(true);
        stub.setRevertActive(true);
        for (uint256 r; r < 3; ++r) {
            vm.warp(uint256(ci.startTime()) + r * D);
            _pay(1);
            _pay(2);
        }
        vm.warp(_dl(2) + 1);
        for (uint256 k; k < 3; ++k) ci.coverDefault(u[0]);
        vm.startPrank(u[0]);
        tok.approve(address(ci), C);
        ci.repayShortfall();
        vm.stopPrank();
        for (uint256 i; i < 3; ++i) {
            vm.prank(u[i]);
            ci.claimPayout();
        }
        vm.prank(u[1]);
        ci.withdrawBond();
        assertTrue(ci.finalized());
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
