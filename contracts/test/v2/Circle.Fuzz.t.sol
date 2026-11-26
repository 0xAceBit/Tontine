// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {StubBase} from "./helpers/StubBase.sol";
import {V2Base} from "./helpers/V2Base.sol";
import {Circle} from "../../Circle.sol";

/// Bond math, pot totals under random skips and repayments, and settlement-order independence.
/// Circles are deployed directly against a StubRegistry so the bond factor is fuzzable.
contract CircleFuzzTest is StubBase {
    // ---------- bond math ----------

    function testFuzz_RequiredBond_IsCeilOfContributionTimesNMinus1TimesClampedFactor(
        uint128 contribution,
        uint8 nRaw,
        uint16 factor
    ) public {
        uint8 n = uint8(bound(nRaw, 3, 12));
        contribution = uint128(bound(contribution, 1, type(uint128).max / n)); // pot must fit in uint128
        stub.setFactor(factor);
        Circle ci = new Circle(
            Circle.Config(address(agent), address(stub), address(tok), contribution, n, D, G, bytes32(0), address(this))
        );
        uint256 f = factor < 1500 ? 1500 : (factor > 10000 ? 10000 : factor);
        uint256 full = uint256(contribution) * (n - 1);
        uint256 expected = (full * f + 9999) / 10000;
        assertEq(ci.requiredBond(u[0]), expected);
        assertEq(ci.bondForSlot(n - 1, u[0]), expected);
        assertLe(expected, full, "a bond never exceeds the full exposure");
        assertGe(expected * 10000, full * 1500, "and never undercuts the 15% floor");

        // joining pulls exactly that amount
        tok.mint(u[0], expected);
        uint256 before = tok.balanceOf(u[0]);
        vm.startPrank(u[0]);
        tok.approve(address(ci), expected);
        ci.join();
        vm.stopPrank();
        assertEq(before - tok.balanceOf(u[0]), expected);
        assertEq(ci.memberStatus(u[0]).bond, expected);
    }

    function testFuzz_PotBoundIsEnforcedAtConstruction(uint128 contribution, uint8 nRaw) public {
        uint8 n = uint8(bound(nRaw, 3, 12));
        contribution = uint128(bound(contribution, type(uint128).max / n - 2, type(uint128).max));
        Circle.Config memory cfg =
            Circle.Config(address(agent), address(stub), address(tok), contribution, n, D, G, bytes32(0), address(this));
        if (uint256(contribution) * n > type(uint128).max) vm.expectRevert(Circle.InvalidParameters.selector);
        new Circle(cfg);
    }

    // ---------- pots and conservation under random skips / repayments ----------

    /// Plays an n-member circle where `skipSeed` bit (i*6+r) means member i skips round r. Everyone else pays in
    /// each round; skippers are covered once the round's grace has passed. Returns after finalization.
    function _play(Circle ci, uint256 n, uint256 skipSeed) internal {
        for (uint256 r; r < n; ++r) {
            if (r == 0) vm.warp(ci.startTime());
            for (uint256 i; i < n; ++i) {
                if ((skipSeed >> (i * 6 + r)) & 1 == 0) _pay(ci, i);
            }
            vm.warp(_dl(ci, r) + 1);
            for (uint256 i; i < n; ++i) {
                if ((skipSeed >> (i * 6 + r)) & 1 == 1) ci.coverDefault(u[i]);
            }
        }
        ci.finalize();
        assertTrue(ci.finalized());
    }

    function _everSkips(uint256 skipSeed, uint256 i, uint256 n) internal pure returns (bool) {
        for (uint256 r; r < n; ++r) if ((skipSeed >> (i * 6 + r)) & 1 == 1) return true;
        return false;
    }

    /// Settlement actions for member i. Mode 0: everything member by member. Mode 1: phase by phase.
    function _settle(Circle ci, uint256 n, uint256 repaySeed, bool reverse, uint8 mode) internal {
        if (mode == 0) {
            for (uint256 k; k < n; ++k) {
                uint256 i = reverse ? n - 1 - k : k;
                _settleOne(ci, i, repaySeed, true, true, true);
            }
        } else {
            for (uint256 k; k < n; ++k) _settleOne(ci, reverse ? n - 1 - k : k, repaySeed, false, true, false);
            for (uint256 k; k < n; ++k) _settleOne(ci, reverse ? n - 1 - k : k, repaySeed, false, false, true);
            for (uint256 k; k < n; ++k) _settleOne(ci, reverse ? n - 1 - k : k, repaySeed, true, false, false);
            for (uint256 k; k < n; ++k) _topUpOne(ci, reverse ? n - 1 - k : k);
        }
        if (mode == 0) for (uint256 k; k < n; ++k) _topUpOne(ci, reverse ? n - 1 - k : k);
    }

    function _topUpOne(Circle ci, uint256 i) internal {
        if (ci.topUpDue(u[i]) > 0) {
            vm.prank(u[i]);
            ci.claimTopUp();
        }
    }

    function _settleOne(Circle ci, uint256 i, uint256 repaySeed, bool doRepay, bool doClaim, bool doWithdraw) internal {
        if (doRepay && (repaySeed >> i) & 1 == 1 && ci.memberStatus(u[i]).owed > 0) _repay(ci, i);
        if (doClaim && ci.roundInfo(i).pot > 0 && !ci.memberStatus(u[i]).payoutClaimed) {
            vm.prank(u[i]);
            ci.claimPayout();
        }
        if (doWithdraw && ci.memberStatus(u[i]).bond > 0) {
            vm.prank(u[i]);
            ci.withdrawBond();
        }
    }

    function _balances(Circle ci, uint256 n) internal view returns (uint256[] memory b) {
        b = new uint256[](n + 1);
        for (uint256 i; i < n; ++i) b[i] = tok.balanceOf(u[i]);
        b[n] = tok.balanceOf(address(ci));
    }

    /// Round accounting after play: pot + shortfall == contributions due (n, less the recipient's own skipped one); held == remaining bonds + unclaimed pots.
    function _checkPots(Circle ci, uint256 n, uint256 skipSeed, uint256 bondTotal) internal view {
        uint256 sumPots;
        uint256 sumShort;
        uint256 sumOwed;
        uint256 remainingBonds;
        for (uint256 r; r < n; ++r) {
            Circle.RoundInfo memory ri = ci.roundInfo(r);
            // a recipient who misses their OWN round owes nobody: that one contribution simply never exists
            uint256 ownMiss = (skipSeed >> (r * 6 + r)) & 1;
            assertEq(ri.pot + ri.shortfall, (n - ownMiss) * C, "pot + shortfall == contributions due");
            sumPots += ri.pot;
            sumShort += ri.shortfall;
            sumOwed += ci.memberStatus(u[r]).owed;
            remainingBonds += ci.memberStatus(u[r]).bond;
        }
        assertEq(sumShort, sumOwed, "every uncovered unit is owed by exactly one member");
        assertEq(tok.balanceOf(address(ci)), remainingBonds + sumPots);
        assertLe(remainingBonds, bondTotal);
    }

    function _settledBalances(Circle ci, uint256 n, uint256 repaySeed, bool reverse, uint8 mode)
        internal
        returns (uint256[] memory)
    {
        uint256 snap = vm.snapshotState();
        _settle(ci, n, repaySeed, reverse, mode);
        uint256[] memory out = _balances(ci, n);
        vm.revertToState(snap);
        return out;
    }

    function testFuzz_PotsAndConservation(uint8 nRaw, uint16 factorRaw, uint256 skipSeed, uint256 repaySeed) public {
        uint256 n = bound(nRaw, 3, 6);
        stub.setFactor(uint16(bound(factorRaw, 1500, 10000)));
        Circle ci = _direct(uint8(n));
        uint256[] memory start = _balances(ci, n); // before bonds leave the wallets
        _joinN(ci, n);
        uint256 bondTotal = tok.balanceOf(address(ci));
        _play(ci, n, skipSeed);
        _checkPots(ci, n, skipSeed, bondTotal);

        // order independence: three different settlement orders reach the same balances
        uint256[] memory a = _settledBalances(ci, n, repaySeed, false, 0);
        uint256[] memory b = _settledBalances(ci, n, repaySeed, true, 0);
        _settle(ci, n, repaySeed, true, 1); // the last order is left applied so round state can be inspected
        uint256[] memory d = _balances(ci, n);
        for (uint256 i; i <= n; ++i) {
            assertEq(a[i], b[i], "ascending vs descending");
            assertEq(a[i], d[i], "member-by-member vs phase-by-phase");
        }
        _checkSettled(ci, n, skipSeed, start, d);
    }

    /// Fully settled: the circle holds nothing, member movements net to zero, and a member who never skipped
    /// loses exactly the part of their own pot that was never repaid.
    function _checkSettled(Circle ci, uint256 n, uint256 skipSeed, uint256[] memory start, uint256[] memory a)
        internal
        view
    {
        assertEq(a[n], 0, "nothing stranded in the circle");
        int256 net;
        for (uint256 i; i < n; ++i) net += int256(a[i]) - int256(start[i]);
        assertEq(net, 0);
        for (uint256 i; i < n; ++i) {
            if (_everSkips(skipSeed, i, n)) continue;
            Circle.RoundInfo memory ri = ci.roundInfo(i);
            assertEq(start[i] - a[i], ri.shortfall - ri.topUpFunded, "loss == unrepaid shortfall in their round");
        }
    }

    function testFuzz_FullRepayment_MakesEveryCleanMemberWhole(uint8 nRaw, uint16 factorRaw, uint256 skipSeed) public {
        uint256 n = bound(nRaw, 3, 6);
        stub.setFactor(uint16(bound(factorRaw, 1500, 10000)));
        Circle ci = _direct(uint8(n));
        uint256[] memory start = _balances(ci, n);
        _joinN(ci, n);
        _play(ci, n, skipSeed);
        _settle(ci, n, type(uint256).max, false, 0);
        uint256[] memory end = _balances(ci, n);
        assertEq(end[n], 0);
        for (uint256 i; i < n; ++i) {
            if (!_everSkips(skipSeed, i, n)) assertEq(end[i], start[i], "clean members net zero once debts are repaid");
            assertEq(ci.memberStatus(u[i]).owed, 0);
        }
    }

    // ---------- cannot extract more than entitled ----------

    function testFuzz_StrangersCannotMoveFunds(address who, uint8 pick) public {
        Circle ci = _direct(3);
        _joinN(ci, 3);
        vm.assume(who != u[0] && who != u[1] && who != u[2]);
        vm.assume(who != address(ci) && who != address(0));
        uint256 before = tok.balanceOf(address(ci));
        vm.startPrank(who);
        bytes4[6] memory sels = [
            Circle.claimPayout.selector,
            Circle.withdrawBond.selector,
            Circle.claimTopUp.selector,
            Circle.repayShortfall.selector,
            Circle.leave.selector,
            Circle.contribute.selector
        ];
        (bool ok,) = address(ci).call(abi.encodePacked(sels[pick % 6]));
        vm.stopPrank();
        assertFalse(ok);
        assertEq(tok.balanceOf(address(ci)), before);
    }
}

