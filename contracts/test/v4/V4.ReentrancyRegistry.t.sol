// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {V4Base} from "./helpers/V4Base.sol";
import {HostileRegistry} from "./helpers/V4HostileRegistry.sol";
import {Circle} from "../../Circle.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// GROUP 7b - HOSTILE REGISTRY. A registry that re-enters the circle from every reputation write, or burns all the
/// gas it is given. Circles are deployed directly on the fork (real Agent ID, real USDT).
contract V4ReentrancyRegistryTest is V4Base {
    uint8 internal constant N = 4;
    HostileRegistry internal hr;
    address[] internal ms;

    function setUp() public override {
        super.setUp();
        hr = new HostileRegistry();
        for (uint256 i; i < N; ++i) ms.push(u[i]);
    }

    function _deploy() internal returns (Circle c) {
        c = new Circle(Circle.Config(AGENT, address(hr), USDT, uint128(C), N, D, G, bytes32(0), u[0]));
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

    function _expectBlocked() internal view {
        assertGt(hr.attempts(), 0, "the registry write re-entered");
        assertFalse(hr.lastOk(), "re-entry must fail");
        assertEq(hr.lastSel(), ReentrancyGuard.ReentrancyGuardReentrantCall.selector, "blocked by the guard");
    }

    function _started(uint16 factor) internal returns (Circle c) {
        hr.setFactor(factor);
        c = _deploy();
        _joinAll(c, N);
    }

    function _skipAllNoCover(Circle c) internal {
        for (uint256 r; r < N; ++r) _warpTo(_open(c, r));
        _warpTo(_dl(c, N - 1) + 1);
    }

    // ---- recordOnTime (inside contribute) ----
    function test_RegistryReenters_FromContributeOnTimeWrite() public {
        Circle c = _started(10000);
        _warpTo(_open(c, 0));
        bytes[] memory ps = _payloads(u[0]);
        for (uint256 k; k < ps.length; ++k) {
            uint256 snap = vm.snapshotState();
            hr.configure(address(c), ps[k], 1);
            uint256 b = _bal(USDT, u[0]);
            _pay(c, 0);
            assertEq(hr.nOnTime(), 1, "on-time write happened");
            _expectBlocked();
            assertEq(b - _bal(USDT, u[0]), C, "pulled exactly one contribution");
            assertEq(c.roundInfo(0).pot, C);
            assertEq(c.memberStatus(u[0]).nextRound, 1);
            _assertSolvent(c, ms, "balance == liabilities");
            vm.revertToState(snap);
        }
    }

    // ---- recordDefault + recordShortfallOpened (inside coverDefault) ----
    function test_RegistryReenters_FromCoverDefaultWrites() public {
        Circle c = _started(5000); // bond 150: u1's 3 non-own misses (300) exhaust it => shortfall
        _skipAllNoCover(c);
        bytes[] memory ps = _payloads(u[1]);
        for (uint256 k; k < ps.length; ++k) {
            uint256 snap = vm.snapshotState();
            hr.configure(address(c), ps[k], 1);
            for (uint256 r; r < N; ++r) _cover(c, 1);
            assertEq(hr.nDefault(), 1, "default written once for the circle");
            assertEq(hr.nOpened(), 1, "shortfall opened once");
            _expectBlocked();
            Circle.MemberStatus memory m = c.memberStatus(u[1]);
            assertEq(m.owed, 150e18, "shortfall accounted exactly");
            assertEq(m.bond, 0);
            assertEq(m.nextRound, N);
            assertEq(m.pendingNotices, 0, "notices delivered in spite of the attempts");
            _assertSolvent(c, ms, "balance == liabilities");
            vm.revertToState(snap);
        }
    }

    // ---- the same writes, reached through claimPayout's overdue settlement ----
    function test_RegistryReenters_FromClaimPayoutSettlement() public {
        Circle c = _started(5000);
        _skipAllNoCover(c);
        bytes[] memory ps = _payloads(u[0]);
        for (uint256 k; k < ps.length; ++k) {
            uint256 snap = vm.snapshotState();
            hr.configure(address(c), ps[k], 1);
            uint256 b = _bal(USDT, u[3]);
            _claim(c, 3); // slot 3 settles through the last deadline, so every miss is covered here
            _expectBlocked();
            assertEq(_bal(USDT, u[3]) - b, 0, "slot 3 pot is empty: everyone missed and bonds ran dry first");
            assertEq(c.roundInfo(3).claimed ? 1 : 0, 1);
            _assertSolvent(c, ms, "balance == liabilities");
            vm.revertToState(snap);
        }
    }

    // ---- recordShortfallResolved (inside repayShortfall) ----
    function test_RegistryReenters_FromRepayShortfallWrite() public {
        Circle c = _started(5000);
        _skipAllNoCover(c);
        for (uint256 r; r < N; ++r) _cover(c, 1);
        uint128 owed = c.memberStatus(u[1]).owed;
        bytes[] memory ps = _payloads(u[1]);
        for (uint256 k; k < ps.length; ++k) {
            uint256 snap = vm.snapshotState();
            hr.configure(address(c), ps[k], 1);
            uint256 b = _bal(USDT, u[1]);
            _repay(c, 1);
            assertEq(hr.nResolved(), 1);
            _expectBlocked();
            assertEq(b - _bal(USDT, u[1]), owed, "repaid exactly once");
            assertEq(c.memberStatus(u[1]).owed, 0);
            assertEq(c.memberStatus(u[1]).pendingNotices, 0);
            _assertSolvent(c, ms, "balance == liabilities");
            vm.revertToState(snap);
        }
    }

    // ---- recordCompletion (inside finalize / withdrawBond) ----
    function _cleanPlay(Circle c) internal {
        for (uint256 r; r < N; ++r) {
            _warpTo(_open(c, r));
            for (uint256 i; i < N; ++i) _pay(c, i);
            _claim(c, r);
        }
    }

    function test_RegistryReenters_FromFinalizeCompletionWrites() public {
        Circle c = _started(10000);
        _cleanPlay(c);
        bytes[] memory ps = _payloads(u[2]);
        for (uint256 k; k < ps.length; ++k) {
            uint256 snap = vm.snapshotState();
            hr.configure(address(c), ps[k], 1);
            vm.prank(stranger);
            c.finalize();
            assertTrue(c.finalized());
            assertEq(hr.nCompletion(), N, "one completion per clean member");
            _expectBlocked();
            for (uint256 i; i < N; ++i) assertEq(c.memberStatus(u[i]).pendingNotices, 0);
            _assertSolvent(c, ms, "balance == liabilities");
            _withdrawAll(c, N);
            assertEq(_bal(USDT, address(c)), 0);
            vm.revertToState(snap);
        }
    }

    function test_RegistryReenters_FromWithdrawBondTriggeredFinalize() public {
        Circle c = _started(10000);
        _cleanPlay(c);
        bytes[] memory ps = _payloads(u[2]);
        for (uint256 k; k < ps.length; ++k) {
            uint256 snap = vm.snapshotState();
            hr.configure(address(c), ps[k], 1);
            uint256 b = _bal(USDT, u[2]);
            _withdraw(c, 2); // first withdraw finalizes (completion writes) inside the same call
            _expectBlocked();
            assertEq(_bal(USDT, u[2]) - b, 3 * C);
            assertTrue(c.finalized());
            _assertSolvent(c, ms, "balance == liabilities");
            vm.revertToState(snap);
        }
    }

    // ---- gas burning registry: cannot veto settlement or exits; notices stay retryable ----
    function test_BurnGasRegistry_CannotBlockSettlementOrExits() public {
        Circle c = _started(5000);
        hr.configure(address(c), "", 2); // every write burns all forwarded gas
        _warpTo(_open(c, 0));
        for (uint256 i; i < 3; ++i) _pay(c, i); // on-time writes fail silently
        assertEq(c.memberStatus(u[0]).nextRound, 1);
        _skipAllNoCover(c);
        for (uint256 r; r < N; ++r) _cover(c, 3);
        Circle.MemberStatus memory m = c.memberStatus(u[3]);
        assertEq(m.nextRound, N, "settlement went through");
        assertGt(m.pendingNotices, 0, "undelivered notices stay queued");
        assertEq(hr.nDefault(), 0, "the burnt write left no trace in the registry");
        // everyone can still exit
        for (uint256 r; r < N; ++r) {
            for (uint256 i; i < N; ++i) {
                while (c.memberStatus(u[i]).nextRound <= r) _cover(c, i);
            }
        }
        vm.prank(stranger);
        c.finalize();
        assertTrue(c.finalized());
        for (uint256 r; r < N; ++r) _claim(c, r);
        // repay (registry still burning) and top-ups
        for (uint256 i; i < N; ++i) {
            if (c.memberStatus(u[i]).owed != 0) _repay(c, i);
        }
        for (uint256 i; i < N; ++i) {
            if (c.topUpDue(u[i]) != 0) {
                vm.prank(u[i]);
                c.claimTopUp();
            }
            if (c.memberStatus(u[i]).bond != 0) _withdraw(c, i);
        }
        assertEq(_bal(USDT, address(c)), 0, "circle empty although the registry burnt every write");
        // heal the registry: pending notices are delivered by anyone
        uint256 pending;
        for (uint256 i; i < N; ++i) pending += c.memberStatus(u[i]).pendingNotices;
        assertGt(pending, 0);
        hr.setMode(0);
        for (uint256 i; i < N; ++i) {
            for (uint256 k; k < 4 && c.memberStatus(u[i]).pendingNotices != 0; ++k) c.syncReputation(u[i]);
            assertEq(c.memberStatus(u[i]).pendingNotices, 0, "retry delivers every queued notice");
        }
    }

    /// Starving the write of gas cannot silently skip a required notice: the call reverts instead.
    function test_LowGasCannotSkipRequiredNotice() public {
        Circle c = _started(10000);
        _skipAllNoCover(c);
        vm.prank(stranger);
        vm.expectPartialRevert(Circle.InsufficientGas.selector);
        c.coverDefault{gas: 150_000}(u[1]);
        assertEq(c.memberStatus(u[1]).nextRound, 0, "nothing changed");
        assertEq(hr.nDefault(), 0);
        vm.prank(stranger);
        c.coverDefault(u[1]); // with normal gas it works
        assertEq(hr.nDefault(), 1);
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
