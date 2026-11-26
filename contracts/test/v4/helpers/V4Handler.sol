// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Circle} from "../../../Circle.sol";

/// Stateful handler over ONE circle with real USDT/USDC. Every action swallows reverts. It keeps a token
/// ledger from the members' own balance deltas: any decrease is a deposit, any increase a payout.
contract V4Handler is Test {
    Circle public circle;
    IERC20 public token;
    address public stranger;
    address[] internal members;

    uint256 public deposited;
    uint256 public paidOut;
    uint256 public initialTotal;
    bool public frozen; // set by windDown(): the scripted exit sequence ran, no more actions
    uint256 public nJoin;
    uint256 public nPay;
    uint256 public nCover;
    uint256 public nClaim;
    uint256 public nTopUp;
    uint256 public nRepay;
    uint256 public nWithdraw;
    uint256 public nLeave;
    uint256 public ticks; // actions taken in this run; windDown only fires late so most of a run is random play
    uint256 public constant WIND_DOWN_AFTER = 40;

    constructor(Circle c, address[] memory ms, address stranger_) {
        circle = c;
        token = IERC20(address(c.token()));
        stranger = stranger_;
        for (uint256 i; i < ms.length; ++i) members.push(ms[i]);
        initialTotal = membersTotal() + token.balanceOf(address(c));
    }

    function memberAt(uint256 i) external view returns (address) {
        return members[i];
    }

    function memberTotal() external view returns (uint256) {
        return members.length;
    }

    function membersTotal() public view returns (uint256 s) {
        for (uint256 i; i < members.length; ++i) s += token.balanceOf(members[i]);
    }

    function _book(uint256 before_, address who) internal {
        uint256 afterB = token.balanceOf(who);
        if (afterB < before_) deposited += before_ - afterB;
        else paidOut += afterB - before_;
    }

    function _pick(uint256 seed) internal returns (address) {
        ++ticks;
        return members[seed % members.length];
    }

    function warp(uint256 dt) external {
        if (frozen) return;
        ++ticks;
        vm.warp(block.timestamp + bound(dt, 6 hours, 3 days));
    }

    function join(uint256 seed) external {
        if (frozen) return;
        address m = _pick(seed);
        uint256 bond = circle.requiredBond(m);
        uint256 b = token.balanceOf(m);
        vm.startPrank(m);
        token.approve(address(circle), bond);
        try circle.join() {
            ++nJoin;
        } catch {}
        vm.stopPrank();
        _book(b, m);
    }

    function leave(uint256 seed) external {
        if (frozen) return;
        address m = _pick(seed);
        uint256 b = token.balanceOf(m);
        vm.prank(m);
        try circle.leave() {
            ++nLeave;
        } catch {}
        _book(b, m);
    }

    function contribute(uint256 seed) external {
        if (frozen) return;
        address m = _pick(seed);
        uint256 b = token.balanceOf(m);
        vm.startPrank(m);
        token.approve(address(circle), circle.contribution());
        try circle.contribute() {
            ++nPay;
        } catch {}
        vm.stopPrank();
        _book(b, m);
    }

    function cover(uint256 seed) external {
        if (frozen) return;
        vm.prank(stranger);
        try circle.coverDefault(_pick(seed)) {
            ++nCover;
        } catch {}
    }

    function claimPayout(uint256 seed) external {
        if (frozen) return;
        address m = _pick(seed);
        uint256 b = token.balanceOf(m);
        vm.prank(m);
        try circle.claimPayout() {
            ++nClaim;
        } catch {}
        _book(b, m);
    }

    function claimTopUp(uint256 seed) external {
        if (frozen) return;
        address m = _pick(seed);
        uint256 b = token.balanceOf(m);
        vm.prank(m);
        try circle.claimTopUp() {
            ++nTopUp;
        } catch {}
        _book(b, m);
    }

    function repay(uint256 seed) external {
        if (frozen) return;
        _repay(_pick(seed));
    }

    function withdraw(uint256 seed) external {
        if (frozen) return;
        address m = _pick(seed);
        uint256 b = token.balanceOf(m);
        vm.prank(m);
        try circle.withdrawBond() {
            ++nWithdraw;
        } catch {}
        _book(b, m);
    }

    function finalize() external {
        if (frozen) return;
        ++ticks;
        vm.prank(stranger);
        try circle.finalize() {} catch {}
    }

    function _repay(address m) internal {
        uint128 owed = circle.memberStatus(m).owed;
        if (owed == 0) return;
        uint256 b = token.balanceOf(m);
        vm.startPrank(m);
        token.approve(address(circle), owed);
        try circle.repayShortfall() {
            ++nRepay;
        } catch {}
        vm.stopPrank();
        _book(b, m);
    }


    // ---- batch actions: bias random play towards circles that actually progress ----

    function joinMany(uint8 mask) external {
        for (uint256 i; i < members.length; ++i) {
            if ((mask >> i) & 1 == 1) this.join(i);
        }
    }

    function payMany(uint8 mask) external {
        for (uint256 i; i < members.length; ++i) {
            if ((mask >> i) & 1 == 1) this.contribute(i);
        }
    }

    function coverMany(uint8 mask) external {
        for (uint256 i; i < members.length; ++i) {
            if ((mask >> i) & 1 == 1) this.cover(i);
        }
    }

    function exitMany(uint8 mask) external {
        for (uint256 i; i < members.length; ++i) {
            if ((mask >> i) & 1 != 1) continue;
            this.claimPayout(i);
            this.claimTopUp(i);
            this.repay(i);
            this.withdraw(i);
        }
    }

    /// Scripted wind-down: every member performs every exit that is available to them.
    function windDown() external {
        if (frozen || ticks < WIND_DOWN_AFTER) return;
        frozen = true;
        uint256 n = members.length;
        if (!circle.started()) {
            for (uint256 i; i < n; ++i) {
                address m = members[i];
                uint256 b = token.balanceOf(m);
                vm.prank(m);
                try circle.leave() {} catch {}
                _book(b, m);
            }
            return;
        }
        uint256 last = uint256(circle.startTime()) + uint256(circle.memberCount()) * circle.roundDuration()
            + circle.graceDuration();
        if (block.timestamp <= last) vm.warp(last + 1);
        for (uint256 i; i < n; ++i) {
            for (uint256 r; r < circle.memberCount(); ++r) {
                vm.prank(stranger);
                try circle.coverDefault(members[i]) {} catch {}
            }
        }
        vm.prank(stranger);
        try circle.finalize() {} catch {}
        for (uint256 i; i < n; ++i) {
            address m = members[i];
            uint256 b = token.balanceOf(m);
            vm.prank(m);
            try circle.claimPayout() {} catch {}
            _book(b, m);
        }
        for (uint256 i; i < n; ++i) _repay(members[i]);
        for (uint256 i; i < n; ++i) {
            address m = members[i];
            uint256 b = token.balanceOf(m);
            vm.prank(m);
            try circle.claimTopUp() {} catch {}
            _book(b, m);
            b = token.balanceOf(m);
            vm.prank(m);
            try circle.withdrawBond() {} catch {}
            _book(b, m);
        }
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
