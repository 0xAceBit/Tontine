// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {V4Base} from "./helpers/V4Base.sol";
import {Circle, IAgentId} from "../../Circle.sol";

/// GROUP 1 - AGENT ID GATE against the REAL Agent ID contract on the BSC fork.
contract V4AgentIdTest is V4Base {
    function _noId(address a) internal {
        vm.mockCall(AGENT, abi.encodeWithSelector(IAgentId.balanceOf.selector, a), abi.encode(uint256(0)));
    }

    function test_RealAgentId_FreshWalletHoldsNone() public view {
        assertGt(AGENT.code.length, 0, "real agent id deployed");
        assertEq(IAgentId(AGENT).balanceOf(stranger), 0, "real Agent ID: fresh wallet balance 0");
        assertEq(IAgentId(AGENT).balanceOf(_w("never-seen")), 0);
    }

    function test_RealAgentId_JoinRevertsNoAgentId() public {
        Circle ci = _mk(USDT, 4);
        uint256 bond = ci.requiredBond(stranger);
        vm.startPrank(stranger);
        _tok(ci).approve(address(ci), bond);
        vm.expectRevert(Circle.NoAgentId.selector);
        ci.join();
        vm.stopPrank();
        assertEq(ci.getMembers().length, 0, "no seat taken");
        assertEq(_bal(USDT, address(ci)), 0, "nothing pulled");
    }

    function test_RealAgentId_InviteJoinAlsoGated() public {
        bytes32 code = keccak256("code");
        vm.prank(u[0]);
        Circle ci = Circle(factory.createPrivateCircle(USDC, C, 4, D, G, keccak256(abi.encodePacked(code))));
        uint256 bond = ci.requiredBond(stranger);
        vm.startPrank(stranger);
        _tok(ci).approve(address(ci), bond);
        vm.expectRevert(Circle.NoAgentId.selector);
        ci.joinWithCode(code);
        vm.stopPrank();
    }

    function test_MockedZero_ValidWalletFailsJoin() public {
        Circle ci = _mk(USDC, 4);
        _noId(u[0]);
        uint256 bond = ci.requiredBond(u[0]);
        vm.startPrank(u[0]);
        _tok(ci).approve(address(ci), bond);
        vm.expectRevert(Circle.NoAgentId.selector);
        ci.join();
        vm.stopPrank();
    }

    function test_MockedZero_JoinedWalletFailsContribute() public {
        Circle ci = _mk(USDT, 4);
        _joinAll(ci, 4);
        _noId(u[1]); // ID lost after joining
        vm.startPrank(u[1]);
        _tok(ci).approve(address(ci), C);
        vm.expectRevert(Circle.AgentIdNotHeld.selector);
        ci.contribute();
        vm.stopPrank();
        assertEq(ci.memberStatus(u[1]).nextRound, 0);
        // restoring the ID restores the ability to pay
        _mockHolder(u[1], 1);
        vm.prank(u[1]);
        ci.contribute();
        assertEq(ci.memberStatus(u[1]).nextRound, 1);
    }

    function test_MockedOne_SyntheticWalletsAreValidHolders() public {
        address fresh = _w("synthetic");
        _fund(fresh);
        Circle ci = _mk(USDT, 4);
        uint256 bond = ci.requiredBond(fresh);
        vm.startPrank(fresh);
        _tok(ci).approve(address(ci), bond);
        vm.expectRevert(Circle.NoAgentId.selector); // not yet a holder
        ci.join();
        vm.stopPrank();
        vm.mockCall(AGENT, abi.encodeWithSelector(IAgentId.balanceOf.selector, fresh), abi.encode(uint256(1)));
        vm.prank(fresh);
        ci.join();
        assertTrue(ci.memberStatus(fresh).isMember);
    }

    function test_LosingIdMidCircle_CannotContributeButCanClaimAndWithdraw() public {
        Circle ci = _mk(USDC, 4);
        _joinAll(ci, 4);
        uint256 bond = ci.requiredBond(u[2]);
        // rounds 0 and 1: everybody pays
        for (uint256 r; r < 2; ++r) {
            _warpTo(_open(ci, r));
            for (uint256 i; i < 4; ++i) _pay(ci, i);
            _claim(ci, r);
        }
        _noId(u[2]); // u2 loses the ID before round 2 (its own payout round)
        _warpTo(_open(ci, 2));
        _pay(ci, 0);
        _pay(ci, 1);
        _pay(ci, 3);
        vm.startPrank(u[2]);
        _tok(ci).approve(address(ci), C);
        vm.expectRevert(Circle.AgentIdNotHeld.selector);
        ci.contribute();
        _tok(ci).approve(address(ci), 0);
        vm.stopPrank();
        // past the deadline u2 can still claim own payout (no ID needed): 3 contributions, own miss costs nothing
        _warpTo(_dl(ci, 2) + 1);
        uint256 before_ = _bal(USDC, u[2]);
        _claim(ci, 2);
        assertEq(_bal(USDC, u[2]) - before_, 3 * C, "claim without ID pays the funded pot");
        assertEq(ci.memberStatus(u[2]).bond, bond, "own-round miss spends no bond");
        // round 3: u2 still cannot pay; the bond covers it
        _warpTo(_open(ci, 3));
        _pay(ci, 0);
        _pay(ci, 1);
        _pay(ci, 3);
        _warpTo(_dl(ci, 3) + 1);
        _cover(ci, 2); // third party settles u2's round-3 miss from its bond (own round 2 was settled by its claim)
        _claim(ci, 3);
        // remaining bond is withdrawable without an ID
        ci.finalize();
        assertTrue(ci.finalized());
        uint256 rem = ci.memberStatus(u[2]).bond;
        assertEq(rem, bond - C, "bond covered exactly the one missed non-own round");
        before_ = _bal(USDC, u[2]);
        _withdraw(ci, 2);
        assertEq(_bal(USDC, u[2]) - before_, rem, "withdraw without ID returns the remaining bond");
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