/// A member who skips every round at a 100% bond nets exactly zero, wherever their slot is.
contract CircleFuzzSkipAllTest is V2Base {
    function testFuzz_SkipAllAtFullBondNetsZero(uint8 nRaw, uint8 slotRaw) public {
        uint256 n = bound(nRaw, 3, 12);
        uint256 s = bound(slotRaw, 0, n - 1);
        Circle ci = _mk(uint8(n));
        _joinAll(ci, n);
        for (uint256 r; r < n; ++r) {
            _warpTo(_open(ci, r));
            for (uint256 i; i < n; ++i) if (i != s) _pay(ci, i);
        }
        vm.warp(_dl(ci, n - 1) + 1);
        ci.finalize();
        for (uint256 i; i < n; ++i) _claim(ci, i);
        for (uint256 i; i < n; ++i) {
            if (i == s) {
                vm.prank(u[i]);
                vm.expectRevert(Circle.NothingToWithdraw.selector); // 100% bond is exactly consumed by the covers
                ci.withdrawBond();
            } else {
                _withdraw(ci, i);
            }
        }
        for (uint256 i; i < n; ++i) assertEq(usdc.balanceOf(u[i]), FUNDS, "every wallet is whole");
        assertEq(usdc.balanceOf(address(ci)), 0);
        assertEq(_activeDefaults(u[s]), 0, "no shortfall at a 100% bond");
    }

    function testFuzz_CleanCircleAnyContributionIsZeroSum(uint256 contribution, uint8 nRaw) public {
        contribution = bound(contribution, 1, 1e22);
        uint256 n = bound(nRaw, 3, 12);
        Circle ci = _mkc(uint8(n), contribution);
        _joinAll(ci, n);
        for (uint256 r; r < n; ++r) {
            _warpTo(_open(ci, r));
            for (uint256 i; i < n; ++i) {
                vm.startPrank(u[i]);
                usdc.approve(address(ci), contribution);
                ci.contribute();
                vm.stopPrank();
            }
        }
        for (uint256 i; i < n; ++i) _claim(ci, i);
        _withdrawAll(ci, n);
        for (uint256 i; i < n; ++i) assertEq(usdc.balanceOf(u[i]), FUNDS);
        assertEq(usdc.balanceOf(address(ci)), 0);
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
