// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {Test} from "forge-std/Test.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Circle} from "../../Circle.sol";
import {MockAgentId} from "../../mocks/MockAgentId.sol";
import {HostileToken} from "./helpers/HostileToken.sol";
import {StubRegistry} from "./helpers/StubRegistry.sol";
import {Reenterer} from "./helpers/Aux.sol";

/// Hostile and non-standard tokens plus reentrancy from tokens and registries. A direct 3-member circle at a 50%
/// bond (so shortfalls exist) over a HostileToken, with a scripted registry.
contract CircleHostileTest is Test {
    uint256 internal constant C = 100e18;
    uint32 internal constant D = 7 days;
    uint32 internal constant G = 2 days;
    uint256 internal constant FUNDS = 1_000_000e18;

    MockAgentId internal agent;
    HostileToken internal tok;
    StubRegistry internal stub;
    Circle internal ci;
    Reenterer internal rea;
    address[] internal u;

    function setUp() public {
        vm.warp(1_700_000_000);
        agent = new MockAgentId();
        tok = new HostileToken();
        stub = new StubRegistry();
        stub.setFactor(5000);
        rea = new Reenterer();
        for (uint256 i; i < 4; ++i) {
            address a = makeAddr(string.concat("h", vm.toString(i)));
            u.push(a);
            agent.mint(a, 700 + i);
            tok.mint(a, FUNDS);
        }
        agent.mint(address(rea), 799);
        tok.mint(address(rea), FUNDS);
        ci = new Circle(
            Circle.Config(address(agent), address(stub), address(tok), uint128(C), 3, D, G, bytes32(0), address(this))
        );
    }

    function _joinUser(uint256 i) internal {
        uint256 bond = ci.requiredBond(u[i]);
        vm.startPrank(u[i]);
        tok.approve(address(ci), bond);
        ci.join();
        vm.stopPrank();
    }

    function _pay(address who) internal {
        vm.startPrank(who);
        tok.approve(address(ci), C);
        ci.contribute();
        vm.stopPrank();
    }

    function _dl(uint256 r) internal view returns (uint256) {
        return uint256(ci.startTime()) + (r + 1) * D + G;
    }

    // ---------- fee-on-transfer and allowance-ignoring tokens ----------

    function test_FeeOnTransfer_JoinRejected() public {
        tok.setFeeBps(100);
        uint256 bond = ci.requiredBond(u[0]);
        vm.startPrank(u[0]);
        tok.approve(address(ci), bond);
        vm.expectRevert(Circle.InexactTransfer.selector);
        ci.join();
        vm.stopPrank();
        assertFalse(ci.memberStatus(u[0]).isMember);
        assertEq(tok.balanceOf(u[0]), FUNDS);
    }

    /// Seats u0, u1 and the Reenterer contract; `reaSlot` (0..2) is where the Reenterer sits.
    function _seatRea(uint256 reaSlot) internal {
        uint256 next;
        for (uint256 slot; slot < 3; ++slot) {
            if (slot == reaSlot) {
                uint256 bond = ci.requiredBond(address(rea));
                rea.approve(address(tok), address(ci), bond);
                rea.run(address(ci), abi.encodeCall(Circle.join, ()));
            } else {
                _joinUser(next++);
            }
        }
        assertTrue(ci.started());
        assertEq(ci.memberStatus(address(rea)).slot, reaSlot);
    }

    function _payRea() internal {
        rea.approve(address(tok), address(ci), C);
        rea.run(address(ci), abi.encodeCall(Circle.contribute, ()));
    }

    function test_FeeOnTransfer_ContributeRejected() public {
        _seatRea(2);
        tok.setFeeBps(50);
        vm.startPrank(u[0]);
        tok.approve(address(ci), C);
        vm.expectRevert(Circle.InexactTransfer.selector);
        ci.contribute();
        vm.stopPrank();
        assertEq(ci.memberStatus(u[0]).nextRound, 0, "failed pull leaves no half-recorded payment");
        assertEq(ci.roundInfo(0).pot, 0);
    }

    function test_FeeOnTransfer_RepayRejectedAndDebtKept() public {
        _seatRea(2); // u0 slot 0, u1 slot 1
        for (uint256 r; r < 3; ++r) {
            vm.warp(uint256(ci.startTime()) + r * D);
            _pay(u[1]);
            _payRea();
        }
        vm.warp(_dl(2) + 1);
        for (uint256 k; k < 3; ++k) ci.coverDefault(u[0]); // u0 (bond C) covers round 1, owes round 2
        assertEq(ci.memberStatus(u[0]).owed, C);
        tok.setFeeBps(50);
        vm.startPrank(u[0]);
        tok.approve(address(ci), C);
        vm.expectRevert(Circle.InexactTransfer.selector);
        ci.repayShortfall();
        vm.stopPrank();
        assertEq(ci.memberStatus(u[0]).owed, C);
        assertTrue(ci.memberStatus(u[0]).shortfallOpen);
        assertEq(ci.roundInfo(2).topUpFunded, 0);
    }

    function test_AllowanceNotSpent_JoinRejected() public {
        tok.setSkipAllowanceSpend(true);
        uint256 bond = ci.requiredBond(u[0]);
        vm.startPrank(u[0]);
        tok.approve(address(ci), bond);
        vm.expectRevert(abi.encodeWithSelector(Circle.AllowanceNotExact.selector, 0, bond));
        ci.join();
        vm.stopPrank();
    }

    // ---------- reentrancy from the token ----------

    function _hook(bytes memory attack, uint8 on) internal {
        tok.setReentry(address(rea), abi.encodeCall(Reenterer.exec, (address(ci), attack)), on, 1, false);
    }

    function test_ReentrantMemberDuringInboundPull_IsBlockedAndOuterCallSucceeds() public {
        _joinUser(0);
        uint256 bond = ci.requiredBond(address(rea));
        rea.approve(address(tok), address(ci), bond);
        // while its own join pulls the bond, the token calls back into the circle as the member
        _hook(abi.encodeCall(Circle.leave, ()), 1);
        rea.run(address(ci), abi.encodeCall(Circle.join, ()));
        assertEq(rea.lastSel(), ReentrancyGuard.ReentrancyGuardReentrantCall.selector);
        assertFalse(rea.lastOk());
        assertTrue(ci.memberStatus(address(rea)).isMember, "outer join completed normally");
        assertEq(tok.reAttempts(), 1);
    }

    function test_ReentrantClaimPayoutCannotDoubleClaim() public {
        _seatRea(1);
        for (uint256 r; r < 2; ++r) {
            vm.warp(uint256(ci.startTime()) + r * D);
            _pay(u[0]);
            _pay(u[1]);
            _payRea();
        }
        uint256 before = tok.balanceOf(address(rea));
        _hook(abi.encodeCall(Circle.claimPayout, ()), 2);
        rea.run(address(ci), abi.encodeCall(Circle.claimPayout, ()));
        assertEq(tok.balanceOf(address(rea)) - before, 3 * C, "paid exactly once");
        assertEq(rea.lastSel(), ReentrancyGuard.ReentrancyGuardReentrantCall.selector);
    }

    function test_ReentrantWithdrawBondCannotDoubleWithdraw() public {
        _seatRea(1);
        for (uint256 r; r < 3; ++r) {
            vm.warp(uint256(ci.startTime()) + r * D);
            _pay(u[0]);
            _pay(u[1]);
            _payRea();
        }
        uint256 bond = ci.memberStatus(address(rea)).bond;
        uint256 before = tok.balanceOf(address(rea));
        _hook(abi.encodeCall(Circle.withdrawBond, ()), 2);
        rea.run(address(ci), abi.encodeCall(Circle.withdrawBond, ()));
        assertEq(tok.balanceOf(address(rea)) - before, bond, "bond returned exactly once");
        assertEq(rea.lastSel(), ReentrancyGuard.ReentrancyGuardReentrantCall.selector);
    }

    function test_ReentrantClaimTopUpCannotDoubleClaim() public {
        _seatRea(2); // u0 slot 0, u1 slot 1, rea slot 2 (recipient of the shortfall round)
        for (uint256 r; r < 3; ++r) {
            vm.warp(uint256(ci.startTime()) + r * D);
            _pay(u[1]);
            _payRea();
        }
        vm.warp(_dl(2) + 1);
        for (uint256 k; k < 3; ++k) ci.coverDefault(u[0]);
        vm.startPrank(u[0]);
        tok.approve(address(ci), C);
        ci.repayShortfall();
        vm.stopPrank();
        assertEq(ci.topUpDue(address(rea)), C);
        uint256 before = tok.balanceOf(address(rea));
        _hook(abi.encodeCall(Circle.claimTopUp, ()), 2);
        rea.run(address(ci), abi.encodeCall(Circle.claimTopUp, ()));
        assertEq(tok.balanceOf(address(rea)) - before, C);
        assertEq(rea.lastSel(), ReentrancyGuard.ReentrancyGuardReentrantCall.selector);
        assertEq(ci.topUpDue(address(rea)), 0);
    }

    function test_ReentrantLeaveRefundCannotBeDoubled() public {
        _joinUser(0);
        uint256 bond = ci.requiredBond(address(rea));
        rea.approve(address(tok), address(ci), bond);
        rea.run(address(ci), abi.encodeCall(Circle.join, ()));
        uint256 before = tok.balanceOf(address(rea));
        _hook(abi.encodeCall(Circle.leave, ()), 2);
        rea.run(address(ci), abi.encodeCall(Circle.leave, ()));
        assertEq(tok.balanceOf(address(rea)) - before, bond, "refunded exactly once");
        assertEq(rea.lastSel(), ReentrancyGuard.ReentrancyGuardReentrantCall.selector);
        assertEq(tok.balanceOf(address(ci)), ci.memberStatus(u[0]).bond);
    }

    // ---------- reentrancy from the registry ----------

    function test_RegistryReentrancyDuringNoticeIsBlocked() public {
        _joinUser(0);
        _joinUser(1);
        _joinUser(2);
        assertTrue(ci.started());
        // the stub calls back into the circle while a notice is delivered
        stub.setReenter(address(ci), abi.encodeCall(Circle.finalize, ()));
        for (uint256 r; r < 3; ++r) {
            vm.warp(uint256(ci.startTime()) + r * D);
            for (uint256 i; i < 3; ++i) if (i != 1) _pay(u[i]);
        }
        vm.warp(_dl(2) + 1);
        ci.coverDefault(u[1]);
        assertEq(stub.reSel(), ReentrancyGuard.ReentrancyGuardReentrantCall.selector);
        assertFalse(stub.reOk());
        assertEq(stub.defaultCalls(), 1, "the notice itself was still delivered");
        assertFalse(ci.finalized());
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
