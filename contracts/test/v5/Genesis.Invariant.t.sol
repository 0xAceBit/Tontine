// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {GenesisBase} from "./helpers/GenesisBase.sol";
import {GenesisHandler} from "./helpers/GenesisHandler.sol";

/// Light invariant campaign: 32 runs x depth 100 over an 80-wallet pool (50 pieces => the cap is reachable).
contract GenesisInvariantTest is GenesisBase {
    GenesisHandler internal handler;

    function setUp() public override {
        super.setUp();
        handler = new GenesisHandler(gen, agent);
        targetContract(address(handler));
        bytes4[] memory sel = new bytes4[](4);
        sel[0] = GenesisHandler.mintAs.selector;
        sel[1] = GenesisHandler.mintAsHolder.selector;
        sel[2] = GenesisHandler.giveAgentId.selector;
        sel[3] = GenesisHandler.transferPiece.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: sel}));
    }

    /// forge-config: default.invariant.runs = 32
    /// forge-config: default.invariant.depth = 100
    function invariant_TotalMintedEqualsNumberOfMintedIds() public view {
        uint256 n = handler.mintersLength();
        assertEq(gen.totalMinted(), n, "totalMinted == successful mints");
        assertEq(gen.totalMinted(), handler.okMints());
        for (uint256 id = 1; id <= n; ++id) {
            assertTrue(gen.ownerOf(id) != address(0));
        }
    }

    /// forge-config: default.invariant.runs = 32
    /// forge-config: default.invariant.depth = 100
    function invariant_TotalMintedEqualsSumOfBalances() public view {
        uint256 sum;
        for (uint256 i; i < handler.POOL(); ++i) {
            sum += gen.balanceOf(handler.actor(i));
        }
        assertEq(sum, gen.totalMinted());
    }

    /// forge-config: default.invariant.runs = 32
    /// forge-config: default.invariant.depth = 100
    function invariant_NeverAboveCap() public view {
        assertLe(gen.totalMinted(), 50);
    }

    /// forge-config: default.invariant.runs = 32
    /// forge-config: default.invariant.depth = 100
    function invariant_MintedIdUnique_AndWithinRange() public view {
        uint256 n = handler.mintersLength();
        uint256 seen;
        uint256 count;
        for (uint256 i; i < n; ++i) {
            uint256 id = gen.mintedId(handler.minters(i));
            assertGe(id, 1);
            assertLe(id, gen.totalMinted());
            assertLe(id, 50);
            assertEq((seen >> id) & 1, 0, "duplicate mintedId");
            seen |= uint256(1) << id;
            ++count;
        }
        assertEq(count, gen.totalMinted());
        // wallets outside the minters list never gained a record
        for (uint256 i; i < handler.POOL(); ++i) {
            address w = handler.actor(i);
            if (gen.mintedId(w) != 0) assertTrue(gen.hasMinted(w));
        }
    }
}
