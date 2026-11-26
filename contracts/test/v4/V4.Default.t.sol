// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {V4Base} from "./helpers/V4Base.sol";
import {Circle} from "../../Circle.sol";
import {IReputationRegistry} from "../../interfaces/IReputationRegistry.sol";

/// GROUP 3 - DEFAULT PATH on the fork: (a) full-tier defaulter, (b) discounted tier with shortfall.
contract V4DefaultTest is V4Base {
    uint8 internal constant N = 4;

    // ------------------------------------------------------------------ (a) 100% tier member misses
    function test_A_FullTierDefaulter_BondCoversRecipientsPaidInFull() public {
        Circle ci = _mk(USDT, N);
        _joinAll(ci, N);
        uint256 bond = 3 * C;
        assertEq(ci.memberStatus(u[3]).bond, bond);
        uint256 u3Start = _bal(USDT, u[3]) + bond; // before the bond was posted
        for (uint256 r; r < N; ++r) {
            _warpTo(_open(ci, r));
            for (uint256 i; i < 3; ++i) _pay(ci, i); // u3 never pays
            _warpTo(_dl(ci, r) + 1);
            uint128 expectCovered = r == 3 ? 0 : uint128(C); // own-round miss spends no bond
            vm.expectEmit(address(ci));
            emit Circle.DefaultCovered(u[3], uint8(r), expectCovered);
            _cover(ci, 3); // called by a third party (stranger)
            uint256 expectPot = r == 3 ? 3 * C : N * C;
            assertEq(ci.roundInfo(r).pot, expectPot, "pot funded from the bond");
            uint256 b = _bal(USDT, u[r]);
            _claim(ci, r);
            assertEq(_bal(USDT, u[r]) - b, expectPot, "recipient paid what the pot holds (full pot rounds 0-2)");
            if (r == 0) {
                // first miss: registry records the default; nothing else changes
                IReputationRegistry.Stats memory s = _stats(u[3]);
                assertEq(s.defaults, 1);
                assertEq(s.tierBps, 10000);
                assertFalse(registry.hasActiveDefault(u[3]));
            }
        }
        assertEq(ci.memberStatus(u[3]).bond, 0, "bond fully used for the three non-own rounds");
        assertEq(ci.memberStatus(u[3]).owed, 0, "no shortfall: the bond covered every miss");
        ci.finalize();
        assertTrue(ci.finalized());
        IReputationRegistry.Stats memory st = _stats(u[3]);
        assertEq(st.defaults, 1, "one default recorded per circle, not per round");
        assertEq(st.completedCircles, 0);
        assertEq(st.onTimeContributions, 0);
        assertFalse(st.activeDefault);
        assertEq(registry.tierOf(u[3]), 10000);
        assertEq(registry.score(u[3]), 0);
        for (uint256 i; i < 3; ++i) {
            assertEq(_stats(u[i]).completedCircles, 1, "clean members credited");
            _withdraw(ci, i);
        }
        vm.prank(u[3]);
        vm.expectRevert(Circle.NothingToWithdraw.selector);
        ci.withdrawBond();
        assertEq(_bal(USDT, u[3]), u3Start - bond + 3 * C, "defaulter: lost bond, received own 3-pot");
        assertEq(_bal(USDT, address(ci)), 0, "circle empty");
    }

    function test_A_DefaulterCanJoinNextCircle_TierStaysFullForever() public {
        Circle ci = _mk(USDT, N);
        _joinAll(ci, N);
        for (uint256 r; r < N; ++r) {
            _warpTo(_open(ci, r));
            for (uint256 i; i < 3; ++i) _pay(ci, i);
        }
        _warpTo(_dl(ci, N - 1) + 1);
        for (uint256 r; r < N; ++r) _cover(ci, 3);
        ci.finalize();
        assertFalse(registry.hasActiveDefault(u[3]));
        assertEq(registry.bondFactorBps(u[3], C), 10000);
        // clean peers earned a discount; the defaulter did not and never will
        assertEq(registry.tierOf(u[0]), 7500);
        // later clean circles with the defaulter inside (users 3..6): bond stays 100% every time
        for (uint256 k; k < 3; ++k) {
            Circle nx = _make(USDC, C, N, D, G, u[3]);
            for (uint256 i = 3; i < 7; ++i) {
                uint256 want = i == 3 ? 3 * C : nx.requiredBond(u[i]);
                assertEq(nx.requiredBond(u[3]), 3 * C, "defaulter bond factor 10000 even after clean circles");
                _join(nx, i);
                if (i == 3) assertEq(nx.memberStatus(u[3]).bond, want);
            }
            for (uint256 r; r < N; ++r) {
                _warpTo(_open(nx, r));
                for (uint256 i = 3; i < 7; ++i) _pay(nx, i);
                vm.prank(u[3 + r]);
                nx.claimPayout();
            }
            for (uint256 i = 3; i < 7; ++i) _withdraw(nx, i);
            assertEq(_bal(USDC, address(nx)), 0);
            assertEq(registry.tierOf(u[3]), 10000, "tier 10000 forever");
            assertEq(registry.bondFactorBps(u[3], C), 10000);
            assertEq(_stats(u[3]).completedCircles, k + 1, "completions still counted");
            assertEq(_stats(u[3]).defaults, 1);
            assertFalse(registry.hasActiveDefault(u[3]));
        }
    }

    // ------------------------------------------------------------------ (b) shortfall scenario
    /// Two clean circles for users 0..3 (USDT, contribution C) => tier 5000, bond 150.
    function _discounted() internal {
        _cleanCircle(USDT, C, N);
        _cleanCircle(USDT, C, N);
        for (uint256 i; i < N; ++i) assertEq(registry.tierOf(u[i]), 5000);
    }

    function _shortfallCircle() internal returns (Circle ci) {
        _discounted();
        ci = _mk(USDT, N);
        _joinAll(ci, N);
        for (uint256 i; i < N; ++i) assertEq(ci.memberStatus(u[i]).bond, 150e18, "discounted flat bond");
        _skipAllAndCover(ci, N);
    }

    function test_B_ShortfallRecordedAndRecipientsPaidPartial() public {
        Circle ci = _shortfallCircle();
        uint256[4] memory pots = [uint256(300e18), 200e18, 100e18, 0];
        uint256[4] memory shorts = [uint256(0), 100e18, 200e18, 300e18];
        for (uint256 r; r < N; ++r) {
            Circle.RoundInfo memory ri = ci.roundInfo(r);
            assertEq(ri.pot, pots[r], "pot = what bonds could fund");
            assertEq(ri.shortfall, shorts[r]);
            assertEq(pots[r] + shorts[r], 3 * C, "pot + shortfall = entitlement");
        }
        for (uint256 i; i < N; ++i) {
            Circle.MemberStatus memory m = ci.memberStatus(u[i]);
            assertEq(m.bond, 0, "discounted bond exhausted");
            assertEq(m.owed, 150e18);
            assertTrue(m.shortfallOpen);
            IReputationRegistry.Stats memory s = _stats(u[i]);
            assertEq(s.defaults, 1);
            assertTrue(s.activeDefault);
            assertEq(registry.score(u[i]), 0, "score 0 during an active default");
            assertEq(registry.tierOf(u[i]), 10000);
            assertTrue(registry.hasActiveDefault(u[i]));
        }
        for (uint256 r; r < N; ++r) {
            uint256 b = _bal(USDT, u[r]);
            _claim(ci, r);
            assertEq(_bal(USDT, u[r]) - b, pots[r], "recipient paid what is funded (partial)");
        }
        assertEq(_bal(USDT, address(ci)), 0, "nothing left: bonds all moved into pots");
    }

    function test_B_ActiveDefaultBlocksEveryNewJoin() public {
        _shortfallCircle();
        Circle open = _mk(USDT, N);
        Circle other = _mk(USDC, N);
        bytes32 code = keccak256("invite");
        vm.prank(u[1]);
        Circle inv = Circle(factory.createPrivateCircle(USDT, C, N, D, G, keccak256(abi.encodePacked(code))));
        for (uint256 i; i < N; ++i) {
            vm.startPrank(u[i]);
            _tok(open).approve(address(open), 3 * C);
            vm.expectRevert(Circle.ActiveDefault.selector);
            open.join();
            _tok(inv).approve(address(inv), 3 * C);
            vm.expectRevert(Circle.ActiveDefault.selector);
            inv.joinWithCode(code);
            _tok(other).approve(address(other), 3 * C);
            vm.expectRevert(Circle.ActiveDefault.selector);
            other.join();
            vm.stopPrank();
        }
    }

    function test_B_RepayTopUpsAndRejoin() public {
        Circle ci = _shortfallCircle();
        uint256[4] memory pots = [uint256(300e18), 200e18, 100e18, 0];
        for (uint256 r; r < N; ++r) _claim(ci, r);
        // repay with a wrong approval first: exact allowance required
        vm.startPrank(u[0]);
        _tok(ci).approve(address(ci), 150e18 + 1);
        vm.expectRevert(abi.encodeWithSelector(Circle.AllowanceNotExact.selector, 150e18, 150e18 + 1));
        ci.repayShortfall();
        _tok(ci).approve(address(ci), 0);
        vm.stopPrank();
        uint256[4] memory topUps = [uint256(0), 100e18, 200e18, 300e18]; // = historical shortfall per recipient
        uint256 circleBal;
        for (uint256 i; i < N; ++i) {
            uint256 b = _bal(USDT, u[i]);
            vm.startPrank(u[i]);
            _tok(ci).approve(address(ci), 150e18);
            vm.expectEmit(address(ci));
            emit Circle.ShortfallRepaid(u[i], 150e18);
            ci.repayShortfall();
            vm.stopPrank();
            circleBal += 150e18;
            assertEq(b - _bal(USDT, u[i]), 150e18, "repaid exactly what was owed");
            assertEq(_tok(ci).allowance(u[i], address(ci)), 0);
            assertFalse(registry.hasActiveDefault(u[i]), "repayment clears the active default");
            assertEq(registry.tierOf(u[i]), 10000, "tier stays 10000");
            assertEq(registry.score(u[i]), 200, "score returns to completed*100");
            // can now join a brand new circle (with the full 100% bond)
            if (i == 0) {
                Circle nx = _mk(USDC, N);
                assertEq(nx.requiredBond(u[0]), 3 * C);
                _join(nx, 0);
                assertTrue(nx.memberStatus(u[0]).isMember);
            }
            // other members still blocked until they repay
            if (i < N - 1) assertTrue(registry.hasActiveDefault(u[i + 1]));
        }
        assertEq(_bal(USDT, address(ci)), circleBal);
        // each short recipient claims exactly their share
        for (uint256 i; i < N; ++i) {
            if (topUps[i] == 0) {
                vm.prank(u[i]);
                vm.expectRevert(Circle.NothingToClaim.selector);
                ci.claimTopUp();
                continue;
            }
            assertEq(ci.topUpDue(u[i]), topUps[i]);
            uint256 b = _bal(USDT, u[i]);
            vm.expectEmit(address(ci));
            emit Circle.TopUpClaimed(u[i], uint8(i), uint128(topUps[i]));
            vm.prank(u[i]);
            ci.claimTopUp();
            assertEq(_bal(USDT, u[i]) - b, topUps[i], "claimTopUp pays exactly the share");
            assertEq(pots[i] + topUps[i], 3 * C, "recipient made whole");
            assertEq(ci.topUpDue(u[i]), 0);
        }
        assertEq(_bal(USDT, address(ci)), 0);
        ci.finalize();
        assertTrue(ci.finalized());
        for (uint256 i; i < N; ++i) {
            vm.prank(u[i]);
            vm.expectRevert(Circle.NothingToWithdraw.selector);
            ci.withdrawBond();
            assertEq(registry.bondFactorBps(u[i], C), 10000);
        }
        // net per member: -bond(150) -repay(150) +pot+topUp(300) = 0 relative to before the circle
        assertEq(_bal(USDT, address(ci)), 0);
    }

    function test_B_RepayWorksAfterRecipientAlreadyClaimed_AndNeedsNoIdentity() public {
        Circle ci = _shortfallCircle();
        _claim(ci, 3); // zero pot still claimable
        assertTrue(ci.memberStatus(u[3]).payoutClaimed);
        vm.mockCall(AGENT, abi.encodeWithSignature("balanceOf(address)", u[2]), abi.encode(uint256(0)));
        _repay(ci, 2); // no Agent ID needed to repay
        assertEq(ci.topUpDue(u[3]), 100e18, "u2's round-3 shortfall funds u3's top-up");
        vm.prank(u[3]);
        ci.claimTopUp();
        assertEq(ci.topUpDue(u[3]), 0);
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
