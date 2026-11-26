// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {console} from "forge-std/console.sol";
import {V2Base} from "./helpers/V2Base.sol";
import {CircleHandler} from "./helpers/CircleHandler.sol";
import {Circle} from "../../Circle.sol";

/// Stateful invariants over four concurrent circles that share wallets. Wallets 0..4 hold two completed clean
/// circles (50% tier) so shortfalls are reachable; circle 3 is a full-bond circle (fresh wallets 10..13) whose
/// wallet 12 never pays.
contract CircleInvariantTest is V2Base {
    CircleHandler internal handler;
    uint256 internal constant SKIP_SLOT = 2;

    function setUp() public override {
        super.setUp();
        _cleanCircle(address(usdc), C, 5);
        _cleanCircle(address(usdc), C, 5);

        Circle[] memory cs = new Circle[](4);
        address[][] memory ms = new address[][](4);
        cs[0] = _mk(3);
        ms[0] = new address[](3);
        for (uint256 i; i < 3; ++i) ms[0][i] = u[i];
        cs[1] = _mk(4);
        ms[1] = _wallets(1, 2, 3, 4);
        cs[2] = _mk(5);
        ms[2] = new address[](5);
        for (uint256 i; i < 5; ++i) ms[2][i] = u[i];
        cs[3] = _mk(4);
        ms[3] = _wallets(10, 11, 12, 13);
        for (uint256 k; k < 4; ++k) {
            for (uint256 j; j < ms[k].length; ++j) {
                address w = ms[k][j];
                uint256 bond = cs[k].requiredBond(w);
                vm.startPrank(w);
                usdc.approve(address(cs[k]), bond);
                cs[k].join();
                vm.stopPrank();
            }
            assertTrue(cs[k].started());
        }
        // wallets 1 and 2 sit in circles 0, 1 and 2; wallet 12 is the skip-all member at slot 2 of circle 3
        assertEq(cs[3].memberStatus(u[12]).slot, SKIP_SLOT);
        assertEq(cs[3].memberStatus(u[12]).bond, 3 * C, "full bond");
        assertLt(cs[0].memberStatus(u[1]).bond, 2 * C, "discounted bond");

        handler = new CircleHandler(usdc, cs, ms, u[12], FUNDS);
        targetContract(address(handler));
    }

    function _wallets(uint256 a, uint256 b, uint256 c, uint256 d) internal view returns (address[] memory w) {
        w = new address[](4);
        w[0] = u[a];
        w[1] = u[b];
        w[2] = u[c];
        w[3] = u[d];
    }

    // ---------- helpers over the handler's circles ----------

    /// bonds still held + unclaimed pots + unpaid top-ups for one circle
    function _obligations(Circle c, uint256 idx) internal view returns (uint256 total, bool settled) {
        uint256 n = handler.memberCountAt(idx);
        settled = c.finalized();
        for (uint256 j; j < n; ++j) {
            Circle.MemberStatus memory s = c.memberStatus(handler.memberAt(idx, j));
            total += s.bond;
            if (s.bond != 0 || !s.payoutClaimed || s.owed != 0) settled = settled && s.bond == 0 && s.payoutClaimed;
            Circle.RoundInfo memory ri = c.roundInfo(j);
            if (!ri.claimed) total += ri.pot;
            total += ri.topUpFunded - ri.topUpPaid;
            if (ri.topUpFunded != ri.topUpPaid) settled = false;
        }
    }

    /// forge-config: default.invariant.runs = 48
    /// forge-config: default.invariant.depth = 100
    function invariant_TokenBalanceCoversBondsPotsAndTopUps() public view {
        for (uint256 i; i < handler.circleCount(); ++i) {
            Circle c = handler.circleAt(i);
            (uint256 owedOut,) = _obligations(c, i);
            uint256 held = usdc.balanceOf(address(c));
            assertGe(held, owedOut, "circle can pay everything it owes");
            assertEq(held, owedOut + handler.donated(address(c)), "and holds nothing else but stray donations");
        }
    }

    /// forge-config: default.invariant.runs = 48
    /// forge-config: default.invariant.depth = 100
    function invariant_SettledCircleHoldsExactlyNothing() public view {
        for (uint256 i; i < handler.circleCount(); ++i) {
            Circle c = handler.circleAt(i);
            (uint256 owedOut, bool settled) = _obligations(c, i);
            if (settled) {
                assertEq(owedOut, 0);
                assertEq(usdc.balanceOf(address(c)), handler.donated(address(c)));
            }
        }
    }

    /// forge-config: default.invariant.runs = 48
    /// forge-config: default.invariant.depth = 100
    function invariant_ActiveDefaultCounterEqualsOpenShortfallsAcrossCircles() public view {
        for (uint256 w; w < u.length; ++w) {
            uint256 open;
            for (uint256 i; i < handler.circleCount(); ++i) {
                Circle c = handler.circleAt(i);
                Circle.MemberStatus memory s = c.memberStatus(u[w]);
                if (!s.isMember) continue;
                assertEq(s.shortfallOpen, s.owed > 0, "open flag matches the debt");
                assertEq(s.pendingNotices, 0, "no notice is ever left stuck while the registry is healthy");
                if (s.owed > 0) ++open;
            }
            assertEq(_activeDefaults(u[w]), open, "registry counter == open shortfalls in the model");
            assertEq(registry.hasActiveDefault(u[w]), open > 0);
        }
    }

    /// forge-config: default.invariant.runs = 48
    /// forge-config: default.invariant.depth = 100
    function invariant_OnlyTheEntitledAddressEverReceivesTokens() public view {
        assertEq(handler.violations(), 0);
    }

    /// forge-config: default.invariant.runs = 48
    /// forge-config: default.invariant.depth = 100
    function invariant_SkipAllMemberAtFullBondNetsZero() public view {
        Circle c = handler.circleAt(handler.F());
        Circle.MemberStatus memory s = c.memberStatus(u[12]);
        assertEq(s.owed, 0, "no shortfall at a 100% bond");
        if (s.payoutClaimed && s.bond == 0) assertEq(usdc.balanceOf(u[12]), FUNDS);
        assertLe(usdc.balanceOf(u[12]), FUNDS, "never profits");
    }

    /// Drives the handler by hand through a shortfall -> repay -> top-up -> claim -> withdraw story, so the
    /// invariants are known to hold in the states a random run reaches only occasionally.
    function test_HandlerScriptedStoryKeepsEveryInvariant() public {
        Circle c0 = handler.circleAt(0);
        uint256 start = c0.startTime();
        for (uint256 r; r < 3; ++r) {
            vm.warp(start + r * D);
            handler.payAll((1 << 0) | (1 << 2)); // circle 0: wallet 1 (slot 1) never pays
            invariant_TokenBalanceCoversBondsPotsAndTopUps();
        }
        vm.warp(start + 3 * D + G + 1);
        handler.coverAll(1 << 1);
        handler.coverAll(1 << 1);
        handler.coverAll(1 << 1);
        assertEq(handler.nShortfallsOpened(), 1);
        assertEq(c0.memberStatus(u[1]).owed, C);
        assertEq(_activeDefaults(u[1]), 1);
        invariant_ActiveDefaultCounterEqualsOpenShortfallsAcrossCircles();

        handler.repay(1); // seed 1 -> first debtor from position 1 is wallet 1 in circle 0
        assertEq(handler.nRepaid(), 1);
        assertEq(_activeDefaults(u[1]), 0);
        handler.topUp(2); // wallet 2 (slot 2) is the recipient of the shortfall round
        assertEq(handler.nTopUps(), 1);
        handler.claim(0);
        handler.claim(1);
        handler.claim(2);
        handler.withdraw(0);
        handler.withdraw(1);
        handler.withdraw(2);
        handler.finalize(0);
        invariant_TokenBalanceCoversBondsPotsAndTopUps();
        invariant_SettledCircleHoldsExactlyNothing();
        invariant_ActiveDefaultCounterEqualsOpenShortfallsAcrossCircles();
        invariant_OnlyTheEntitledAddressEverReceivesTokens();
        assertEq(usdc.balanceOf(address(c0)), 0, "circle 0 fully settled");
    }

    function afterInvariant() public view {
        console.log("pay/cover/claim", handler.nPay(), handler.nCover(), handler.nClaims());
        console.log("shortfalls opened/repaid", handler.nShortfallsOpened(), handler.nRepaid());
        console.log("topUps/withdraws", handler.nTopUps(), handler.nWithdraws());
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
