// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {Base64} from "@openzeppelin/contracts/utils/Base64.sol";
import {GenesisBase} from "./helpers/GenesisBase.sol";
import {TontineGenesis} from "../../TontineGenesis.sol";

contract GenesisMetadataTest is GenesisBase {
    function _paletteName(uint8 p) internal pure returns (string memory) {
        if (p == 0) return "Teal and Gold";
        if (p == 1) return "Violet and Gold";
        if (p == 2) return "Ivory and Copper";
        if (p == 3) return "Emerald and Silver";
        return "Rose and Gold";
    }

    function _forbiddenWords() internal pure returns (string[8] memory w) {
        w = ["earn", "profit", "yield", "return", "invest", "passive", "binance", "bnb"];
    }

    function _assertNoForbidden(string memory text) internal pure {
        string memory low = _lower(text);
        string[8] memory words = _forbiddenWords();
        for (uint256 i; i < words.length; ++i) {
            assertFalse(_contains(low, words[i]), string.concat("forbidden word present: ", words[i]));
        }
    }

    // ---------- tokenURI / previewURI ----------

    function test_TokenURI_Unminted_Reverts() public {
        uint256[3] memory ids = [uint256(1), 0, 51];
        for (uint256 i; i < 3; ++i) {
            vm.expectRevert(abi.encodeWithSignature("ERC721NonexistentToken(uint256)", ids[i]));
            gen.tokenURI(ids[i]);
        }
        address a = _w("alice");
        _holder(a);
        _mintAs(a);
        vm.expectRevert(abi.encodeWithSignature("ERC721NonexistentToken(uint256)", 2));
        gen.tokenURI(2);
    }

    function test_PreviewURI_Works_For1To50() public view {
        for (uint256 id = 1; id <= 50; ++id) {
            string memory u = gen.previewURI(id);
            assertTrue(_startsWith(u, JSON_PREFIX));
            assertGt(bytes(u).length, bytes(JSON_PREFIX).length);
        }
    }

    function test_PreviewURI_InvalidIds_Revert() public {
        uint256[4] memory bad = [uint256(0), 51, 1000, type(uint256).max];
        for (uint256 i; i < 4; ++i) {
            vm.expectRevert(TontineGenesis.InvalidToken.selector);
            gen.previewURI(bad[i]);
            vm.expectRevert(TontineGenesis.InvalidToken.selector);
            gen.traits(bad[i]);
        }
    }

    function test_TokenURI_EqualsPreview_ForMintedIds() public {
        _mintN(50);
        for (uint256 id = 1; id <= 50; ++id) {
            assertEq(gen.tokenURI(id), gen.previewURI(id));
        }
    }

    function test_TokenURI_UnchangedByTransfer() public {
        address a = _w("alice");
        _holder(a);
        _mintAs(a);
        string memory before_ = gen.tokenURI(1);
        vm.prank(a);
        gen.transferFrom(a, _w("bob"), 1);
        assertEq(gen.tokenURI(1), before_);
        assertEq(before_, gen.previewURI(1));
    }

    function test_Decoder_RoundTripsOzEncoding() public view {
        string memory u = gen.previewURI(37);
        string memory b64 = _from(u, bytes(JSON_PREFIX).length);
        assertEq(Base64.encode(_b64decode(b64)), b64, "decoder inverse of OZ Base64.encode");
    }

    // ---------- JSON content ----------

    function _checkEdition(uint256 id) internal view {
        string memory json = _json(gen.previewURI(id));
        TontineGenesis.Traits memory t = gen.traits(id);
        assertEq(vm.parseJsonString(json, ".name"), string.concat("Tontine Genesis #", vm.toString(id)));
        _assertNoForbidden(vm.parseJsonString(json, ".description"));
        assertTrue(_startsWith(vm.parseJsonString(json, ".image"), SVG_PREFIX), "image is an svg data uri");

        assertEq(vm.parseJsonString(json, ".attributes[0].trait_type"), "Tier");
        assertEq(vm.parseJsonString(json, ".attributes[0].value"), id <= 25 ? "Founding" : "Early");
        assertEq(vm.parseJsonString(json, ".attributes[1].trait_type"), "Nodes");
        assertEq(vm.parseJsonUint(json, ".attributes[1].value"), t.nodes);
        assertEq(vm.parseJsonString(json, ".attributes[2].trait_type"), "Palette");
        assertEq(vm.parseJsonString(json, ".attributes[2].value"), _paletteName(t.palette));
        assertEq(vm.parseJsonString(json, ".attributes[3].trait_type"), "Density");
        assertEq(vm.parseJsonUint(json, ".attributes[3].value"), 24 + 12 * uint256(t.density));
        assertEq(vm.parseJsonString(json, ".attributes[4].trait_type"), "Edition");
        assertEq(vm.parseJsonString(json, ".attributes[4].value"), string.concat(vm.toString(id), " of 50"));
    }

    function test_Json_NameDescriptionImageAttributes_Ids1to25() public view {
        for (uint256 id = 1; id <= 25; ++id) _checkEdition(id);
    }

    function test_Json_NameDescriptionImageAttributes_Ids26to50() public view {
        for (uint256 id = 26; id <= 50; ++id) _checkEdition(id);
    }

    function test_Json_Description_NoForbiddenWords_AndNotEmpty() public view {
        string memory d = vm.parseJsonString(_json(gen.previewURI(1)), ".description");
        assertGt(bytes(d).length, 20);
        _assertNoForbidden(d);
    }

    function test_ContractURI_NameAndDescription() public view {
        string memory json = _json(gen.contractURI());
        assertEq(vm.parseJsonString(json, ".name"), "Tontine Genesis");
        string memory d = vm.parseJsonString(json, ".description");
        assertGt(bytes(d).length, 20);
        _assertNoForbidden(d);
        assertEq(d, vm.parseJsonString(_json(gen.previewURI(1)), ".description"), "same description everywhere");
    }

    // ---------- SVG content ----------

    function _checkSvgShape(uint256 id) internal view {
        string memory svg = _svgOf(_json(gen.previewURI(id)));
        assertTrue(_startsWith(svg, "<svg"), "starts with <svg");
        assertTrue(_endsWith(svg, "</svg>"), "ends with </svg>");
        assertEq(_countChar(svg, "'") % 2, 0, "balanced single quotes");
        assertEq(_countChar(svg, '"') % 2, 0, "balanced double quotes");
        assertEq(_count(svg, "<svg"), 1);
        assertEq(_count(svg, "</svg>"), 1);
        assertEq(_countChar(svg, "<"), _countChar(svg, ">"), "balanced angle brackets");
        assertEq(_countCI(svg, "<script"), 0, "no <script");
        assertEq(_countCI(svg, "href"), 0, "no href");
        assertEq(_countCI(svg, "javascript"), 0, "no javascript");
    }

    /// Property: the art makes NO EXTERNAL REFERENCE.
    /// A strict "no 'http' substring" check is the wrong property: the SVG namespace declaration
    /// xmlns='http://www.w3.org/2000/svg' is REQUIRED for the SVG to render as a standalone data-URI image,
    /// and it is an XML namespace identifier, not a fetchable resource. So we assert instead:
    ///  (a) the ONLY occurrence of "http" (any case) in the decoded SVG is exactly that one xmlns declaration;
    ///  (b) none of the constructs that can load or run external/active content are present.
    function _svgNoExternalRef(uint256 id) internal view {
        string memory svg = _svgOf(_json(gen.previewURI(id)));
        // (a) exactly one 'http', and it is the xmlns declaration
        assertEq(_countCI(svg, "http"), 1, "exactly one 'http' occurrence in the svg");
        assertEq(_count(svg, "xmlns='http://www.w3.org/2000/svg'"), 1, "that one is the xmlns declaration");
        // (b) no external-reference / active-content constructs (case-insensitive)
        string[10] memory banned = [
            "href", "xlink", "src=", "url(http", "@import", "<script", "<foreignobject", "javascript:", "onload",
            "onerror"
        ];
        for (uint256 i; i < banned.length; ++i) {
            assertEq(_countCI(svg, banned[i]), 0, string.concat("svg contains banned construct: ", banned[i]));
        }
    }

    function _svgOnlyXmlnsHttp(uint256 id) internal view {
        string memory svg = _svgOf(_json(gen.previewURI(id)));
        assertEq(_count(svg, "http"), 1);
        assertEq(_count(svg, "xmlns='http://www.w3.org/2000/svg'"), 1);
    }

    function test_Svg_WellFormedAndInert_Ids1to25() public view {
        for (uint256 id = 1; id <= 25; ++id) _checkSvgShape(id);
    }

    /// No external reference: the only 'http' is the xmlns declaration and no banned construct is present.
    function test_Svg_NoExternalReference_Ids1to25() public view {
        for (uint256 id = 1; id <= 25; ++id) _svgNoExternalRef(id);
    }

    /// Companion: the only 'http' is the single xmlns namespace declaration (not a fetchable reference).
    function test_Svg_HttpOnlyAsXmlnsNamespace_Ids1to25() public view {
        for (uint256 id = 1; id <= 25; ++id) _svgOnlyXmlnsHttp(id);
    }

    function test_Svg_WellFormedAndInert_Ids26to50() public view {
        for (uint256 id = 26; id <= 50; ++id) _checkSvgShape(id);
    }

    /// No external reference: the only 'http' is the xmlns declaration and no banned construct is present.
    function test_Svg_NoExternalReference_Ids26to50() public view {
        for (uint256 id = 26; id <= 50; ++id) _svgNoExternalRef(id);
    }

    /// Companion: the only 'http' is the single xmlns namespace declaration (not a fetchable reference).
    function test_Svg_HttpOnlyAsXmlnsNamespace_Ids26to50() public view {
        for (uint256 id = 26; id <= 50; ++id) _svgOnlyXmlnsHttp(id);
    }

    function test_Svg_FoundingHasExtraRing_EarlyDoesNot() public view {
        string memory f = _svgOf(_json(gen.previewURI(1)));
        string memory e = _svgOf(_json(gen.previewURI(26)));
        assertTrue(_contains(f, "r='185'"));
        assertFalse(_contains(e, "r='185'"));
        // tier boundary: 25 is the last Founding piece, 26 the first Early one
        assertTrue(_contains(_svgOf(_json(gen.previewURI(25))), "r='185'"));
        assertTrue(gen.traits(25).founding);
        assertFalse(gen.traits(26).founding);
        assertFalse(_contains(_svgOf(_json(gen.previewURI(50))), "r='185'"));
    }

    // ---------- traits / uniqueness ----------

    function test_Traits_Ranges() public view {
        for (uint256 id = 1; id <= 50; ++id) {
            TontineGenesis.Traits memory t = gen.traits(id);
            assertGe(t.nodes, 6);
            assertLe(t.nodes, 12);
            assertLe(t.density, 1, "idx 0..49 -> density is 0 or 1 only");
            assertEq(t.density, id <= 35 ? 0 : 1, "density = (id-1)/35");
            assertLe(t.palette, 4);
            assertLt(t.highlight, t.nodes);
            assertEq(t.founding, id <= 25);
        }
    }

    function test_AllPreviewURIs_PairwiseDistinct() public view {
        bytes32[50] memory h;
        for (uint256 i; i < 50; ++i) {
            h[i] = keccak256(bytes(gen.previewURI(i + 1)));
            for (uint256 j; j < i; ++j) {
                assertTrue(h[i] != h[j], "duplicate previewURI");
            }
        }
    }

    function test_AllTraitTuples_PairwiseDistinct() public view {
        uint256[50] memory key;
        for (uint256 i; i < 50; ++i) {
            TontineGenesis.Traits memory t = gen.traits(i + 1);
            key[i] = uint256(t.nodes) * 100 + uint256(t.palette) * 10 + t.density;
            for (uint256 j; j < i; ++j) {
                assertTrue(key[i] != key[j], "duplicate (nodes,palette,density)");
            }
        }
    }

    function test_AllPalettesAndDensitiesAndNodeCounts_AreUsed() public view {
        bool[5] memory pal;
        bool[3] memory den;
        bool[13] memory nod;
        for (uint256 id = 1; id <= 50; ++id) {
            TontineGenesis.Traits memory t = gen.traits(id);
            pal[t.palette] = true;
            den[t.density] = true;
            nod[t.nodes] = true;
        }
        for (uint256 i; i < 5; ++i) assertTrue(pal[i]);
        assertTrue(den[0]);
        assertTrue(den[1]);
        assertFalse(den[2], "density index 2 (48 ticks) is unused with 50 editions");
        for (uint256 i = 6; i <= 12; ++i) assertTrue(nod[i]);
    }

    function test_Metadata_DoesNotDependOnChainState() public {
        string memory a = gen.previewURI(42);
        // (42 is within 1..50)
        string memory c = gen.contractURI();
        vm.warp(block.timestamp + 365 days);
        vm.roll(block.number + 1_000_000);
        vm.prevrandao(bytes32(uint256(123)));
        _mintN(10);
        assertEq(gen.previewURI(42), a);
        assertEq(gen.contractURI(), c);
    }
}
