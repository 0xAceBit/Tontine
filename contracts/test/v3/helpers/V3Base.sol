// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {StackVault} from "../../../StackVault.sol";
import {MockRouter} from "../../../mocks/MockRouter.sol";
import {MockStable} from "../../../mocks/MockStable.sol";

/// Shared fixture: MockRouter at a fixed rate, two 18-dec mock stables, a sentinel WBNB with code.
abstract contract V3Base is Test {
    uint256 internal constant RATE = 2e15; // native wei per 1e18 token units
    uint256 internal constant FUNDS = 1e30;
    uint256 internal constant T0 = 1_700_000_000;

    MockStable internal usdc;
    MockStable internal usdt;
    MockStable internal wbnb; // only needs code; sentinel for router.WETH()
    MockRouter internal router;
    StackVault internal vault;

    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");
    address internal carol = makeAddr("carol");
    address internal mallory = makeAddr("mallory");

    function setUp() public virtual {
        vm.warp(T0);
        usdc = new MockStable();
        usdt = new MockStable();
        wbnb = new MockStable();
        router = new MockRouter(address(wbnb), RATE);
        vm.deal(address(router), FUNDS);
        vault = new StackVault(address(router), address(wbnb), address(usdc), address(usdt));
        address[4] memory who = [alice, bob, carol, mallory];
        for (uint256 i; i < who.length; ++i) {
            usdc.mint(who[i], FUNDS);
            usdt.mint(who[i], FUNDS);
        }
    }

    /// Approves exactly `total` and creates a plan as `who`.
    function _create(address who, address token, uint256 total, uint256 per, uint32 interval, uint16 bps)
        internal
        returns (uint256 id)
    {
        vm.startPrank(who);
        IERC20(token).approve(address(vault), total);
        id = vault.createPlan(token, total, per, interval, bps);
        vm.stopPrank();
    }

    function _stack(address who, uint256 id) internal {
        vm.prank(who);
        vault.stack(id, 0, 0, block.timestamp + 1 hours);
    }

    function _path(address token) internal view returns (address[] memory p) {
        p = new address[](2);
        p[0] = token;
        p[1] = address(wbnb);
    }

    /// Core cleanliness properties that must hold between any two calls.
    function _assertClean() internal view {
        assertEq(address(vault).balance, 0, "vault holds BNB");
        assertEq(usdc.allowance(address(vault), address(router)), 0, "usdc allowance");
        assertEq(usdt.allowance(address(vault), address(router)), 0, "usdt allowance");
    }
}

// forge-lint: disable-end(unsafe-typecast, block-timestamp)
