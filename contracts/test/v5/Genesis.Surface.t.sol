// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {console} from "forge-std/Test.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {IERC721Metadata} from "@openzeppelin/contracts/token/ERC721/extensions/IERC721Metadata.sol";
import {GenesisBase} from "./helpers/GenesisBase.sol";
import {TontineGenesis} from "../../TontineGenesis.sol";

/// ERC-165, absence of any admin surface / native-currency entry point, and gas figures.
contract GenesisSurfaceTest is GenesisBase {
    function test_Erc165_Interfaces() public view {
        assertTrue(gen.supportsInterface(type(IERC165).interfaceId));
        assertTrue(gen.supportsInterface(type(IERC721).interfaceId));
        assertTrue(gen.supportsInterface(type(IERC721Metadata).interfaceId));
        assertTrue(gen.supportsInterface(0x80ac58cd));
        assertTrue(gen.supportsInterface(0x5b5e139f));
        assertFalse(gen.supportsInterface(0xffffffff));
        assertFalse(gen.supportsInterface(0x2a55205a), "no ERC-2981 royalties");
        assertFalse(gen.supportsInterface(0x780e9d63), "no ERC-721Enumerable");
    }

    function _probes() internal pure returns (string[40] memory p) {
        p = [
            "owner()", "admin()", "pause()", "unpause()", "paused()", "rescue(address)", "rescueERC20(address,uint256)",
            "rescueETH()", "withdraw()", "withdraw(uint256)", "withdrawTo(address,uint256)", "sweep(address)",
            "setPrice(uint256)", "price()", "mintPrice()", "setBaseURI(string)", "baseURI()", "setAgentId(address)",
            "setStartTime(uint64)", "setEndTime(uint64)", "setMaxSupply(uint256)", "upgradeTo(address)",
            "upgradeToAndCall(address,bytes)", "implementation()", "initialize(address)", "royaltyInfo(uint256,uint256)",
            "setDefaultRoyalty(address,uint96)", "transferOwnership(address)", "renounceOwnership()",
            "grantRole(bytes32,address)", "hasRole(bytes32,address)", "burn(uint256)", "mint(address)", "mint(uint256)",
            "mintTo(address)", "adminMint(address,uint256)", "ownerMint(address)", "setMerkleRoot(bytes32)",
            "selfdestruct()", "multicall(bytes[])"
        ];
    }

    function _probe(string memory sig, uint256 value) internal returns (bool ok) {
        bytes memory data = abi.encodePacked(bytes4(keccak256(bytes(sig))), new bytes(96));
        (ok,) = address(gen).call{value: value}(data);
    }

    function test_NoAdminSurface_SelectorProbes() public {
        vm.deal(address(this), 10 ether);
        // positive control: the probe method does reach a real function
        assertTrue(_probe("totalMinted()", 0));
        string[40] memory p = _probes();
        for (uint256 i; i < p.length; ++i) {
            assertFalse(_probe(p[i], 0), string.concat("unexpected function: ", p[i]));
            assertFalse(_probe(p[i], 1), string.concat("unexpected payable function: ", p[i]));
        }
        assertEq(address(gen).balance, 0);
    }

    function test_NoNativeCurrencyEntryPoint() public {
        vm.deal(address(this), 10 ether);
        (bool ok,) = address(gen).call{value: 1 ether}("");
        assertFalse(ok, "plain send rejected");
        (ok,) = address(gen).call("");
        assertFalse(ok, "empty call rejected: no receive/fallback");
        (ok,) = address(gen).call{value: 1}(hex"deadbeef");
        assertFalse(ok, "unknown selector with value rejected");
        (ok,) = address(gen).call(hex"deadbeef");
        assertFalse(ok, "unknown selector rejected: no fallback");
        (ok,) = address(gen).call{value: 1}(abi.encodeCall(TontineGenesis.canMint, (address(this))));
        assertFalse(ok, "view function with value rejected");
        (ok,) = address(gen).call{value: 1}(abi.encodeCall(gen.setApprovalForAll, (address(1), true)));
        assertFalse(ok, "ERC721 function with value rejected");
        assertEq(address(gen).balance, 0);
        assertEq(address(this).balance, 10 ether);
    }

    function test_ForcedNativeCurrency_DoesNotBreakAnything() public {
        vm.deal(address(gen), 5 ether); // simulate selfdestruct-style forced funds
        address a = _w("alice");
        _holder(a);
        assertEq(_mintAs(a), 1);
        assertEq(gen.previewURI(1), gen.tokenURI(1));
    }

    // ---------- gas ----------

    function test_Gas_Mint() public {
        address first = _wi(1);
        address second = _wi(2);
        address last = _wi(50);
        _holder(first);
        _holder(second);
        _holder(last);
        _mintN(0);
        uint256 g = gasleft();
        vm.prank(first);
        gen.mint();
        console.log("gas mint (1st piece, cold):", g - gasleft());
        g = gasleft();
        vm.prank(second);
        gen.mint();
        console.log("gas mint (2nd piece):", g - gasleft());
    }

    function test_Gas_MintLastPiece() public {
        for (uint256 i = 1; i <= 49; ++i) {
            address w = _wi(i);
            _holder(w);
            _mintAs(w);
        }
        address w50 = _wi(50);
        _holder(w50);
        uint256 g = gasleft();
        vm.prank(w50);
        gen.mint();
        console.log("gas mint (50th piece):", g - gasleft());
    }

    function test_Gas_TokenUriAndPreviewUri() public {
        _mintN(50);
        uint256 maxGas;
        uint256 maxId;
        uint256 g;
        for (uint256 id = 1; id <= 50; ++id) {
            g = gasleft();
            gen.previewURI(id);
            uint256 used = g - gasleft();
            if (used > maxGas) {
                maxGas = used;
                maxId = id;
            }
        }
        console.log("gas previewURI max over 1..50:", maxGas);
        console.log("  at id:", maxId);
        g = gasleft();
        gen.previewURI(1);
        console.log("gas previewURI(1) [24 ticks, 6 nodes, founding]:", g - gasleft());
        g = gasleft();
        gen.previewURI(50);
        console.log("gas previewURI(50) [36 ticks, max id]:", g - gasleft());
        g = gasleft();
        gen.tokenURI(1);
        console.log("gas tokenURI(1):", g - gasleft());
        g = gasleft();
        gen.tokenURI(50);
        console.log("gas tokenURI(50):", g - gasleft());
        g = gasleft();
        gen.contractURI();
        console.log("gas contractURI:", g - gasleft());
        g = gasleft();
        gen.canMint(_w("x"));
        console.log("gas canMint:", g - gasleft());
    }
}
