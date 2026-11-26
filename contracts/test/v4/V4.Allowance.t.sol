// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {V4Base} from "./helpers/V4Base.sol";
import {FeeTokenImpl} from "./helpers/V4Hostile.sol";
import {Circle} from "../../Circle.sol";
import {CircleFactory} from "../../CircleFactory.sol";
import {StackVault} from "../../StackVault.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/// GROUP 6 - EXACT APPROVAL and fee-on-transfer rejection against the REAL USDT/USDC.
contract V4AllowanceTest is V4Base {
    uint8 internal constant N = 4;
    StackVault internal vault;

    function setUp() public override {
        super.setUp();
        vault = new StackVault(ROUTER, WBNB, USDC, USDT);
    }

    function _tokens() internal pure returns (address[2] memory t) {
        t = [USDT, USDC];
    }

    /// The four wrong allowances for a required amount: oversized, unlimited, undersized, zero.
    function _bad(uint256 req) internal pure returns (uint256[4] memory v) {
        v = [req + 1, type(uint256).max, req - 1, 0];
    }

    function _setAllow(address token, address who, address spender, uint256 amt) internal {
        vm.prank(who);
        IERC20(token).approve(spender, amt);
    }

    // ---------------------------------------------------------------- Circle
    function test_Join_WrongAllowancesRevert() public {
        address[2] memory ts = _tokens();
        for (uint256 t; t < 2; ++t) {
            Circle ci = _mk(ts[t], N);
            uint256 req = ci.requiredBond(u[0]);
            uint256[4] memory bad = _bad(req);
            for (uint256 k; k < 4; ++k) {
                _setAllow(ts[t], u[0], address(ci), bad[k]);
                vm.prank(u[0]);
                vm.expectRevert(abi.encodeWithSelector(Circle.AllowanceNotExact.selector, req, bad[k]));
                ci.join();
            }
            assertEq(ci.getMembers().length, 0, "failed joins leave no seat");
            assertEq(_bal(ts[t], address(ci)), 0);
            _setAllow(ts[t], u[0], address(ci), req);
            vm.prank(u[0]);
            ci.join();
            assertEq(IERC20(ts[t]).allowance(u[0], address(ci)), 0, "allowance 0 after the pull");
        }
    }

    function test_Contribute_WrongAllowancesRevert() public {
        address[2] memory ts = _tokens();
        for (uint256 t; t < 2; ++t) {
            Circle ci = _mk(ts[t], N);
            _joinAll(ci, N);
            uint256[4] memory bad = _bad(C);
            for (uint256 k; k < 4; ++k) {
                _setAllow(ts[t], u[1], address(ci), bad[k]);
                vm.prank(u[1]);
                vm.expectRevert(abi.encodeWithSelector(Circle.AllowanceNotExact.selector, C, bad[k]));
                ci.contribute();
            }
            assertEq(ci.memberStatus(u[1]).nextRound, 0);
            _setAllow(ts[t], u[1], address(ci), C);
            vm.prank(u[1]);
            ci.contribute();
            assertEq(IERC20(ts[t]).allowance(u[1], address(ci)), 0, "allowance 0 after the pull");
            assertEq(ci.roundInfo(0).pot, C);
        }
    }

    function test_RepayShortfall_WrongAllowancesRevert_Usdt() public {
        _cleanCircle(USDT, C, N);
        _cleanCircle(USDT, C, N); // tier 5000 for u0..u3 (reputation is token-agnostic)
        Circle ci = _mk(USDT, N);
        _joinAll(ci, N);
        _skipAllAndCover(ci, N);
        uint256 owed = ci.memberStatus(u[0]).owed;
        assertEq(owed, 150e18);
        uint256[4] memory bad = _bad(owed);
        for (uint256 k; k < 4; ++k) {
            _setAllow(USDT, u[0], address(ci), bad[k]);
            vm.prank(u[0]);
            vm.expectRevert(abi.encodeWithSelector(Circle.AllowanceNotExact.selector, owed, bad[k]));
            ci.repayShortfall();
        }
        assertEq(ci.memberStatus(u[0]).owed, owed, "failed repayments change nothing");
        assertTrue(registry.hasActiveDefault(u[0]));
        _setAllow(USDT, u[0], address(ci), owed);
        vm.prank(u[0]);
        ci.repayShortfall();
        assertEq(IERC20(USDT).allowance(u[0], address(ci)), 0);
        assertFalse(registry.hasActiveDefault(u[0]));
    }

    function test_RepayShortfall_WrongAllowancesRevert_Usdc() public {
        _cleanCircle(USDC, C, N);
        _cleanCircle(USDC, C, N);
        Circle ci = _mk(USDC, N);
        _joinAll(ci, N);
        _skipAllAndCover(ci, N);
        uint256 owed = ci.memberStatus(u[2]).owed;
        assertEq(owed, 150e18);
        uint256[4] memory bad = _bad(owed);
        for (uint256 k; k < 4; ++k) {
            _setAllow(USDC, u[2], address(ci), bad[k]);
            vm.prank(u[2]);
            vm.expectRevert(abi.encodeWithSelector(Circle.AllowanceNotExact.selector, owed, bad[k]));
            ci.repayShortfall();
        }
        _setAllow(USDC, u[2], address(ci), owed);
        vm.prank(u[2]);
        ci.repayShortfall();
        assertEq(IERC20(USDC).allowance(u[2], address(ci)), 0);
    }

    // ---------------------------------------------------------------- StackVault
    function test_VaultCreatePlan_WrongAllowancesRevert() public {
        address[2] memory ts = _tokens();
        uint256 total = 1_000e18;
        for (uint256 t; t < 2; ++t) {
            uint256[4] memory bad = _bad(total);
            for (uint256 k; k < 4; ++k) {
                _setAllow(ts[t], u[0], address(vault), bad[k]);
                vm.prank(u[0]);
                vm.expectRevert(abi.encodeWithSelector(StackVault.AllowanceNotExact.selector, total, bad[k]));
                vault.createPlan(ts[t], total, 100e18, 1 days, 100);
            }
            assertEq(vault.planCount(), t);
            _setAllow(ts[t], u[0], address(vault), total);
            vm.prank(u[0]);
            vault.createPlan(ts[t], total, 100e18, 1 days, 100);
            assertEq(IERC20(ts[t]).allowance(u[0], address(vault)), 0);
            assertEq(_bal(ts[t], address(vault)), total);
        }
    }

    function test_VaultDepositToken_WrongAllowancesRevert() public {
        address[2] memory ts = _tokens();
        uint256 amt = 77e18;
        for (uint256 t; t < 2; ++t) {
            uint256[4] memory bad = _bad(amt);
            for (uint256 k; k < 4; ++k) {
                _setAllow(ts[t], u[0], address(vault), bad[k]);
                vm.prank(u[0]);
                vm.expectRevert(abi.encodeWithSelector(StackVault.AllowanceNotExact.selector, amt, bad[k]));
                vault.depositToken(ts[t], amt);
            }
            assertEq(vault.tokenCredit(u[0], ts[t]), 0);
            _setAllow(ts[t], u[0], address(vault), amt);
            vm.prank(u[0]);
            vault.depositToken(ts[t], amt);
            assertEq(IERC20(ts[t]).allowance(u[0], address(vault)), 0);
            assertEq(vault.tokenCredit(u[0], ts[t]), amt);
        }
    }

    // ---------------------------------------------------------------- fee-on-transfer tokens
    function _feeImpl() internal returns (bytes memory) {
        return address(new FeeTokenImpl()).code;
    }

    /// A circle constructed directly over a fee token at a throwaway address.
    function test_FeeToken_ThrowawayAddress_JoinAndContributeRevert() public {
        address fee = _w("fee-token");
        vm.etch(fee, _feeImpl());
        Circle ci = new Circle(Circle.Config(AGENT, address(registry), fee, uint128(C), N, D, G, bytes32(0), u[0]));
        for (uint256 i; i < N; ++i) FeeTokenImpl(fee).mint(u[i], FUNDS);
        uint256 bond = ci.requiredBond(u[0]);
        FeeTokenImpl(fee).setFee(100);
        vm.startPrank(u[0]);
        IERC20(fee).approve(address(ci), bond);
        vm.expectRevert(Circle.InexactTransfer.selector);
        ci.join();
        vm.stopPrank();
        assertEq(ci.getMembers().length, 0);
        // fee off: the circle fills; fee on again: contribute is rejected, nothing is booked
        FeeTokenImpl(fee).setFee(0);
        for (uint256 i; i < N; ++i) {
            vm.startPrank(u[i]);
            IERC20(fee).approve(address(ci), bond);
            ci.join();
            vm.stopPrank();
        }
        FeeTokenImpl(fee).setFee(100);
        _warpTo(_open(ci, 0));
        vm.startPrank(u[0]);
        IERC20(fee).approve(address(ci), C);
        vm.expectRevert(Circle.InexactTransfer.selector);
        ci.contribute();
        vm.stopPrank();
        assertEq(ci.memberStatus(u[0]).nextRound, 0);
        assertEq(ci.roundInfo(0).pot, 0);
    }

    /// Fee token etched OVER the allowlisted USDT address: factory circles reject it, then USDT is restored.
    function test_FeeToken_OverUsdtAddress_FactoryCircleAndRestore() public {
        bytes memory orig = USDT.code;
        uint256 realBal = _bal(USDT, u[0]);
        Circle ci = _mk(USDT, N);
        uint256 bond = ci.requiredBond(u[0]);
        vm.etch(USDT, _feeImpl());
        for (uint256 i; i < N; ++i) FeeTokenImpl(USDT).mint(u[i], FUNDS);
        FeeTokenImpl(USDT).setFee(100);
        vm.startPrank(u[0]);
        IERC20(USDT).approve(address(ci), bond);
        vm.expectRevert(Circle.InexactTransfer.selector);
        ci.join();
        vm.stopPrank();
        FeeTokenImpl(USDT).setFee(0);
        _joinAll(ci, N);
        FeeTokenImpl(USDT).setFee(100);
        _warpTo(_open(ci, 0));
        vm.startPrank(u[1]);
        IERC20(USDT).approve(address(ci), C);
        vm.expectRevert(Circle.InexactTransfer.selector);
        ci.contribute();
        vm.stopPrank();
        // restore the real token; its own storage was never touched
        vm.etch(USDT, orig);
        assertEq(_bal(USDT, u[0]), realBal, "real USDT balance intact after restore");
        Circle ci2 = _mk(USDT, N);
        _join(ci2, 0);
        assertEq(realBal - _bal(USDT, u[0]), 3 * C, "real USDT joins work again");
    }

    function test_FeeToken_OverUsdtAddress_VaultCreatePlanAndDepositRevert() public {
        bytes memory orig = USDT.code;
        vm.etch(USDT, _feeImpl());
        FeeTokenImpl(USDT).mint(u[0], FUNDS);
        FeeTokenImpl(USDT).setFee(100);
        vm.startPrank(u[0]);
        IERC20(USDT).approve(address(vault), 1_000e18);
        vm.expectRevert(StackVault.InexactTransfer.selector);
        vault.createPlan(USDT, 1_000e18, 100e18, 1 days, 100);
        vm.expectRevert(StackVault.InexactTransfer.selector);
        vault.depositToken(USDT, 1_000e18);
        vm.stopPrank();
        assertEq(vault.planCount(), 0, "no plan recorded");
        assertEq(vault.tokenCredit(u[0], USDT), 0, "no credit recorded");
        vm.etch(USDT, orig);
        _setAllow(USDT, u[0], address(vault), 1_000e18);
        vm.prank(u[0]);
        vault.createPlan(USDT, 1_000e18, 100e18, 1 days, 100);
        assertEq(vault.planCount(), 1);
    }

    function test_FeeToken_ThrowawayAddress_VaultRejectsUnlistedToken() public {
        address fee = _w("fee-token-2");
        vm.etch(fee, _feeImpl());
        FeeTokenImpl(fee).mint(u[0], FUNDS);
        vm.startPrank(u[0]);
        IERC20(fee).approve(address(vault), 100e18);
        vm.expectRevert(abi.encodeWithSelector(StackVault.TokenNotAllowed.selector, fee));
        vault.createPlan(fee, 100e18, 10e18, 1 days, 100);
        vm.expectRevert(abi.encodeWithSelector(StackVault.TokenNotAllowed.selector, fee));
        vault.depositToken(fee, 100e18);
        vm.stopPrank();
    }

    function test_Factory_RejectsTokensOutsideAllowlist() public {
        address fee = _w("fee-token-3");
        vm.etch(fee, _feeImpl());
        address[3] memory bad = [fee, WBNB, address(0)];
        for (uint256 i; i < 3; ++i) {
            vm.expectRevert(abi.encodeWithSelector(CircleFactory.TokenNotAllowed.selector, bad[i]));
            factory.createCircle(bad[i], C, N, D, G);
            vm.expectRevert(abi.encodeWithSelector(CircleFactory.TokenNotAllowed.selector, bad[i]));
            factory.createPrivateCircle(bad[i], C, N, D, G, keccak256("x"));
        }
        assertEq(factory.circleCount(), 0);
        assertTrue(factory.allowedToken(USDT));
        assertTrue(factory.allowedToken(USDC));
        assertFalse(factory.allowedToken(fee));
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
