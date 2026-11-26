// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {V3Base} from "./helpers/V3Base.sol";
import {Mock6} from "./helpers/V3Stubs.sol";
import {StackVault} from "../../StackVault.sol";
import {MockRouter} from "../../mocks/MockRouter.sol";

contract StackVaultDeployTest is V3Base {
    address internal eoa = makeAddr("eoa-no-code");

    function _deploy(address r, address w, address c, address t) internal returns (StackVault) {
        return new StackVault(r, w, c, t);
    }

    // ---------- constructor ----------

    function test_ConstructorStoresImmutables() public view {
        assertEq(vault.router(), address(router));
        assertEq(vault.wbnb(), address(wbnb));
        assertEq(vault.usdc(), address(usdc));
        assertEq(vault.usdt(), address(usdt));
        assertEq(vault.planCount(), 0);
        assertEq(vault.MAX_SLIPPAGE_CAP_BPS(), 500);
    }

    function test_ZeroDependenciesRevert() public {
        vm.expectRevert(abi.encodeWithSelector(StackVault.InvalidDependency.selector, address(0)));
        _deploy(address(0), address(wbnb), address(usdc), address(usdt));
        vm.expectRevert(abi.encodeWithSelector(StackVault.InvalidDependency.selector, address(0)));
        _deploy(address(router), address(0), address(usdc), address(usdt));
        vm.expectRevert(abi.encodeWithSelector(StackVault.InvalidDependency.selector, address(0)));
        _deploy(address(router), address(wbnb), address(0), address(usdt));
        vm.expectRevert(abi.encodeWithSelector(StackVault.InvalidDependency.selector, address(0)));
        _deploy(address(router), address(wbnb), address(usdc), address(0));
    }

    function test_NoCodeDependenciesRevert() public {
        vm.expectRevert(abi.encodeWithSelector(StackVault.InvalidDependency.selector, eoa));
        _deploy(eoa, address(wbnb), address(usdc), address(usdt));
        vm.expectRevert(abi.encodeWithSelector(StackVault.InvalidDependency.selector, eoa));
        _deploy(address(router), eoa, address(usdc), address(usdt));
        vm.expectRevert(abi.encodeWithSelector(StackVault.InvalidDependency.selector, eoa));
        _deploy(address(router), address(wbnb), eoa, address(usdt));
        vm.expectRevert(abi.encodeWithSelector(StackVault.InvalidDependency.selector, eoa));
        _deploy(address(router), address(wbnb), address(usdc), eoa);
    }

    function test_DuplicateStablecoinsRevert() public {
        vm.expectRevert(StackVault.DuplicateStablecoins.selector);
        _deploy(address(router), address(wbnb), address(usdc), address(usdc));
    }

    function test_NonEighteenDecimalsRevert() public {
        Mock6 six = new Mock6();
        vm.expectRevert(abi.encodeWithSelector(StackVault.UnsupportedDecimals.selector, address(six)));
        _deploy(address(router), address(wbnb), address(six), address(usdt));
        vm.expectRevert(abi.encodeWithSelector(StackVault.UnsupportedDecimals.selector, address(six)));
        _deploy(address(router), address(wbnb), address(usdc), address(six));
    }

    function test_RouterWethMismatchReverts() public {
        MockRouter other = new MockRouter(makeAddr("not-wbnb"), RATE);
        vm.expectRevert(StackVault.RouterMismatch.selector);
        _deploy(address(other), address(wbnb), address(usdc), address(usdt));
    }

    // ---------- views ----------

    function test_AllowedToken() public view {
        assertTrue(vault.allowedToken(address(usdc)));
        assertTrue(vault.allowedToken(address(usdt)));
        assertFalse(vault.allowedToken(address(wbnb)));
        assertFalse(vault.allowedToken(address(0)));
        assertFalse(vault.allowedToken(alice));
    }

    function test_GetPlanReturnsStoredFields() public {
        uint256 id = _create(alice, address(usdt), 500e18, 100e18, 1 days, 300);
        StackVault.Plan memory p = vault.getPlan(id);
        assertEq(p.owner, alice);
        assertEq(p.token, address(usdt));
        assertEq(p.remaining, 500e18);
        assertEq(p.perBuyAmount, 100e18);
        assertEq(p.minIntervalSeconds, 1 days);
        assertEq(p.maxSlippageBps, 300);
        assertEq(p.lastStackedAt, 0);
    }

    function test_GetPlanUnknownReverts() public {
        vm.expectRevert(StackVault.PlanNotFound.selector);
        vault.getPlan(0);
        vm.expectRevert(StackVault.PlanNotFound.selector);
        vault.getPlan(1);
        vm.expectRevert(StackVault.PlanNotFound.selector);
        vault.nextStackAt(7);
        vm.expectRevert(StackVault.PlanNotFound.selector);
        vault.previewStack(7, 0);
    }

    function test_NextStackAtLifecycle() public {
        uint256 id = _create(alice, address(usdc), 500e18, 100e18, 1 days, 100);
        assertEq(vault.nextStackAt(id), 0, "never stacked");
        _stack(alice, id);
        assertEq(vault.nextStackAt(id), T0 + 1 days);
        vm.warp(T0 + 1 days - 1);
        assertEq(vault.nextStackAt(id), T0 + 1 days);
        vm.warp(T0 + 1 days);
        assertEq(vault.nextStackAt(id), 0, "boundary is allowed");
    }

    function test_PreviewStackValues() public {
        uint256 id = _create(alice, address(usdc), 250e18, 100e18, 1 days, 200);
        (uint256 amountIn, uint256 quoted, uint256 floorOut) = vault.previewStack(id, 200);
        assertEq(amountIn, 100e18);
        assertEq(quoted, 100e18 * RATE / 1e18);
        assertEq(floorOut, quoted * 9800 / 10000);
        (, , uint256 f0) = vault.previewStack(id, 0);
        assertEq(f0, quoted);
    }

    function test_PreviewStackLastPartialAndIgnoresInterval() public {
        uint256 id = _create(alice, address(usdc), 150e18, 100e18, 1 days, 100);
        _stack(alice, id);
        (uint256 amountIn,,) = vault.previewStack(id, 0); // still inside the interval
        assertEq(amountIn, 50e18);
    }

    function test_PreviewStackSlippageAboveCapReverts() public {
        uint256 id = _create(alice, address(usdc), 250e18, 100e18, 1 days, 200);
        vm.expectRevert(abi.encodeWithSelector(StackVault.SlippageTooHigh.selector, 201, 200));
        vault.previewStack(id, 201);
    }

    function test_PreviewStackExhaustedReverts() public {
        uint256 id = _create(alice, address(usdc), 100e18, 100e18, 0, 100);
        _stack(alice, id);
        vm.expectRevert(StackVault.NothingToStack.selector);
        vault.previewStack(id, 0);
    }

    // ---------- no admin surface ----------

    function _probe(string memory sig) internal returns (bool ok) {
        (ok,) = address(vault).call(abi.encodeWithSignature(sig, address(1), uint256(1), uint256(1)));
    }

    function test_NoAdminFunctions() public {
        string[28] memory sigs = [
            "owner()",
            "admin()",
            "pause()",
            "unpause()",
            "paused()",
            "rescue(address)",
            "rescueTokens(address,uint256)",
            "recoverERC20(address,uint256)",
            "sweep(address)",
            "keeper()",
            "setKeeper(address)",
            "setRouter(address)",
            "setFee(uint256)",
            "upgradeTo(address)",
            "upgradeToAndCall(address,bytes)",
            "transferOwnership(address)",
            "renounceOwnership()",
            "acceptOwnership()",
            "initialize()",
            "emergencyWithdraw()",
            "emergencyWithdraw(address)",
            "withdrawAll()",
            "withdrawFees()",
            "grantRole(bytes32,address)",
            "hasRole(bytes32,address)",
            "implementation()",
            "setOwner(address)",
            "selfdestruct()"
        ];
        for (uint256 i; i < sigs.length; ++i) {
            assertFalse(_probe(sigs[i]), sigs[i]);
        }
    }

    /// New truth: a plain BNB send (empty calldata) is accepted and credited to the sender;
    /// anything else (data, no fallback) or any non-payable function still rejects value.
    function test_PlainBnbSendIsCreditedButNothingElseAcceptsValue() public {
        vm.deal(alice, 10 ether);
        vm.startPrank(alice);
        (bool ok,) = address(vault).call{value: 1 ether}("");
        assertTrue(ok, "receive accepts plain send");
        assertEq(vault.bnbCredit(alice), 1 ether);
        assertEq(address(vault).balance, 1 ether);
        (ok,) = address(vault).call{value: 1 ether}(hex"deadbeef");
        assertFalse(ok, "no fallback: unknown selector with value");
        (ok,) = address(vault).call{value: 1 ether}(hex"de");
        assertFalse(ok, "no fallback: short calldata with value");
        (ok,) = address(vault).call{value: 1 ether}(abi.encodeCall(StackVault.withdrawRemaining, (1)));
        assertFalse(ok, "non-payable withdrawRemaining");
        (ok,) = address(vault).call{value: 1 ether}(abi.encodeCall(StackVault.refundBnb, ()));
        assertFalse(ok, "non-payable refundBnb");
        (ok,) = address(vault).call{value: 1 ether}(abi.encodeCall(StackVault.refundToken, (address(usdc))));
        assertFalse(ok, "non-payable refundToken");
        (ok,) = address(vault).call{value: 1 ether}(abi.encodeCall(StackVault.depositToken, (address(usdc), 1)));
        assertFalse(ok, "non-payable depositToken");
        (ok,) = address(vault).call{value: 1 ether}(abi.encodeCall(StackVault.createPlan, (address(usdc), 1, 1, 0, 1)));
        assertFalse(ok, "non-payable createPlan");
        (ok,) = address(vault).call{value: 1 ether}(abi.encodeCall(StackVault.stack, (1, 0, 0, 1)));
        assertFalse(ok, "non-payable stack");
        vm.stopPrank();
        // only the one accepted send landed
        assertEq(address(vault).balance, 1 ether);
        assertEq(vault.bnbCredit(alice), 1 ether);
        assertEq(alice.balance, 9 ether);
    }

    function test_NoFallbackWithoutValue() public {
        (bool ok,) = address(vault).call(hex"deadbeef");
        assertFalse(ok, "unknown selector");
        (ok,) = address(vault).call(hex"de");
        assertFalse(ok, "1-byte calldata");
        (ok,) = address(vault).call(hex"deadbe");
        assertFalse(ok, "3-byte calldata");
    }

    function test_NewViewsStartAtZero() public view {
        assertEq(vault.bnbCredit(alice), 0);
        assertEq(vault.tokenCredit(alice, address(usdc)), 0);
        assertEq(vault.tokenCredit(alice, address(usdt)), 0);
    }

    function test_NoAdminFunctionsIncludingCreditSurface() public {
        // Credit setters/escape hatches must not exist (probe with the generic 3-arg shape).
        string[10] memory sigs = [
            "setCredit(address,uint256)",
            "creditFor(address,address,uint256)",
            "refundTo(address)",
            "refundFor(address)",
            "refundBnbTo(address)",
            "refundTokenTo(address,address)",
            "depositFor(address,address,uint256)",
            "sweepBnb(address)",
            "sweepToken(address)",
            "skim(address)"
        ];
        for (uint256 i; i < sigs.length; ++i) {
            assertFalse(_probe(sigs[i]), sigs[i]);
        }
    }
}

// forge-lint: disable-end(unsafe-typecast, block-timestamp)
