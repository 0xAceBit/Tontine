// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {V3Base} from "./helpers/V3Base.sol";
import {V3Handler} from "./helpers/V3Handler.sol";
import {console} from "forge-std/console.sol";

/// forge-config: default.invariant.runs = 64
/// forge-config: default.invariant.depth = 300
contract StackVaultInvariantTest is V3Base {
    V3Handler internal h;

    function setUp() public override {
        super.setUp();
        h = new V3Handler(vault, router, usdc, usdt, [alice, bob, carol]);
        targetContract(address(h));
        bytes4[] memory sels = new bytes4[](5);
        sels[0] = V3Handler.create.selector;
        sels[1] = V3Handler.stack.selector;
        sels[2] = V3Handler.withdraw.selector;
        sels[3] = V3Handler.wrongCaller.selector;
        sels[4] = V3Handler.moveRate.selector;
        targetSelector(FuzzSelector({addr: address(h), selectors: sels}));
    }

    /// Vault token balance == sum of plans' remaining, per token.
    function invariant_VaultBalanceEqualsSumOfRemaining() public view {
        assertEq(usdc.balanceOf(address(vault)), h.sumRemaining(address(usdc)), "usdc");
        assertEq(usdt.balanceOf(address(vault)), h.sumRemaining(address(usdt)), "usdt");
    }

    /// Router allowance from the vault is always zero between calls.
    function invariant_RouterAllowanceAlwaysZero() public view {
        assertEq(usdc.allowance(address(vault), address(router)), 0);
        assertEq(usdt.allowance(address(vault), address(router)), 0);
    }

    /// The vault never holds native currency.
    function invariant_VaultHoldsNoBnb() public view {
        assertEq(address(vault).balance, 0);
    }

    /// Conservation: deposited == still held + swapped + withdrawn.
    function invariant_Conservation() public view {
        assertEq(h.ghostDeposited(), h.sumRemainingAll() + h.ghostSwapped() + h.ghostWithdrawn());
    }

    function invariant_zzSummary() public view {
        console.log("plans", h.idsLength());
        console.log("successful stacks", h.ghostStacks());
        console.log("swapped", h.ghostSwapped());
        console.log("withdrawn", h.ghostWithdrawn());
    }

    /// Every plan id up to planCount exists; plan count matches creations.
    function invariant_PlanCountMatchesCreations() public view {
        assertEq(vault.planCount(), h.idsLength());
    }

    /// Router received exactly what the vault spent (all swapped tokens end at the router).
    function invariant_RouterReceivedWhatVaultSpent() public view {
        assertEq(usdc.balanceOf(address(router)) + usdt.balanceOf(address(router)), h.ghostSwapped());
    }
}

// forge-lint: disable-end(unsafe-typecast, block-timestamp)
