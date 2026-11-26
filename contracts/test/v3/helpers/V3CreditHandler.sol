// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {StackVault} from "../../../StackVault.sol";
import {MockRouter} from "../../../mocks/MockRouter.sol";
import {MockStable} from "../../../mocks/MockStable.sol";
import {ForceSender} from "./V3CreditActors.sol";

/// Invariant handler covering plans AND credits: BNB sends, depositToken, refunds,
/// create/stack/withdraw, plus donations (plain token transfers, forced BNB).
contract V3CreditHandler is Test {
    StackVault public vault;
    MockRouter public router;
    MockStable public usdc;
    MockStable public usdt;
    address[3] public actors;
    uint256[] public ids;

    // plan ghosts
    uint256 public ghostDeposited;
    uint256 public ghostSwapped;
    uint256 public ghostWithdrawn;
    uint256 public ghostStacks;
    // credit ghosts (per actor)
    mapping(address => uint256) public bnbIn;
    mapping(address => uint256) public bnbOut;
    mapping(address => mapping(address => uint256)) public tokIn;
    mapping(address => mapping(address => uint256)) public tokOut;
    // surplus ghosts
    uint256 public ghostForcedBnb;
    mapping(address => uint256) public ghostDonated;
    // activity counters
    uint256 public nBnbSends;
    uint256 public nBnbRefunds;
    uint256 public nDeposits;
    uint256 public nTokenRefunds;
    uint256 public nRefundRejected;

    constructor(StackVault v, MockRouter r, MockStable c, MockStable t, address[3] memory a) {
        vault = v;
        router = r;
        usdc = c;
        usdt = t;
        actors = a;
    }

    function idsLength() external view returns (uint256) {
        return ids.length;
    }

    function _tok(uint256 seed) internal view returns (MockStable) {
        return seed % 2 == 0 ? usdc : usdt;
    }

    // ---------------- plan actions ----------------

    function create(uint256 who, uint256 tokenSeed, uint256 total, uint256 per, uint256 interval, uint256 bps) external {
        address a = actors[who % 3];
        MockStable tok = _tok(tokenSeed);
        total = bound(total, 1e6, 1e24);
        per = bound(per, 1, total);
        interval = bound(interval, 0, 3 days);
        bps = bound(bps, 1, 500);
        vm.startPrank(a);
        tok.approve(address(vault), total);
        uint256 id = vault.createPlan(address(tok), total, per, uint32(interval), uint16(bps));
        vm.stopPrank();
        ids.push(id);
        ghostDeposited += total;
    }

    function stack(uint256 idSeed, uint256 bps, uint256 dt) external {
        if (ids.length == 0) return;
        uint256 id = ids[idSeed % ids.length];
        StackVault.Plan memory p = vault.getPlan(id);
        vm.warp(block.timestamp + bound(dt, 0, 2 days));
        bps = bound(bps, 0, p.maxSlippageBps);
        uint256 before = IERC20(p.token).balanceOf(address(vault));
        vm.prank(p.owner);
        try vault.stack(id, uint16(bps), 0, block.timestamp + 1) {
            ghostSwapped += before - IERC20(p.token).balanceOf(address(vault));
            ghostStacks++;
        } catch {}
    }

    function withdraw(uint256 idSeed) external {
        if (ids.length == 0 || idSeed % 4 != 0) return;
        uint256 id = ids[idSeed % ids.length];
        StackVault.Plan memory p = vault.getPlan(id);
        vm.prank(p.owner);
        try vault.withdrawRemaining(id) {
            ghostWithdrawn += p.remaining;
        } catch {}
    }

    function moveRate(uint256 r) external {
        router.setRate(bound(r, 1e12, 1e19));
    }

    // ---------------- credit actions ----------------

    function sendBnb(uint256 who, uint256 amt) external {
        address a = actors[who % 3];
        amt = amt % 5 == 0 ? 0 : bound(amt, 1, 100 ether);
        vm.deal(a, a.balance + amt);
        vm.prank(a);
        (bool ok,) = address(vault).call{value: amt}("");
        assertTrue(ok, "plain send must be accepted");
        bnbIn[a] += amt;
        nBnbSends++;
    }

    function refundBnb(uint256 who) external {
        address a = actors[who % 3];
        uint256 credit = vault.bnbCredit(a);
        uint256 before = a.balance;
        vm.prank(a);
        try vault.refundBnb() {
            assertGt(credit, 0, "refunded with no credit");
            assertEq(a.balance - before, credit, "refund != credit");
            assertEq(vault.bnbCredit(a), 0);
            bnbOut[a] += credit;
            nBnbRefunds++;
        } catch {
            assertEq(credit, 0, "refund of real credit reverted");
            nRefundRejected++;
        }
    }

    function depositToken(uint256 who, uint256 tokenSeed, uint256 amt) external {
        address a = actors[who % 3];
        MockStable tok = _tok(tokenSeed);
        amt = bound(amt, 1, 1e24);
        vm.startPrank(a);
        tok.approve(address(vault), amt);
        vault.depositToken(address(tok), amt);
        vm.stopPrank();
        tokIn[a][address(tok)] += amt;
        nDeposits++;
    }

    function refundToken(uint256 who, uint256 tokenSeed) external {
        address a = actors[who % 3];
        MockStable tok = _tok(tokenSeed);
        uint256 credit = vault.tokenCredit(a, address(tok));
        uint256 before = tok.balanceOf(a);
        vm.prank(a);
        try vault.refundToken(address(tok)) {
            assertGt(credit, 0, "refunded with no credit");
            assertEq(tok.balanceOf(a) - before, credit, "refund != credit");
            assertEq(vault.tokenCredit(a, address(tok)), 0);
            tokOut[a][address(tok)] += credit;
            nTokenRefunds++;
        } catch {
            assertEq(credit, 0, "refund of real credit reverted");
            nRefundRejected++;
        }
    }

    // ---------------- surplus (nobody's) ----------------

    function donateToken(uint256 tokenSeed, uint256 amt) external {
        MockStable tok = _tok(tokenSeed);
        amt = bound(amt, 1, 1e24);
        tok.mint(address(this), amt);
        tok.transfer(address(vault), amt);
        ghostDonated[address(tok)] += amt;
    }

    function forceBnb(uint256 amt, bool viaSelfdestruct) external {
        amt = bound(amt, 1, 100 ether);
        if (viaSelfdestruct) {
            vm.deal(address(this), address(this).balance + amt);
            ForceSender f = new ForceSender{value: amt}();
            f.boom(payable(address(vault)));
        } else {
            vm.deal(address(vault), address(vault).balance + amt);
        }
        ghostForcedBnb += amt;
    }

    /// An actor tries to refund while some OTHER actor holds the credit and itself has none:
    /// must always fail and never move anyone's balance.
    function strangerRefund(uint256 who, uint256 tokenSeed) external {
        address a = actors[who % 3];
        MockStable tok = _tok(tokenSeed);
        if (vault.bnbCredit(a) != 0 || vault.tokenCredit(a, address(tok)) != 0) return;
        uint256 vaultBnb = address(vault).balance;
        uint256 vaultTok = tok.balanceOf(address(vault));
        vm.startPrank(a);
        (bool ok,) = address(vault).call(abi.encodeCall(StackVault.refundBnb, ()));
        assertFalse(ok, "stranger BNB refund succeeded");
        (ok,) = address(vault).call(abi.encodeCall(StackVault.refundToken, (address(tok))));
        assertFalse(ok, "stranger token refund succeeded");
        vm.stopPrank();
        assertEq(address(vault).balance, vaultBnb);
        assertEq(tok.balanceOf(address(vault)), vaultTok);
    }

    // ---------------- views ----------------

    function sumRemaining(address token) external view returns (uint256 s) {
        for (uint256 i; i < ids.length; ++i) {
            StackVault.Plan memory p = vault.getPlan(ids[i]);
            if (p.token == token) s += p.remaining;
        }
    }

    function sumRemainingAll() external view returns (uint256 s) {
        for (uint256 i; i < ids.length; ++i) {
            s += vault.getPlan(ids[i]).remaining;
        }
    }

    function sumTokenCredit(address token) external view returns (uint256 s) {
        for (uint256 i; i < 3; ++i) {
            s += vault.tokenCredit(actors[i], token);
        }
    }

    function sumBnbCredit() external view returns (uint256 s) {
        for (uint256 i; i < 3; ++i) {
            s += vault.bnbCredit(actors[i]);
        }
    }
}

// forge-lint: disable-end(unsafe-typecast, block-timestamp)
