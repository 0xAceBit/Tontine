// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {Test} from "forge-std/Test.sol";
import {Circle} from "../../../Circle.sol";
import {MockStable} from "../../../mocks/MockStable.sol";

/// Invariant handler over several concurrent circles that share wallets (so one wallet can hold several open
/// shortfalls). Every action swallows reverts. After every successful action the handler checks that tokens only
/// moved between the acting member and the circle, and, for payouts / top-ups, that the amount is the entitlement.
/// Circle index 3 ("F") is a full-bond circle whose `skipper` never pays.
contract CircleHandler is Test {
    uint256 internal constant C = 100e18;
    uint256 public constant F = 3;

    MockStable public token;
    Circle[] internal circles;
    mapping(uint256 => address[]) internal members;
    address[] internal watched; // every wallet and circle whose balance is compared around each action
    address public skipper;
    uint256 public funds;

    uint256 public violations;
    mapping(address => uint256) public donated;
    uint256 public nPay;
    uint256 public nCover;
    uint256 public nShortfallsOpened;
    uint256 public nRepaid;
    uint256 public nClaims;
    uint256 public nTopUps;
    uint256 public nWithdraws;

    constructor(MockStable token_, Circle[] memory cs, address[][] memory ms, address skipper_, uint256 funds_) {
        token = token_;
        skipper = skipper_;
        funds = funds_;
        for (uint256 i; i < cs.length; ++i) {
            circles.push(cs[i]);
            watched.push(address(cs[i]));
            for (uint256 j; j < ms[i].length; ++j) {
                members[i].push(ms[i][j]);
                if (!_isWatched(ms[i][j])) watched.push(ms[i][j]);
            }
        }
        watched.push(makeAddr("bystander")); // a wallet nothing may ever pay
    }

    function circleCount() external view returns (uint256) {
        return circles.length;
    }

    function circleAt(uint256 i) external view returns (Circle) {
        return circles[i];
    }

    function memberAt(uint256 i, uint256 j) external view returns (address) {
        return members[i][j];
    }

    function memberCountAt(uint256 i) external view returns (uint256) {
        return members[i].length;
    }

    function _isWatched(address a) internal view returns (bool) {
        for (uint256 i; i < watched.length; ++i) if (watched[i] == a) return true;
        return false;
    }

    function _snap() internal view returns (uint256[] memory b) {
        b = new uint256[](watched.length);
        for (uint256 i; i < b.length; ++i) b[i] = token.balanceOf(watched[i]);
    }

    /// Only `caller` and `circle` may change, by equal and opposite amounts.
    function _checkFlows(address caller, address circle, uint256[] memory pre) internal {
        uint256[] memory post = _snap();
        int256 callerDelta;
        int256 circleDelta;
        for (uint256 i; i < post.length; ++i) {
            int256 d = int256(post[i]) - int256(pre[i]);
            if (watched[i] == caller) callerDelta = d;
            else if (watched[i] == circle) circleDelta = d;
            else if (d != 0) ++violations;
        }
        if (callerDelta + circleDelta != 0) ++violations;
    }

    /// First (circle, member) at or after the seeded position for which `kind` is currently worth trying:
    /// 0 owes a shortfall, 1 has a top-up due, 2 unclaimed payout, 3 bond left, 4 rounds left to settle.
    function _find(uint256 seed, uint8 kind) internal view returns (bool found, Circle c, address m) {
        uint256 total;
        for (uint256 i; i < circles.length; ++i) total += members[i].length;
        uint256 pos = seed % total;
        for (uint256 step; step < total; ++step) {
            uint256 k = (pos + step) % total;
            uint256 idx;
            while (k >= members[idx].length) {
                k -= members[idx].length;
                ++idx;
            }
            Circle ci = circles[idx];
            address w = members[idx][k];
            Circle.MemberStatus memory st = ci.memberStatus(w);
            bool ok;
            if (kind == 0) ok = st.owed > 0;
            else if (kind == 1) ok = ci.topUpDue(w) > 0;
            else if (kind == 2) ok = !st.payoutClaimed;
            else if (kind == 3) ok = st.bond > 0;
            else ok = st.nextRound < members[idx].length;
            if (ok) return (true, ci, w);
        }
    }

    // ---------- actions ----------

    function warp(uint256 dt) external {
        vm.warp(block.timestamp + bound(dt, 1 days, 8 days));
    }

    /// Bit (circleIndex * 8 + memberIndex) set: that member tries to pay their next round.
    function payAll(uint256 mask) external {
        for (uint256 idx; idx < circles.length; ++idx) {
            Circle c = circles[idx];
            for (uint256 j; j < members[idx].length; ++j) {
                if ((mask >> (idx * 8 + j)) & 1 == 0) continue;
                address m = members[idx][j];
                if (idx == F && m == skipper) continue;
                uint256[] memory pre = _snap();
                vm.startPrank(m);
                token.approve(address(c), C);
                try c.contribute() {
                    ++nPay;
                    vm.stopPrank();
                    _checkFlows(m, address(c), pre);
                } catch {
                    vm.stopPrank();
                }
            }
        }
    }

    /// Anyone may settle: covers one round for every selected member whose round has expired.
    function coverAll(uint256 mask) external {
        for (uint256 idx; idx < circles.length; ++idx) {
            Circle c = circles[idx];
            for (uint256 j; j < members[idx].length; ++j) {
                if ((mask >> (idx * 8 + j)) & 1 == 0) continue;
                address m = members[idx][j];
                uint256[] memory pre = _snap();
                bool open = c.memberStatus(m).shortfallOpen;
                try c.coverDefault(m) {
                    ++nCover;
                    if (!open && c.memberStatus(m).shortfallOpen) ++nShortfallsOpened;
                    if (_snapSum(pre) != _snapSum(_snap())) ++violations; // covering moves no tokens
                } catch {}
            }
        }
    }

    function _snapSum(uint256[] memory a) internal pure returns (uint256 s) {
        for (uint256 i; i < a.length; ++i) s += a[i];
    }

    function repay(uint256 seed) external {
        (bool ok, Circle c, address m) = _find(seed, 0);
        if (!ok) return;
        uint128 owed = c.memberStatus(m).owed;
        uint256[] memory pre = _snap();
        vm.startPrank(m);
        token.approve(address(c), owed);
        try c.repayShortfall() {
            vm.stopPrank();
            ++nRepaid;
            _checkFlows(m, address(c), pre);
            if (pre[_idx(m)] - token.balanceOf(m) != owed) ++violations; // pulled exactly the debt
        } catch {
            vm.stopPrank();
        }
    }

    function claim(uint256 seed) external {
        (bool ok, Circle c, address m) = _find(seed, 2);
        if (!ok) return;
        uint256[] memory pre = _snap();
        vm.prank(m);
        try c.claimPayout() {
            ++nClaims;
            _checkFlows(m, address(c), pre);
            uint256 got = token.balanceOf(m) - pre[_idx(m)];
            if (got != c.roundInfo(c.memberStatus(m).slot).pot) ++violations; // exactly their round's pot
        } catch {}
    }

    function topUp(uint256 seed) external {
        (bool ok, Circle c, address m) = _find(seed, 1);
        if (!ok) return;
        uint256 due = c.topUpDue(m);
        uint256[] memory pre = _snap();
        vm.prank(m);
        try c.claimTopUp() {
            ++nTopUps;
            _checkFlows(m, address(c), pre);
            if (token.balanceOf(m) - pre[_idx(m)] != due) ++violations;
        } catch {}
    }

    function withdraw(uint256 seed) external {
        (bool ok, Circle c, address m) = _find(seed, 3);
        if (!ok) return;
        uint256 bondBefore = c.memberStatus(m).bond;
        uint256[] memory pre = _snap();
        vm.prank(m);
        try c.withdrawBond() {
            ++nWithdraws;
            _checkFlows(m, address(c), pre);
            if (token.balanceOf(m) - pre[_idx(m)] > bondBefore) ++violations; // never more than the bond held
            if (c.memberStatus(m).bond != 0) ++violations;
        } catch {}
    }

    function finalize(uint256 cs) external {
        Circle c = circles[cs % circles.length];
        uint256[] memory pre = _snap();
        try c.finalize() {
            if (_snapSum(pre) != _snapSum(_snap())) ++violations;
        } catch {}
    }

    function sync(uint256 seed) external {
        (bool ok, Circle c, address m) = _find(seed, 4);
        if (!ok) return;
        try c.syncReputation(m) {} catch {}
    }

    /// Stray tokens sent straight to a circle: accounted separately, never claimable by anyone.
    function donate(uint256 cs, uint256 amount) external {
        Circle c = circles[cs % circles.length];
        amount = bound(amount, 1, 50e18);
        token.mint(address(c), amount);
        donated[address(c)] += amount;
    }

    /// Fast-forwards past the end of F and settles every member of it.
    function settleF() external {
        Circle c = circles[F];
        uint256 n = members[F].length;
        if (!c.started()) return;
        // only once F's final round has fully ended on its own schedule (other circles keep their own pace)
        if (block.timestamp <= uint256(c.startTime()) + n * 7 days + 2 days) return;
        for (uint256 k; k < n; ++k) {
            for (uint256 j; j < n; ++j) {
                try c.coverDefault(members[F][j]) {} catch {}
            }
        }
        try c.finalize() {} catch {}
        for (uint256 j; j < n; ++j) {
            address m = members[F][j];
            vm.prank(m);
            try c.claimPayout() {} catch {}
            vm.prank(m);
            try c.claimTopUp() {} catch {}
            vm.prank(m);
            try c.withdrawBond() {} catch {}
        }
    }

    function _idx(address a) internal view returns (uint256) {
        for (uint256 i; i < watched.length; ++i) if (watched[i] == a) return i;
        revert("unwatched");
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
