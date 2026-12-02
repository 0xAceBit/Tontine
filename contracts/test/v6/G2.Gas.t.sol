// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {console} from "forge-std/console.sol";
import {G2Base} from "./helpers/G2Base.sol";
import {Circle} from "../../Circle.sol";

/// Gas of the user-facing calls (real dependencies). Hard ceilings are generous; the numbers are logged.
contract G2GasTest is G2Base {
    function test_Gas_MintWithCircle() public {
        Circle c = _mk(12);
        _join(c, 1);
        vm.prank(u[1]);
        uint256 g0 = gasleft();
        gen.mintWithCircle(address(c));
        uint256 used = g0 - gasleft();
        console.log("gas mintWithCircle (first mint):", used);
        assertLt(used, 200_000);
        _join(c, 2);
        vm.prank(u[2]);
        g0 = gasleft();
        gen.mintWithCircle(address(c));
        used = g0 - gasleft();
        console.log("gas mintWithCircle (second mint):", used);
        assertLt(used, 200_000);
    }

    function test_Gas_MintWithPlan() public {
        address w = _wallet("planner");
        uint256 id = _stackedPlan(w);
        vm.prank(w);
        uint256 g0 = gasleft();
        gen.mintWithPlan(id);
        uint256 used = g0 - gasleft();
        console.log("gas mintWithPlan:", used);
        assertLt(used, 200_000);
    }

    function test_Gas_TokenUri_PreviewUri_ContractUri() public {
        Circle c = _mk(12);
        for (uint256 i = 1; i <= 3; ++i) {
            _join(c, i);
            _mintC(u[i], address(c));
        }
        uint256 g0 = gasleft();
        gen.tokenURI(1); // idx 0: nodes 6, density 0 (smallest)
        uint256 used = g0 - gasleft();
        console.log("gas tokenURI(1) (6 nodes, 24 ticks):", used);
        assertLt(used, 15_000_000);
        // largest art: 12 nodes, 48 ticks -> idx with nodes 12 (idx%7==6) and density 2 (idx/35%3==2): idx 76 => id 77
        g0 = gasleft();
        gen.previewURI(77);
        used = g0 - gasleft();
        console.log("gas previewURI(77) (12 nodes, 48 ticks):", used);
        assertEq(gen.traits(77).nodes, 12);
        assertEq(gen.traits(77).density, 2);
        assertLt(used, 15_000_000);
        g0 = gasleft();
        gen.contractURI();
        used = g0 - gasleft();
        console.log("gas contractURI:", used);
        assertLt(used, 1_000_000);
        g0 = gasleft();
        gen.checkCircleProof(u[1], address(c));
        console.log("gas checkCircleProof:", g0 - gasleft());
        g0 = gasleft();
        gen.canMintBase(u[1]);
        console.log("gas canMintBase:", g0 - gasleft());
    }
}

// forge-lint: disable-end(unsafe-typecast, block-timestamp)
