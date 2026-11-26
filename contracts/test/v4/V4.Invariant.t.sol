// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {V4Base} from "./helpers/V4Base.sol";
import {V4Handler} from "./helpers/V4Handler.sol";
import {Circle} from "../../Circle.sol";

/// GROUP 5 - CONSERVATION INVARIANTS on the fork (real USDT circle; members hold a 50% tier so shortfalls occur).
contract V4InvariantTest is V4Base {
    uint8 internal constant N = 4;
    V4Handler internal h;
    Circle internal ci;
    address internal tk;

    function _token() internal pure virtual returns (address) {
        return USDT;
    }

    function setUp() public virtual override {
        super.setUp();
        tk = _token();
        _cleanCircle(tk, C, N);
        _cleanCircle(tk, C, N); // tier 5000 => bond 150 < 300 of coverable misses => shortfalls reachable
        ci = _make(tk, C, N, 2 days, 1 days, u[0]);
        address[] memory ms = new address[](N);
        for (uint256 i; i < N; ++i) ms[i] = u[i];
        h = new V4Handler(ci, ms, stranger);
        targetContract(address(h));
    }

    function _sumBonds() internal view returns (uint256 s) {
        for (uint256 i; i < N; ++i) s += ci.memberStatus(u[i]).bond;
    }

    function _unclaimedPots() internal view returns (uint256 s) {
        for (uint256 r; r < N; ++r) {
            Circle.RoundInfo memory ri = ci.roundInfo(r);
            if (!ri.claimed) s += ri.pot;
        }
    }

    function _unpaidTopUps() internal view returns (uint256 s) {
        for (uint256 r; r < N; ++r) {
            Circle.RoundInfo memory ri = ci.roundInfo(r);
            s += ri.topUpFunded - ri.topUpPaid;
        }
    }

    /// deposits == payouts + still held; and tokens only ever move between the members and the circle.
    /// forge-config: default.invariant.runs = 16
    /// forge-config: default.invariant.depth = 100
    function invariant_LedgerReconciles() public view {
        assertEq(h.deposited(), h.paidOut() + _bal(tk, address(ci)), "deposited == paidOut + held");
        assertEq(h.membersTotal() + _bal(tk, address(ci)), h.initialTotal(), "no token leaks elsewhere");
    }

    /// balance == remaining bonds + unclaimed pots + unpaid top-ups.
    /// forge-config: default.invariant.runs = 16
    /// forge-config: default.invariant.depth = 100
    function invariant_BalanceEqualsLiabilities() public view {
        assertEq(_bal(tk, address(ci)), _sumBonds() + _unclaimedPots() + _unpaidTopUps(), "held == liabilities");
    }

    /// after the scripted exits the circle holds nothing.
    /// forge-config: default.invariant.runs = 16
    /// forge-config: default.invariant.depth = 100
    function invariant_NoFundsStuckAfterWindDown() public view {
        if (h.frozen()) assertEq(_bal(tk, address(ci)), 0, "funds stuck after wind-down");
    }

    /// Proves the handler really drives every action (including shortfalls and top-ups) and keeps the books.
    function test_HandlerScriptedFlow_ExercisesEveryAction() public {
        h.joinMany(15);
        assertEq(h.nJoin(), 4);
        assertTrue(ci.started());
        _warpTo(_open(ci, 0));
        h.payMany(7); // u3 skips everything
        _warpTo(_dl(ci, 0) + 1);
        h.claimPayout(0); // overdue pot: settles round 0 through the claim path
        assertEq(h.nPay(), 3);
        assertEq(h.nClaim(), 1);
        _warpTo(_dl(ci, N - 1) + 1);
        for (uint256 k; k < N; ++k) h.coverMany(15);
        assertGt(h.nCover(), 0, "third-party covers happened");
        assertGt(ci.memberStatus(u[0]).owed + ci.memberStatus(u[3]).owed, 0, "discounted bonds create a shortfall");
        h.finalize();
        h.exitMany(15);
        assertGt(h.nRepay(), 0);
        assertGt(h.nTopUp(), 0);
        h.exitMany(15); // second pass: top-ups funded by later repayments
        assertEq(_bal(tk, address(ci)), 0, "nothing stuck");
        assertEq(h.deposited(), h.paidOut());
        assertEq(h.membersTotal(), h.initialTotal());
    }

    /// The wind-down action itself (it only fires late in a run, once enough random actions happened).
    function test_HandlerWindDown_EmptiesPartiallyPlayedCircle() public {
        h.joinMany(15);
        _warpTo(_open(ci, 0));
        h.payMany(15);
        h.claimPayout(0);
        for (uint256 k; k < 45; ++k) h.finalize(); // advance the handler's action counter
        h.windDown();
        assertTrue(h.frozen());
        assertEq(_bal(tk, address(ci)), 0);
        assertEq(h.deposited(), h.paidOut());
    }

    function test_HandlerWindDown_BeforeStartRefundsEveryone() public {
        h.joinMany(7); // only three seats filled
        for (uint256 k; k < 45; ++k) h.finalize();
        assertGt(_bal(tk, address(ci)), 0);
        h.windDown();
        assertEq(_bal(tk, address(ci)), 0);
        assertEq(h.deposited(), h.paidOut());
    }

    // -------- stateless: fuzzed skip patterns, then the wind-down --------

    /// forge-config: default.fuzz.runs = 24
    function testFuzz_RandomSkipPatterns_NoFundsStuck(uint16 skipBits, uint8 repayMask, bool useUsdc) public {
        address token = useUsdc ? USDC : tk;
        if (useUsdc) {
            _cleanCircle(token, C, N);
            _cleanCircle(token, C, N);
        }
        Circle f = _make(token, C, N, D, G, u[0]);
        _joinAll(f, N);
        uint256 total = _bal(token, address(f));
        for (uint256 i; i < N; ++i) total += _bal(token, u[i]);
        for (uint256 r; r < N; ++r) {
            _warpTo(_open(f, r));
            for (uint256 i; i < N; ++i) {
                if ((skipBits >> (r * N + i)) & 1 == 1) continue;
                if (f.memberStatus(u[i]).nextRound != r) continue;
                _pay(f, i);
            }
            _warpTo(_dl(f, r) + 1);
            for (uint256 i; i < N; ++i) {
                while (f.memberStatus(u[i]).nextRound <= r) _cover(f, i);
            }
        }
        ci = f;
        vm.prank(stranger);
        f.finalize();
        for (uint256 i; i < N; ++i) {
            vm.prank(u[i]);
            f.claimPayout();
        }
        for (uint256 i; i < N; ++i) {
            if ((repayMask >> i) & 1 == 1 && f.memberStatus(u[i]).owed != 0) _repay(f, i);
        }
        for (uint256 i; i < N; ++i) {
            if (f.topUpDue(u[i]) != 0) {
                vm.prank(u[i]);
                f.claimTopUp();
            }
            if (f.memberStatus(u[i]).bond != 0) _withdraw(f, i);
        }
        assertEq(_bal(token, address(f)), 0, "circle holds zero after every exit");
        uint256 end;
        for (uint256 i; i < N; ++i) end += _bal(token, u[i]);
        assertEq(end, total, "tokens conserved among members");
    }
}

/// Same invariants with a USDC circle.
contract V4InvariantUsdcTest is V4InvariantTest {
    function _token() internal pure override returns (address) {
        return USDC;
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
