// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {console} from "forge-std/console.sol";
import {V3Base} from "./helpers/V3Base.sol";
import {V3CreditHandler} from "./helpers/V3CreditHandler.sol";
import {MockStable} from "../../mocks/MockStable.sol";

/// forge-config: default.invariant.runs = 64
/// forge-config: default.invariant.depth = 300
contract StackVaultCreditInvariantTest is V3Base {
    V3CreditHandler internal h;
    address[3] internal actors;

    function setUp() public override {
        super.setUp();
        actors = [alice, bob, carol];
        h = new V3CreditHandler(vault, router, usdc, usdt, actors);
        targetContract(address(h));
        bytes4[] memory sels = new bytes4[](11);
        sels[0] = V3CreditHandler.create.selector;
        sels[1] = V3CreditHandler.stack.selector;
        sels[2] = V3CreditHandler.withdraw.selector;
        sels[3] = V3CreditHandler.moveRate.selector;
        sels[4] = V3CreditHandler.sendBnb.selector;
        sels[5] = V3CreditHandler.refundBnb.selector;
        sels[6] = V3CreditHandler.depositToken.selector;
        sels[7] = V3CreditHandler.refundToken.selector;
        sels[8] = V3CreditHandler.donateToken.selector;
        sels[9] = V3CreditHandler.forceBnb.selector;
        sels[10] = V3CreditHandler.strangerRefund.selector;
        targetSelector(FuzzSelector({addr: address(h), selectors: sels}));
    }

    function _solvent(MockStable tok) internal view {
        uint256 owed = h.sumRemaining(address(tok)) + h.sumTokenCredit(address(tok));
        uint256 bal = tok.balanceOf(address(vault));
        assertGe(bal, owed, "token insolvent");
        assertEq(bal, owed + h.ghostDonated(address(tok)), "surplus is exactly the donations");
    }

    /// For each allowed token: vault balance >= sum of plan remaining + sum of token credits.
    function invariant_TokenSolvency() public view {
        _solvent(usdc);
        _solvent(usdt);
    }

    /// Vault BNB balance >= sum of BNB credits; any excess is exactly the forced BNB.
    function invariant_BnbSolvency() public view {
        uint256 owed = h.sumBnbCredit();
        assertGe(address(vault).balance, owed, "bnb insolvent");
        assertEq(address(vault).balance, owed + h.ghostForcedBnb(), "bnb surplus is exactly the forced BNB");
    }

    /// Nobody ever received more than they credited; credit == in - out.
    function invariant_NobodyReceivesMoreThanCredited() public view {
        address[2] memory toks = [address(usdc), address(usdt)];
        for (uint256 i; i < 3; ++i) {
            address a = actors[i];
            assertLe(h.bnbOut(a), h.bnbIn(a), "bnb out > in");
            assertEq(vault.bnbCredit(a), h.bnbIn(a) - h.bnbOut(a), "bnb credit drift");
            for (uint256 j; j < 2; ++j) {
                assertLe(h.tokOut(a, toks[j]), h.tokIn(a, toks[j]), "token out > in");
                assertEq(vault.tokenCredit(a, toks[j]), h.tokIn(a, toks[j]) - h.tokOut(a, toks[j]), "token credit drift");
            }
        }
    }

    function invariant_RouterAllowanceAlwaysZero() public view {
        assertEq(usdc.allowance(address(vault), address(router)), 0);
        assertEq(usdt.allowance(address(vault), address(router)), 0);
    }

    /// Plan conservation is unaffected by credits and surplus.
    function invariant_PlanConservation() public view {
        assertEq(h.ghostDeposited(), h.sumRemainingAll() + h.ghostSwapped() + h.ghostWithdrawn());
        assertEq(vault.planCount(), h.idsLength());
    }

    function invariant_zzSummary() public view {
        console.log("plans", h.idsLength());
        console.log("stacks", h.ghostStacks());
        console.log("bnb sends / refunds", h.nBnbSends(), h.nBnbRefunds());
        console.log("deposits / token refunds", h.nDeposits(), h.nTokenRefunds());
        console.log("refund rejected (no credit)", h.nRefundRejected());
    }
}

// forge-lint: disable-end(unsafe-typecast, block-timestamp)
