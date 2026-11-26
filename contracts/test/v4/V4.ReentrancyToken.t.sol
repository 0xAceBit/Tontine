// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {V4Base} from "./helpers/V4Base.sol";
import {HookToken, ReenterMember} from "./helpers/V4Hostile.sol";
import {Circle} from "../../Circle.sol";
import {IReputationRegistry} from "../../interfaces/IReputationRegistry.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// GROUP 7a - HOSTILE TOKEN. A callback token (ERC-777 style hooks) and a contract-wallet member that re-enters
/// the circle from the hooks, on a Circle deployed directly on the fork (real Agent ID, real registry).
contract V4ReentrancyTokenTest is V4Base {
    uint8 internal constant N = 4;
    HookToken internal hook;
    ReenterMember internal att;

    function setUp() public override {
        super.setUp();
        hook = new HookToken();
        att = new ReenterMember();
        _mockHolder(address(att), 1);
        for (uint256 i; i < N; ++i) hook.mint(u[i], FUNDS);
        hook.mint(address(att), FUNDS);
    }

    // ------------------------------------------------------------------ helpers
    function _deploy() internal returns (Circle c) {
        c = new Circle(Circle.Config(AGENT, address(registry), address(hook), uint128(C), N, D, G, bytes32(0), u[0]));
        vm.prank(address(factory));
        registry.registerCircle(address(c));
    }

    function _payloads(address who) internal pure returns (bytes[] memory p) {
        p = new bytes[](11);
        p[0] = abi.encodeCall(Circle.join, ());
        p[1] = abi.encodeCall(Circle.joinWithCode, (bytes32(uint256(1))));
        p[2] = abi.encodeCall(Circle.leave, ());
        p[3] = abi.encodeCall(Circle.contribute, ());
        p[4] = abi.encodeCall(Circle.coverDefault, (who));
        p[5] = abi.encodeCall(Circle.syncReputation, (who));
        p[6] = abi.encodeCall(Circle.repayShortfall, ());
        p[7] = abi.encodeCall(Circle.claimTopUp, ());
        p[8] = abi.encodeCall(Circle.claimPayout, ());
        p[9] = abi.encodeCall(Circle.finalize, ());
        p[10] = abi.encodeCall(Circle.withdrawBond, ());
    }

    function _attApprove(Circle c, uint256 amt) internal {
        att.exec(address(hook), abi.encodeCall(IERC20.approve, (address(c), amt)));
    }

    function _joinM(Circle c, address m) internal {
        uint256 bond = c.requiredBond(m);
        if (m == address(att)) {
            _attApprove(c, bond);
            att.exec(address(c), abi.encodeCall(Circle.join, ()));
        } else {
            vm.startPrank(m);
            hook.approve(address(c), bond);
            c.join();
            vm.stopPrank();
        }
    }

    function _payM(Circle c, address m) internal {
        if (m == address(att)) {
            _attApprove(c, C);
            att.exec(address(c), abi.encodeCall(Circle.contribute, ()));
        } else {
            vm.startPrank(m);
            hook.approve(address(c), C);
            c.contribute();
            vm.stopPrank();
        }
    }

    function _claimM(Circle c, address m) internal {
        if (m == address(att)) {
            att.exec(address(c), abi.encodeCall(Circle.claimPayout, ()));
        } else {
            vm.prank(m);
            c.claimPayout();
        }
    }

    /// Members in join order with the attacker at `slot`; the others are u[1], u[2], u[3] in order.
    function _build(Circle c, uint256 slot) internal returns (address[] memory ms) {
        ms = new address[](N);
        uint256 k = 1;
        for (uint256 p; p < N; ++p) ms[p] = p == slot ? address(att) : u[k++];
        for (uint256 p; p < N; ++p) _joinM(c, ms[p]);
    }

    function _expectBlocked(uint256 attempts_) internal view {
        assertEq(att.attempts(), attempts_, "the hook fired and tried to re-enter");
        assertFalse(att.lastOk(), "re-entry must fail");
        assertEq(att.lastSel(), ReentrancyGuard.ReentrancyGuardReentrantCall.selector, "blocked by the guard");
    }

    function _skipAll(Circle c, address[] memory ms) internal {
        _warpTo(_dl(c, N - 1) + 1);
        for (uint256 i; i < N; ++i) {
            for (uint256 r; r < N; ++r) {
                vm.prank(stranger);
                c.coverDefault(ms[i]);
            }
        }
    }

    // ------------------------------------------------------------------ claimPayout: callback to the recipient
    function test_Reenter_FromClaimPayoutTransfer() public {
        Circle c = _deploy();
        address[] memory ms = _build(c, 0);
        _warpTo(_open(c, 0));
        for (uint256 i; i < N; ++i) _payM(c, ms[i]);
        bytes[] memory ps = _payloads(address(att));
        for (uint256 k; k < ps.length; ++k) {
            uint256 snap = vm.snapshotState();
            att.arm(address(c), ps[k], 2, 1);
            uint256 b = hook.balanceOf(address(att));
            att.exec(address(c), abi.encodeCall(Circle.claimPayout, ()));
            _expectBlocked(1);
            assertEq(hook.balanceOf(address(att)) - b, N * C, "paid the pot exactly once");
            assertTrue(c.memberStatus(address(att)).payoutClaimed);
            _assertSolvent(c, ms, "balance == liabilities after the attempt");
            assertEq(hook.balanceOf(address(c)), N * (N - 1) * C, "only the four bonds remain");
            vm.revertToState(snap);
        }
    }

    // ------------------------------------------------------------------ claimTopUp: callback to the short recipient
    function test_Reenter_FromClaimTopUpTransfer() public {
        vm.mockCall(address(registry), abi.encodeWithSelector(IReputationRegistry.bondFactorBps.selector), abi.encode(uint16(5000)));
        Circle c = _deploy();
        address[] memory ms = _build(c, 1);
        _skipAll(c, ms);
        _claimM(c, address(att)); // pot 200, short 100
        for (uint256 i; i < N; ++i) {
            if (ms[i] == address(att)) continue;
            uint128 owed = c.memberStatus(ms[i]).owed;
            vm.startPrank(ms[i]);
            hook.approve(address(c), owed);
            c.repayShortfall();
            vm.stopPrank();
        }
        assertEq(c.topUpDue(address(att)), 100e18, "attacker's funded top-up");
        bytes[] memory ps = _payloads(address(att));
        for (uint256 k; k < ps.length; ++k) {
            uint256 snap = vm.snapshotState();
            att.arm(address(c), ps[k], 2, 1);
            uint256 b = hook.balanceOf(address(att));
            att.exec(address(c), abi.encodeCall(Circle.claimTopUp, ()));
            _expectBlocked(1);
            assertEq(hook.balanceOf(address(att)) - b, 100e18, "paid the top-up exactly once");
            assertEq(c.topUpDue(address(att)), 0);
            _assertSolvent(c, ms, "balance == liabilities after the attempt");
            vm.revertToState(snap);
        }
    }

    // ------------------------------------------------------------------ withdrawBond: callback on the refund
    function test_Reenter_FromWithdrawBondTransfer() public {
        Circle c = _deploy();
        address[] memory ms = _build(c, 2);
        for (uint256 r; r < N; ++r) {
            _warpTo(_open(c, r));
            for (uint256 i; i < N; ++i) _payM(c, ms[i]);
            _claimM(c, ms[r]);
        }
        vm.prank(stranger);
        c.finalize();
        bytes[] memory ps = _payloads(address(att));
        for (uint256 k; k < ps.length; ++k) {
            uint256 snap = vm.snapshotState();
            att.arm(address(c), ps[k], 2, 1);
            uint256 b = hook.balanceOf(address(att));
            att.exec(address(c), abi.encodeCall(Circle.withdrawBond, ()));
            _expectBlocked(1);
            assertEq(hook.balanceOf(address(att)) - b, 3 * C, "bond refunded exactly once");
            assertTrue(c.memberStatus(address(att)).bondWithdrawn);
            _assertSolvent(c, ms, "balance == liabilities after the attempt");
            vm.revertToState(snap);
        }
    }

    // ------------------------------------------------------------------ leave: callback on the refund
    function test_Reenter_FromLeaveTransfer() public {
        Circle c = _deploy();
        _joinM(c, address(att));
        _joinM(c, u[1]);
        bytes[] memory ps = _payloads(address(att));
        address[] memory ms = new address[](2);
        ms[0] = address(att);
        ms[1] = u[1];
        for (uint256 k; k < ps.length; ++k) {
            uint256 snap = vm.snapshotState();
            att.arm(address(c), ps[k], 2, 1);
            uint256 b = hook.balanceOf(address(att));
            att.exec(address(c), abi.encodeCall(Circle.leave, ()));
            _expectBlocked(1);
            assertEq(hook.balanceOf(address(att)) - b, 3 * C, "bond refunded exactly once");
            assertEq(c.getMembers().length, 1);
            assertFalse(c.memberStatus(address(att)).isMember);
            assertEq(hook.balanceOf(address(c)), 3 * C, "only the other member's bond remains");
            vm.revertToState(snap);
        }
        assertEq(ms[0], address(att));
    }

    // ------------------------------------------------------------------ pulls: callback on the sender side
    function test_Reenter_FromJoinPull() public {
        bytes[] memory ps = _payloads(address(att));
        for (uint256 k; k < ps.length; ++k) {
            uint256 snap = vm.snapshotState();
            Circle c = _deploy();
            _attApprove(c, 3 * C);
            att.arm(address(c), ps[k], 1, 1);
            uint256 b = hook.balanceOf(address(att));
            att.exec(address(c), abi.encodeCall(Circle.join, ()));
            _expectBlocked(1);
            assertEq(b - hook.balanceOf(address(att)), 3 * C, "bond pulled exactly once");
            assertEq(c.getMembers().length, 1);
            assertEq(hook.balanceOf(address(c)), 3 * C);
            assertEq(hook.allowance(address(att), address(c)), 0);
            vm.revertToState(snap);
        }
    }

    function test_Reenter_FromContributePull() public {
        Circle c = _deploy();
        address[] memory ms = _build(c, 0);
        _warpTo(_open(c, 0));
        bytes[] memory ps = _payloads(address(att));
        for (uint256 k; k < ps.length; ++k) {
            uint256 snap = vm.snapshotState();
            _attApprove(c, C);
            att.arm(address(c), ps[k], 1, 1);
            uint256 b = hook.balanceOf(address(att));
            att.exec(address(c), abi.encodeCall(Circle.contribute, ()));
            _expectBlocked(1);
            assertEq(b - hook.balanceOf(address(att)), C, "contribution pulled exactly once");
            assertEq(c.roundInfo(0).pot, C);
            assertEq(c.memberStatus(address(att)).nextRound, 1);
            _assertSolvent(c, ms, "balance == liabilities after the attempt");
            vm.revertToState(snap);
        }
    }

    function test_Reenter_FromRepayShortfallPull() public {
        vm.mockCall(address(registry), abi.encodeWithSelector(IReputationRegistry.bondFactorBps.selector), abi.encode(uint16(5000)));
        Circle c = _deploy();
        address[] memory ms = _build(c, 0);
        _skipAll(c, ms);
        uint128 owed = c.memberStatus(address(att)).owed;
        assertEq(owed, 150e18);
        bytes[] memory ps = _payloads(address(att));
        for (uint256 k; k < ps.length; ++k) {
            uint256 snap = vm.snapshotState();
            _attApprove(c, owed);
            att.arm(address(c), ps[k], 1, 1);
            uint256 b = hook.balanceOf(address(att));
            att.exec(address(c), abi.encodeCall(Circle.repayShortfall, ()));
            _expectBlocked(1);
            assertEq(b - hook.balanceOf(address(att)), owed, "repayment pulled exactly once");
            assertEq(c.memberStatus(address(att)).owed, 0);
            _assertSolvent(c, ms, "balance == liabilities after the attempt");
            vm.revertToState(snap);
        }
    }

    /// A reentering member that is NOT blocked would get paid twice; prove the paid-out total is exact end to end.
    function test_Reenter_FullCircleWithArmedMember_AccountingExact() public {
        Circle c = _deploy();
        address[] memory ms = _build(c, 3);
        uint256 total = hook.balanceOf(address(c));
        for (uint256 i; i < N; ++i) total += hook.balanceOf(ms[i]);
        att.arm(address(c), abi.encodeCall(Circle.claimPayout, ()), 3, 1000); // fires on every hook, forever
        for (uint256 r; r < N; ++r) {
            _warpTo(_open(c, r));
            for (uint256 i; i < N; ++i) _payM(c, ms[i]);
            _claimM(c, ms[r]);
        }
        vm.prank(stranger);
        c.finalize();
        for (uint256 i; i < N; ++i) {
            if (ms[i] == address(att)) att.exec(address(c), abi.encodeCall(Circle.withdrawBond, ()));
            else {
                vm.prank(ms[i]);
                c.withdrawBond();
            }
        }
        assertGt(att.attempts(), 0, "hook re-entered repeatedly");
        assertFalse(att.lastOk());
        assertEq(hook.balanceOf(address(c)), 0, "circle holds zero");
        uint256 end;
        for (uint256 i; i < N; ++i) end += hook.balanceOf(ms[i]);
        assertEq(end, total, "tokens conserved among members");
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
