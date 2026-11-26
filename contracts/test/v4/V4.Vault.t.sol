// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {V4Base} from "./helpers/V4Base.sol";
import {Circle} from "../../Circle.sol";
import {StackVault, IStackVaultRouter} from "../../StackVault.sol";

/// StackVault on the BSC fork with the REAL PancakeSwap V2 router, REAL USDT/USDC, and coexistence with a Circle.
/// Reuses V4Base (pinned fork, keccak EOA wallets with no code, skip-if-RPC-unreachable).
contract V4VaultTest is V4Base {
    uint8 internal constant N = 4;
    StackVault internal vault;

    uint256 internal constant TOTAL = 10_000e18;
    uint256 internal constant PER = 1_000e18;

    function setUp() public virtual override {
        super.setUp();
        vault = new StackVault(ROUTER, WBNB, USDC, USDT);
        vm.deal(u[0], 10 ether);
        vm.deal(u[1], 10 ether);
        vm.deal(stranger, 10 ether);
    }

    // ------------------------------------------------------------------ helpers
    function _plan(address who, address token, uint256 total, uint256 per, uint32 interval, uint16 bps)
        internal
        returns (uint256 id)
    {
        vm.startPrank(who);
        IERC20(token).approve(address(vault), total);
        id = vault.createPlan(token, total, per, interval, bps);
        vm.stopPrank();
    }

    function _path(address token) internal pure returns (address[] memory p) {
        p = new address[](2);
        p[0] = token;
        p[1] = WBNB;
    }

    function _quote(address token, uint256 amountIn) internal view returns (uint256) {
        return IStackVaultRouter(ROUTER).getAmountsOut(amountIn, _path(token))[1];
    }

    function _stack(address who, uint256 id) internal {
        vm.prank(who);
        vault.stack(id, 100, 0, block.timestamp + 1 hours);
    }

    function _assertClean(address token) internal view {
        assertEq(address(vault).balance, 0, "vault holds no BNB");
        assertEq(IERC20(token).allowance(address(vault), ROUTER), 0, "router allowance is zero");
    }

    // ------------------------------------------------------------------ createPlan
    function _createChecks(address token) internal {
        uint256 start = _bal(token, u[0]);
        vm.startPrank(u[0]);
        IERC20(token).approve(address(vault), TOTAL);
        vm.expectEmit(address(vault));
        emit StackVault.PlanCreated(1, u[0], token, TOTAL, PER, 1 days, 100);
        uint256 id = vault.createPlan(token, TOTAL, PER, 1 days, 100);
        vm.stopPrank();
        assertEq(id, 1);
        assertEq(vault.planCount(), 1);
        StackVault.Plan memory p = vault.getPlan(id);
        assertEq(p.owner, u[0]);
        assertEq(p.token, token);
        assertEq(p.remaining, TOTAL);
        assertEq(p.perBuyAmount, PER);
        assertEq(p.minIntervalSeconds, 1 days);
        assertEq(p.maxSlippageBps, 100);
        assertEq(p.lastStackedAt, 0);
        assertEq(start - _bal(token, u[0]), TOTAL, "exact budget pulled");
        assertEq(_bal(token, address(vault)), TOTAL);
        assertEq(IERC20(token).allowance(u[0], address(vault)), 0, "allowance consumed");
        assertEq(vault.nextStackAt(id), 0);
    }

    function test_CreatePlan_USDT() public {
        _createChecks(USDT);
    }

    function test_CreatePlan_USDC() public {
        _createChecks(USDC);
    }

    function test_CreatePlan_InvalidInputsRevert() public {
        vm.startPrank(u[0]);
        IERC20(USDT).approve(address(vault), TOTAL);
        vm.expectRevert(abi.encodeWithSelector(StackVault.TokenNotAllowed.selector, WBNB));
        vault.createPlan(WBNB, TOTAL, PER, 1 days, 100);
        vm.expectRevert(StackVault.InvalidParameters.selector);
        vault.createPlan(USDT, 0, PER, 1 days, 100);
        vm.expectRevert(StackVault.InvalidParameters.selector);
        vault.createPlan(USDT, TOTAL, 0, 1 days, 100);
        vm.expectRevert(StackVault.InvalidParameters.selector);
        vault.createPlan(USDT, TOTAL, TOTAL + 1, 1 days, 100);
        vm.expectRevert(StackVault.InvalidParameters.selector);
        vault.createPlan(USDT, TOTAL, PER, 366 days, 100);
        vm.expectRevert(StackVault.InvalidParameters.selector);
        vault.createPlan(USDT, TOTAL, PER, 1 days, 0);
        vm.expectRevert(StackVault.InvalidParameters.selector);
        vault.createPlan(USDT, TOTAL, PER, 1 days, 501);
        vm.expectRevert(abi.encodeWithSelector(StackVault.AllowanceNotExact.selector, TOTAL - 1, TOTAL));
        vault.createPlan(USDT, TOTAL - 1, PER, 1 days, 100);
        vm.stopPrank();
        assertEq(vault.planCount(), 0);
        assertEq(_bal(USDT, address(vault)), 0);
    }

    // ------------------------------------------------------------------ stack
    function _stackChecks(address token) internal {
        uint256 id = _plan(u[0], token, TOTAL, PER, 1 days, 100);
        (uint256 amountIn, uint256 quoted, uint256 floorOut) = vault.previewStack(id, 50);
        assertEq(amountIn, PER);
        assertGt(quoted, 0);
        assertEq(quoted, _quote(token, PER));
        uint256 bnbBefore = u[0].balance;
        uint256 usdBefore = _bal(token, u[0]);

        vm.prank(u[0]);
        vm.expectEmit(address(vault));
        emit StackVault.Stacked(id, u[0], PER, quoted, TOTAL - PER);
        vault.stack(id, 50, 0, block.timestamp + 1 hours);

        uint256 got = u[0].balance - bnbBefore;
        assertGe(got, floorOut, "BNB at the owner >= enforced floor");
        assertEq(got, quoted, "same block, same reserves: output equals the quote");
        assertEq(vault.getPlan(id).remaining, TOTAL - PER, "remaining fell by exactly amountIn");
        assertEq(_bal(token, address(vault)), TOTAL - PER, "vault token balance fell by exactly amountIn");
        assertEq(_bal(token, u[0]), usdBefore, "owner token balance untouched by a stack");
        assertEq(vault.getPlan(id).lastStackedAt, block.timestamp);
        _assertClean(token);
    }

    function test_Stack_USDT() public {
        _stackChecks(USDT);
    }

    function test_Stack_USDC() public {
        _stackChecks(USDC);
    }

    function test_Stack_SlippageAbovePlanCapReverts() public {
        uint256 id = _plan(u[0], USDT, TOTAL, PER, 1 days, 100);
        vm.prank(u[0]);
        vm.expectRevert(abi.encodeWithSelector(StackVault.SlippageTooHigh.selector, 101, 100));
        vault.stack(id, 101, 0, block.timestamp + 1 hours);
        vm.expectRevert(abi.encodeWithSelector(StackVault.SlippageTooHigh.selector, 500, 100));
        vault.previewStack(id, 500);
        assertEq(vault.getPlan(id).remaining, TOTAL);
        assertEq(u[0].balance, 10 ether);
    }

    function test_Stack_MinAmountOutAboveAchievable_RevertsStateUnchanged() public {
        uint256 id = _plan(u[0], USDT, TOTAL, PER, 1 days, 100);
        uint256 quoted = _quote(USDT, PER);
        StackVault.Plan memory b = vault.getPlan(id);
        vm.prank(u[0]);
        vm.expectRevert(bytes("PancakeRouter: INSUFFICIENT_OUTPUT_AMOUNT"));
        vault.stack(id, 100, quoted + 1, block.timestamp + 1 hours);
        StackVault.Plan memory a = vault.getPlan(id);
        assertEq(a.remaining, b.remaining, "remaining unchanged");
        assertEq(a.lastStackedAt, b.lastStackedAt, "lastStackedAt unchanged (interval not consumed)");
        assertEq(_bal(USDT, address(vault)), TOTAL);
        assertEq(u[0].balance, 10 ether);
        _assertClean(USDT);
        _stack(u[0], id); // immediately retryable
        assertEq(vault.getPlan(id).remaining, TOTAL - PER);
    }

    function test_Stack_DeadlineAndNothingToStack() public {
        uint256 id = _plan(u[0], USDC, PER, PER, 0, 100);
        vm.prank(u[0]);
        vm.expectRevert(StackVault.DeadlinePassed.selector);
        vault.stack(id, 100, 0, block.timestamp - 1);
        _stack(u[0], id);
        assertEq(vault.getPlan(id).remaining, 0);
        vm.prank(u[0]);
        vm.expectRevert(StackVault.NothingToStack.selector);
        vault.stack(id, 100, 0, block.timestamp + 1 hours);
        _assertClean(USDC);
    }

    function test_Stack_IntervalEnforced_WithWarp() public {
        uint256 id = _plan(u[0], USDT, TOTAL, PER, 1 days, 100);
        uint256 t0 = block.timestamp;
        _stack(u[0], id);
        assertEq(vault.nextStackAt(id), t0 + 1 days);
        vm.prank(u[0]);
        vm.expectRevert(abi.encodeWithSelector(StackVault.IntervalNotElapsed.selector, t0 + 1 days));
        vault.stack(id, 100, 0, block.timestamp + 1 hours);
        vm.warp(t0 + 1 days - 1);
        vm.prank(u[0]);
        vm.expectRevert(abi.encodeWithSelector(StackVault.IntervalNotElapsed.selector, t0 + 1 days));
        vault.stack(id, 100, 0, block.timestamp + 1 hours);
        vm.warp(t0 + 1 days); // exact boundary is allowed
        uint256 bnb1 = u[0].balance;
        _stack(u[0], id);
        assertGt(u[0].balance, bnb1);
        assertEq(vault.getPlan(id).remaining, TOTAL - 2 * PER);
        assertEq(vault.getPlan(id).lastStackedAt, t0 + 1 days);
        _assertClean(USDT);
    }

    // ------------------------------------------------------------------ ownership / withdraw
    function test_NonOwner_CannotStackOrWithdraw() public {
        uint256 id = _plan(u[0], USDT, TOTAL, PER, 0, 100);
        address[3] memory others = [u[1], stranger, address(vault)];
        for (uint256 i; i < others.length; ++i) {
            vm.prank(others[i]);
            vm.expectRevert(StackVault.NotPlanOwner.selector);
            vault.stack(id, 100, 0, block.timestamp + 1 hours);
            vm.prank(others[i]);
            vm.expectRevert(StackVault.NotPlanOwner.selector);
            vault.withdrawRemaining(id);
        }
        vm.prank(u[0]);
        vm.expectRevert(StackVault.PlanNotFound.selector);
        vault.withdrawRemaining(99);
        assertEq(vault.getPlan(id).remaining, TOTAL);
        assertEq(_bal(USDT, address(vault)), TOTAL);
        assertEq(u[1].balance, 10 ether);
    }

    function _withdrawChecks(address token) internal {
        uint256 id = _plan(u[0], token, TOTAL, PER, 0, 100);
        _stack(u[0], id);
        _stack(u[0], id);
        uint256 unspent = TOTAL - 2 * PER;
        assertEq(vault.getPlan(id).remaining, unspent);
        uint256 b = _bal(token, u[0]);
        vm.prank(u[0]);
        vm.expectEmit(address(vault));
        emit StackVault.Withdrawn(id, u[0], unspent);
        vault.withdrawRemaining(id);
        assertEq(_bal(token, u[0]) - b, unspent, "exact unspent amount returned");
        assertEq(_bal(token, address(vault)), 0);
        assertEq(vault.getPlan(id).remaining, 0);
        vm.prank(u[0]);
        vm.expectRevert(StackVault.NothingToWithdraw.selector);
        vault.withdrawRemaining(id);
        vm.prank(u[0]);
        vm.expectRevert(StackVault.NothingToStack.selector);
        vault.stack(id, 100, 0, block.timestamp + 1 hours);
        _assertClean(token);
    }

    function test_WithdrawRemaining_ExactUnspent_USDT() public {
        _withdrawChecks(USDT);
    }

    function test_WithdrawRemaining_ExactUnspent_USDC() public {
        _withdrawChecks(USDC);
    }

    // ------------------------------------------------------------------ refunds
    function test_Refund_Bnb_SendThenRefund() public {
        uint256 start = u[0].balance;
        vm.prank(u[0]);
        vm.expectEmit(address(vault));
        emit StackVault.BnbReceived(u[0], 3 ether);
        (bool ok,) = address(vault).call{value: 3 ether}("");
        assertTrue(ok);
        assertEq(vault.bnbCredit(u[0]), 3 ether);
        assertEq(address(vault).balance, 3 ether);
        vm.prank(u[1]);
        vm.expectRevert(StackVault.NothingToRefund.selector);
        vault.refundBnb();
        vm.prank(u[0]);
        vm.expectEmit(address(vault));
        emit StackVault.BnbRefunded(u[0], 3 ether);
        vault.refundBnb();
        assertEq(u[0].balance, start, "lossless");
        assertEq(address(vault).balance, 0);
        assertEq(vault.bnbCredit(u[0]), 0);
        vm.prank(u[0]);
        vm.expectRevert(StackVault.NothingToRefund.selector);
        vault.refundBnb();
    }

    function _tokenRefund(address token) internal {
        uint256 amt = 1_234e18;
        uint256 start = _bal(token, u[0]);
        vm.startPrank(u[0]);
        IERC20(token).approve(address(vault), amt);
        vm.expectEmit(address(vault));
        emit StackVault.TokenDeposited(u[0], token, amt);
        vault.depositToken(token, amt);
        vm.stopPrank();
        assertEq(vault.tokenCredit(u[0], token), amt);
        assertEq(_bal(token, address(vault)), amt);
        vm.prank(u[0]);
        vm.expectEmit(address(vault));
        emit StackVault.TokenRefunded(u[0], token, amt);
        vault.refundToken(token);
        assertEq(_bal(token, u[0]), start, "lossless round trip with the real token");
        assertEq(_bal(token, address(vault)), 0);
        assertEq(vault.tokenCredit(u[0], token), 0);
    }

    function test_Refund_Token_DepositThenRefund_USDT() public {
        _tokenRefund(USDT);
    }

    function test_Refund_Token_DepositThenRefund_USDC() public {
        _tokenRefund(USDC);
    }

    function test_Refund_NobodyCanRefundAnotherAccountsCredit() public {
        vm.prank(u[0]);
        (bool ok,) = address(vault).call{value: 2 ether}("");
        assertTrue(ok);
        vm.startPrank(u[0]);
        IERC20(USDT).approve(address(vault), 500e18);
        vault.depositToken(USDT, 500e18);
        vm.stopPrank();
        uint256 plan1 = _plan(u[1], USDT, TOTAL, PER, 0, 100); // u[1] funds are plan funds, not credit
        address[3] memory others = [u[1], stranger, address(vault)];
        for (uint256 i; i < others.length; ++i) {
            vm.startPrank(others[i]);
            vm.expectRevert(StackVault.NothingToRefund.selector);
            vault.refundBnb();
            vm.expectRevert(StackVault.NothingToRefund.selector);
            vault.refundToken(USDT);
            vm.expectRevert(StackVault.NothingToRefund.selector);
            vault.refundToken(USDC);
            vm.stopPrank();
        }
        assertEq(vault.bnbCredit(u[0]), 2 ether, "credit intact");
        assertEq(vault.tokenCredit(u[0], USDT), 500e18, "credit intact");
        assertEq(vault.getPlan(plan1).remaining, TOTAL, "plan funds cannot be refunded as credit");
        assertEq(_bal(USDT, address(vault)), TOTAL + 500e18);
        // the real owner of the credit gets exactly it back, nothing of the plan
        vm.startPrank(u[0]);
        vault.refundBnb();
        vault.refundToken(USDT);
        vm.stopPrank();
        assertEq(_bal(USDT, address(vault)), TOTAL, "only the plan budget remains");
        assertEq(address(vault).balance, 0);
    }

    // ------------------------------------------------------------------ COEXISTENCE: circle + vault, same wallets
    Circle internal ci;
    uint256 internal id0;
    uint256 internal id1;

    function _dep(address who, address token, uint256 amt) internal {
        vm.startPrank(who);
        IERC20(token).approve(address(vault), amt);
        vault.depositToken(token, amt);
        vm.stopPrank();
    }

    function _sendBnb(address who, uint256 amt) internal {
        vm.prank(who);
        (bool ok,) = address(vault).call{value: amt}("");
        assertTrue(ok);
    }

    /// Circle balance == bonds + pots (+ unpaid top-ups); vault balance == plan remaining + credits; BNB == credits.
    function _reconcile() internal view {
        assertEq(_bal(USDT, address(ci)), _liabilities(ci, ci.getMembers()), "circle USDT == bonds + pots");
        assertEq(_bal(USDC, address(ci)), 0, "circle never holds USDC");
        assertEq(address(ci).balance, 0, "circle never holds BNB");
        assertEq(
            _bal(USDT, address(vault)),
            vault.getPlan(id0).remaining + vault.tokenCredit(u[0], USDT) + vault.tokenCredit(u[1], USDT),
            "vault USDT == plan remaining + credits"
        );
        assertEq(
            _bal(USDC, address(vault)),
            vault.getPlan(id1).remaining + vault.tokenCredit(u[0], USDC) + vault.tokenCredit(u[1], USDC),
            "vault USDC == plan remaining + credits"
        );
        assertEq(address(vault).balance, vault.bnbCredit(u[0]) + vault.bnbCredit(u[1]), "vault BNB == BNB credits");
    }

    function _setupBoth() internal {
        id0 = _plan(u[0], USDT, 2_000e18, 250e18, 1 days, 100);
        id1 = _plan(u[1], USDC, 500e18, 100e18, 0, 100);
        _dep(u[0], USDT, 77e18);
        _dep(u[1], USDC, 33e18);
        _sendBnb(u[0], 1 ether);
        _sendBnb(u[1], 2 ether);
        ci = _mk(USDT, N); // real USDT circle created by the same wallet that owns a vault plan
        _reconcile();
        _joinAll(ci, N);
        assertEq(_bal(USDT, address(ci)), 4 * 3 * C);
        _reconcile();
    }

    function test_Coexist_OneFlow_BothReconcileToTheWei() public {
        uint256 usdt0 = _bal(USDT, u[0]);
        uint256 bnb0 = u[0].balance;
        uint256 u1UsdcBefore = _bal(USDC, u[1]);
        _setupBoth();
        uint256 bnbGot;
        for (uint256 r; r < N; ++r) {
            _warpTo(_open(ci, r));
            for (uint256 i; i < N; ++i) _pay(ci, i);
            uint256 q = _quote(USDT, 250e18);
            uint256 b = u[0].balance;
            _stack(u[0], id0); // same wallet, same moment, other contract
            assertEq(u[0].balance - b, q, "BNB reaches the plan owner");
            bnbGot += q;
            if (r == 0) _stack(u[1], id1);
            _reconcile();
            _claim(ci, r);
            _reconcile();
        }
        assertEq(vault.getPlan(id0).remaining, 1_000e18);
        assertEq(vault.getPlan(id1).remaining, 400e18);
        ci.finalize();
        _reconcile();
        _withdrawAll(ci, N);
        assertEq(_bal(USDT, address(ci)), 0, "circle fully settled");
        _reconcile();
        assertEq(address(vault).balance, 3 ether, "vault holds only BNB credits, never swap proceeds");
        assertEq(_bal(USDT, address(vault)), 1_000e18 + 77e18);

        // unwind the vault side; every wei goes back to its owner
        vm.startPrank(u[0]);
        vault.withdrawRemaining(id0);
        vault.refundToken(USDT);
        vault.refundBnb();
        vm.stopPrank();
        vm.startPrank(u[1]);
        vault.withdrawRemaining(id1);
        vault.refundToken(USDC);
        vault.refundBnb();
        vm.stopPrank();
        assertEq(_bal(USDT, address(vault)) + _bal(USDC, address(vault)) + address(vault).balance, 0);
        assertEq(_bal(USDT, u[0]), usdt0 - 4 * 250e18, "u0: circle nets zero, vault cost exactly 4 x 250");
        assertEq(u[0].balance, bnb0 + bnbGot, "u0: BNB = exactly the swap proceeds");
        assertEq(_bal(USDC, u[1]), u1UsdcBefore - 100e18, "u1: one 100 USDC stack");
    }

    function test_Coexist_NeitherContractCanTouchTheOthersFunds() public {
        _setupBoth();
        // no allowance either way
        address[2] memory toks = [USDT, USDC];
        for (uint256 i; i < 2; ++i) {
            assertEq(IERC20(toks[i]).allowance(address(vault), address(ci)), 0);
            assertEq(IERC20(toks[i]).allowance(address(ci), address(vault)), 0);
        }
        // each contract, acting as msg.sender on the other, has no standing at all
        vm.prank(address(vault));
        vm.expectRevert(Circle.NotMember.selector);
        ci.withdrawBond();
        vm.prank(address(vault));
        vm.expectRevert(Circle.NotMember.selector);
        ci.claimPayout();
        vm.startPrank(address(ci));
        vm.expectRevert(StackVault.NotPlanOwner.selector);
        vault.withdrawRemaining(id0);
        vm.expectRevert(StackVault.NotPlanOwner.selector);
        vault.stack(id0, 100, 0, block.timestamp + 1 hours);
        vm.expectRevert(StackVault.NothingToRefund.selector);
        vault.refundToken(USDT);
        vm.expectRevert(StackVault.NothingToRefund.selector);
        vault.refundBnb();
        vm.stopPrank();
        // a circle member with no vault credit cannot pull vault funds; a vault-only user cannot pull bonds
        vm.startPrank(u[2]);
        vm.expectRevert(StackVault.NothingToRefund.selector);
        vault.refundToken(USDT);
        vm.expectRevert(StackVault.NotPlanOwner.selector);
        vault.withdrawRemaining(id0);
        vm.stopPrank();
        vm.prank(stranger);
        vm.expectRevert(Circle.NotMember.selector);
        ci.withdrawBond();
        // the vault credits/plan of u0 never change u0's circle bond, and vice versa
        uint256 bondBefore = ci.memberStatus(u[0]).bond;
        vm.startPrank(u[0]);
        vault.refundToken(USDT);
        vault.refundBnb();
        vault.withdrawRemaining(id0);
        vm.stopPrank();
        assertEq(ci.memberStatus(u[0]).bond, bondBefore, "circle bond unaffected by vault exits");
        assertEq(_bal(USDT, address(ci)), 4 * 3 * C);
        _reconcile();
    }

    function _sel(string memory sig) internal pure returns (bytes4) {
        return bytes4(keccak256(bytes(sig)));
    }

    function _hasSel(address target, bytes4 sel) internal view returns (bool) {
        bytes memory code = target.code;
        for (uint256 i; i + 4 <= code.length; ++i) {
            if (code[i] == sel[0] && code[i + 1] == sel[1] && code[i + 2] == sel[2] && code[i + 3] == sel[3]) {
                return true;
            }
        }
        return false;
    }

    function _hasAddr(address target, address needle) internal view returns (bool) {
        bytes memory code = target.code;
        bytes20 n = bytes20(needle);
        for (uint256 i; i + 20 <= code.length; ++i) {
            if (code[i] != n[0]) continue;
            bool same = true;
            for (uint256 j = 1; j < 20; ++j) {
                if (code[i + j] != n[j]) {
                    same = false;
                    break;
                }
            }
            if (same) return true;
        }
        return false;
    }

    function test_Coexist_VaultHasNoFunctionThatInteractsWithTheCircle() public {
        _setupBoth();
        string[11] memory circleSigs = [
            "join()", "joinWithCode(bytes32)", "leave()", "contribute()", "coverDefault(address)",
            "syncReputation(address)", "repayShortfall()", "claimTopUp()", "claimPayout()", "finalize()",
            "withdrawBond()"
        ];
        string[6] memory vaultSigs = [
            "refundBnb()", "depositToken(address,uint256)", "refundToken(address)",
            "createPlan(address,uint256,uint256,uint32,uint16)", "stack(uint256,uint16,uint256,uint256)",
            "withdrawRemaining(uint256)"
        ];
        // circle entry points do not exist on the vault (and vault entry points not on the circle)
        for (uint256 i; i < circleSigs.length; ++i) {
            bytes4 s = _sel(circleSigs[i]);
            assertFalse(_hasSel(address(vault), s), circleSigs[i]);
            vm.prank(u[0]);
            (bool ok,) = address(vault).call(abi.encodePacked(s, bytes32(uint256(uint160(u[0])))));
            assertFalse(ok, circleSigs[i]);
            assertTrue(_hasSel(address(ci), s), "positive control: circle has its own selectors");
        }
        for (uint256 i; i < vaultSigs.length; ++i) {
            bytes4 s = _sel(vaultSigs[i]);
            assertFalse(_hasSel(address(ci), s), vaultSigs[i]);
            vm.prank(u[0]);
            (bool ok,) = address(ci).call(abi.encodePacked(s, bytes32(uint256(uint160(u[0])))));
            assertFalse(ok, vaultSigs[i]);
            assertTrue(_hasSel(address(vault), s), "positive control: vault has its own selectors");
        }
        // neither bytecode embeds the other's address, nor the factory / registry (no hidden link)
        assertTrue(_hasAddr(address(vault), ROUTER), "positive control: scan finds immutables");
        assertTrue(_hasAddr(address(ci), USDT), "positive control: scan finds immutables");
        assertFalse(_hasAddr(address(vault), address(ci)));
        assertFalse(_hasAddr(address(vault), address(factory)));
        assertFalse(_hasAddr(address(vault), address(registry)));
        assertFalse(_hasAddr(address(vault), AGENT));
        assertFalse(_hasAddr(address(ci), address(vault)));
        assertFalse(_hasAddr(address(factory), address(vault)));
        assertFalse(_hasAddr(address(registry), address(vault)));
        // the vault is not a registered circle and cannot write reputation
        assertFalse(registry.isCircle(address(vault)));
        vm.prank(address(vault));
        vm.expectRevert();
        registry.recordCompletion(u[0], C, N);
        // vault activity never changes anything the circle reads about u0
        uint16 tierBefore = registry.tierOf(u[0]);
        _stack(u[0], id0);
        assertEq(registry.tierOf(u[0]), tierBefore);
        _reconcile();
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
