// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {console} from "forge-std/console.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {V4Base} from "./helpers/V4Base.sol";
import {Circle} from "../../Circle.sol";
import {StackVault, IStackVaultRouter} from "../../StackVault.sol";
import {IReputationRegistry} from "../../interfaces/IReputationRegistry.sol";

interface IPancakeFactoryGas {
    function getPair(address a, address b) external view returns (address);
}

interface IRouterFactoryGas {
    function factory() external view returns (address);
}

/// GAS on the BSC fork with REAL USDT / USDC / Agent ID (real balanceOf, no mocks).
/// Every measured call is made COLD (vm.cool on target, token, registry, Agent ID, caller) and reports the callee
/// frame's gas via vm.lastCallGas (excludes the 21,000 intrinsic + calldata a real tx adds). "first" = first call of
/// that kind (zero->nonzero storage writes, cold slots); the rest of the table is later calls.
contract V4GasTest is V4Base {
    struct Acc {
        uint256 n;
        uint256 first;
        uint256 min;
        uint256 max;
        uint256 sum;
    }

    StackVault internal vault;
    string internal tag;
    address[] internal extraCold;

    function _mockAgent() internal pure override returns (bool) {
        return false; // write the REAL Agent ID balance slot so contribute()/join() execute the real contract
    }

    function setUp() public override {
        super.setUp();
        vault = new StackVault(ROUTER, WBNB, USDC, USDT);
        address pairU = IPancakeFactoryGas(IRouterFactoryGas(ROUTER).factory()).getPair(USDT, WBNB);
        address pairC = IPancakeFactoryGas(IRouterFactoryGas(ROUTER).factory()).getPair(USDC, WBNB);
        extraCold.push(ROUTER);
        extraCold.push(WBNB);
        extraCold.push(pairU);
        extraCold.push(pairC);
        extraCold.push(IRouterFactoryGas(ROUTER).factory());
        vm.deal(u[0], 10 ether);
    }

    // ------------------------------------------------------------------ measurement
    function _coolAll(address caller, address target, address token) internal {
        vm.cool(target);
        vm.cool(address(registry));
        vm.cool(token);
        vm.cool(AGENT);
        vm.cool(caller);
        for (uint256 i; i < extraCold.length; ++i) vm.cool(extraCold[i]);
    }

    function _gas(address caller, address target, bytes memory data, address token) internal returns (uint256 g) {
        _coolAll(caller, target, token);
        vm.prank(caller);
        (bool ok,) = target.call(data);
        require(ok, "measured call reverted");
        g = vm.lastCallGas().gasTotalUsed;
    }

    function _add(Acc memory a, uint256 g) internal pure {
        if (a.n == 0) {
            a.first = g;
            a.min = g;
        }
        if (g < a.min) a.min = g;
        if (g > a.max) a.max = g;
        a.sum += g;
        ++a.n;
    }

    function _rep(string memory label, Acc memory a) internal view {
        if (a.n == 0) return;
        console.log(
            string.concat(
                "GAS [", tag, "] ", label, ": n=", vm.toString(a.n), " first=", vm.toString(a.first),
                " min=", vm.toString(a.min), " avg=", vm.toString(a.sum / a.n), " max=", vm.toString(a.max)
            )
        );
    }

    function _one(string memory label, uint256 g) internal view {
        console.log(string.concat("GAS [", tag, "] ", label, ": ", vm.toString(g)));
    }

    function _approve(address who, address token, address spender, uint256 amt) internal {
        vm.prank(who);
        IERC20(token).approve(spender, amt);
    }

    function _setTag(string memory scenario, address token, uint8 n) internal {
        tag = string.concat(scenario, " ", token == USDC ? "USDC" : "USDT", " N=", vm.toString(uint256(n)));
    }

    function _joinM(Circle c, address token, uint8 n) internal {
        Acc memory aj;
        uint256 last;
        for (uint256 i; i < n; ++i) {
            _approve(u[i], token, address(c), c.requiredBond(u[i]));
            uint256 g = _gas(u[i], address(c), abi.encodeCall(Circle.join, ()), token);
            if (i == n - 1) last = g;
            else _add(aj, g);
        }
        _rep("join (not last)", aj);
        _one("join (last, starts the circle)", last);
    }

    // ------------------------------------------------------------------ sanity of the measurement method
    function test_Gas_MeasurementSanity() public {
        Circle c = _mk(USDC, 4);
        _approve(u[0], USDC, address(c), c.requiredBond(u[0]));
        uint256 before_ = gasleft();
        vm.prank(u[0]);
        c.join();
        uint256 delta = before_ - gasleft();
        uint256 lastCall = vm.lastCallGas().gasTotalUsed;
        console.log("join gasleft delta (warm-ish):", delta, " lastCallGas:", lastCall);
        assertGt(lastCall, 50_000);
        assertLe(lastCall, delta);
        assertLt(delta - lastCall, 10_000, "methods agree up to call overhead");
    }

    // ------------------------------------------------------------------ scenario 1: clean circle
    function _clean(address token, uint8 n) internal {
        _setTag("clean", token, n);
        Circle c = _make(token, C, n, D, G, u[0]);
        _joinM(c, token, n);
        Acc memory ap;
        Acc memory ac;
        for (uint256 r; r < n; ++r) {
            _warpTo(_open(c, r));
            for (uint256 i; i < n; ++i) {
                _approve(u[i], token, address(c), C);
                _add(ap, _gas(u[i], address(c), abi.encodeCall(Circle.contribute, ()), token));
            }
            _add(ac, _gas(u[r], address(c), abi.encodeCall(Circle.claimPayout, ()), token));
        }
        _rep("contribute (on time)", ap);
        _rep("claimPayout (funded)", ac);
        uint256 gf = _gas(stranger, address(c), abi.encodeCall(Circle.finalize, ()), token);
        _one("finalize (all clean, N completion notices)", gf);
        Acc memory aw;
        for (uint256 i; i < n; ++i) {
            _add(aw, _gas(u[i], address(c), abi.encodeCall(Circle.withdrawBond, ()), token));
        }
        _rep("withdrawBond", aw);
        assertTrue(c.finalized());
        assertEq(_bal(token, address(c)), 0);
    }

    function test_Gas_Clean_USDC_4() public {
        _clean(USDC, 4);
    }

    function test_Gas_Clean_USDC_12() public {
        _clean(USDC, 12);
    }

    function test_Gas_Clean_USDT_4() public {
        _clean(USDT, 4);
    }

    function test_Gas_Clean_USDT_12() public {
        _clean(USDT, 12);
    }

    // ------------------------------------------------------------------ scenario 2: coverDefault one by one
    /// Warm-up clean circle gives every member a 75% bond, so a skip-all circle also opens shortfalls.
    function _coverScenario(address token, uint8 n) internal {
        _setTag("cover", token, n);
        _cleanCircle(token, C, n);
        Circle c = _make(token, C, n, D, G, u[0]);
        _joinAll(c, n);
        assertEq(c.memberStatus(u[0]).bond, (uint256(n) - 1) * C * 7500 / 10000, "discounted bond");
        _warpTo(_dl(c, n - 1) + 1);
        Acc memory aDef;
        Acc memory aOpen;
        Acc memory aPlain;
        Acc memory aAll;
        for (uint256 i; i < n; ++i) {
            for (uint256 r; r < n; ++r) {
                IReputationRegistry.Stats memory b = _stats(u[i]);
                uint256 g = _gas(stranger, address(c), abi.encodeCall(Circle.coverDefault, (u[i])), token);
                IReputationRegistry.Stats memory a = _stats(u[i]);
                _add(aAll, g);
                if (a.defaults > b.defaults) _add(aDef, g);
                else if (a.activeDefault && !b.activeDefault) _add(aOpen, g);
                else _add(aPlain, g);
            }
        }
        _rep("coverDefault (all)", aAll);
        _rep("coverDefault carrying the default notice", aDef);
        _rep("coverDefault carrying the shortfall-open notice", aOpen);
        _rep("coverDefault with no notice", aPlain);
        Acc memory ac;
        for (uint256 r; r < n; ++r) {
            _add(ac, _gas(u[r], address(c), abi.encodeCall(Circle.claimPayout, ()), token));
        }
        _rep("claimPayout after all covered", ac);
        _one("finalize after all covered", _gas(stranger, address(c), abi.encodeCall(Circle.finalize, ()), token));
        assertEq(_bal(token, address(c)), 0, "bonds fully moved into pots");
    }

    function test_Gas_Cover_USDC_4() public {
        _coverScenario(USDC, 4);
    }

    function test_Gas_Cover_USDC_12() public {
        _coverScenario(USDC, 12);
    }

    function test_Gas_Cover_USDT_4() public {
        _coverScenario(USDT, 4);
    }

    function test_Gas_Cover_USDT_12() public {
        _coverScenario(USDT, 12);
    }

    // ------------------------------------------------------------------ scenarios 3 + 4: worst-case N*N settle in ONE tx
    function _worstSetup(address token, uint8 n) internal returns (Circle c) {
        _cleanCircle(token, C, n);
        c = _make(token, C, n, D, G, u[0]);
        _joinAll(c, n);
        _warpTo(_dl(c, n - 1) + 1); // nobody paid anything
    }

    function _settleOnClaim(address token, uint8 n) internal {
        _setTag("worst-claim", token, n);
        Circle c = _worstSetup(token, n);
        uint256 g = _gas(u[n - 1], address(c), abi.encodeCall(Circle.claimPayout, ()), token);
        _one("claimPayout that settles ALL n*n obligations (default+shortfall notices for every member)", g);
        for (uint256 i; i < n; ++i) assertEq(c.memberStatus(u[i]).nextRound, n, "everything settled");
        assertEq(uint256(c.roundInfo(n - 1).claimed ? 1 : 0), 1);
        console.log(string.concat("GAS [", tag, "] covers performed in that one tx: ", vm.toString(uint256(n) * n)));
    }

    function _settleOnFinalize(address token, uint8 n) internal {
        _setTag("worst-finalize", token, n);
        Circle c = _worstSetup(token, n);
        uint256 g = _gas(stranger, address(c), abi.encodeCall(Circle.finalize, ()), token);
        _one("finalize that settles ALL n*n obligations", g);
        assertTrue(c.finalized());
        for (uint256 i; i < n; ++i) assertTrue(_stats(u[i]).activeDefault);
    }

    function test_Gas_WorstClaim_USDC_4() public {
        _settleOnClaim(USDC, 4);
    }

    function test_Gas_WorstClaim_USDC_12() public {
        _settleOnClaim(USDC, 12);
    }

    function test_Gas_WorstClaim_USDT_4() public {
        _settleOnClaim(USDT, 4);
    }

    function test_Gas_WorstClaim_USDT_12() public {
        _settleOnClaim(USDT, 12);
    }

    function test_Gas_WorstFinalize_USDC_4() public {
        _settleOnFinalize(USDC, 4);
    }

    function test_Gas_WorstFinalize_USDC_12() public {
        _settleOnFinalize(USDC, 12);
    }

    function test_Gas_WorstFinalize_USDT_4() public {
        _settleOnFinalize(USDT, 4);
    }

    function test_Gas_WorstFinalize_USDT_12() public {
        _settleOnFinalize(USDT, 12);
    }

    // ------------------------------------------------------------------ vault
    function _vault(address token) internal {
        tag = string.concat("vault ", token == USDC ? "USDC" : "USDT");
        Acc memory acp;
        uint256[3] memory ids;
        for (uint256 k; k < 3; ++k) {
            _approve(u[0], token, address(vault), 3_000e18);
            uint256 g = _gas(
                u[0], address(vault), abi.encodeCall(StackVault.createPlan, (token, 3_000e18, 1_000e18, 0, 100)), token
            );
            _add(acp, g);
            ids[k] = k + 1;
        }
        _rep("createPlan", acp);
        Acc memory ast;
        uint256 bnb0 = u[0].balance;
        for (uint256 k; k < 3; ++k) {
            uint256 g = _gas(
                u[0], address(vault), abi.encodeCall(StackVault.stack, (ids[0], 100, 0, block.timestamp + 1 hours)), token
            );
            _add(ast, g);
        }
        _rep("stack (real router, same plan)", ast);
        assertGt(u[0].balance, bnb0, "BNB arrived");
        uint256 gs = _gas(
            u[0], address(vault), abi.encodeCall(StackVault.stack, (ids[1], 100, 0, block.timestamp + 1 hours)), token
        );
        _one("stack (first stack of another plan)", gs);
        _one("withdrawRemaining", _gas(u[0], address(vault), abi.encodeCall(StackVault.withdrawRemaining, (ids[2])), token));
        _approve(u[0], token, address(vault), 10e18);
        _one("depositToken", _gas(u[0], address(vault), abi.encodeCall(StackVault.depositToken, (token, 10e18)), token));
        _one("refundToken", _gas(u[0], address(vault), abi.encodeCall(StackVault.refundToken, (token)), token));
        vm.prank(u[0]);
        (bool ok,) = address(vault).call{value: 1 ether}("");
        assertTrue(ok);
        _one("refundBnb", _gas(u[0], address(vault), abi.encodeCall(StackVault.refundBnb, ()), token));
    }

    function test_Gas_Vault_USDT() public {
        _vault(USDT);
    }

    function test_Gas_Vault_USDC() public {
        _vault(USDC);
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
