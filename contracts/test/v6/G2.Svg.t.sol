// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {G2Base} from "./helpers/G2Base.sol";
import {TontineGenesisII} from "../../TontineGenesisII.sol";
import {TontineGenesis} from "../../TontineGenesis.sol";
import {Base64} from "@openzeppelin/contracts/utils/Base64.sol";

/// Decoded SVG art: well-formed, inert, unique, pose mirror, Genesis I palette/density parity, forbidden words.
contract G2SvgTest is G2Base {
    string internal constant MIRROR = "<g transform='translate(400 0) scale(-1 1)'><path d='M157";
    string internal constant PLAIN = "<g><path d='M157";
    string internal constant TICK = "<path transform='rotate(";

    function _svgOfId(uint256 id) internal view returns (string memory) {
        return _s(_j(gen.previewURI(id)));
    }

    function _words() internal pure returns (string[8] memory w) {
        w = ["earn", "profit", "yield", "return", "invest", "passive", "binance", "bnb"];
    }

    function _assertNoWords(string memory text, string memory tag) internal pure {
        string memory low = vm.toLowercase(text);
        string[8] memory w = _words();
        for (uint256 i; i < w.length; ++i) {
            assertEq(_cnt(low, w[i]), 0, string.concat(tag, ": forbidden word ", w[i]));
        }
    }

    function _checkSvg(uint256 id) internal view {
        string memory svg = _svgOfId(id);
        assertTrue(_startsWith(svg, "<svg "), "starts with <svg");
        assertTrue(_endsWith(svg, "</svg>"), "ends with </svg>");
        assertEq(_cnt(svg, "<svg"), 1);
        assertEq(_cnt(svg, "</svg>"), 1);
        assertEq(_cnt(svg, "'") % 2, 0, "balanced single quotes");
        assertEq(_cnt(svg, '"'), 0, "no double quotes inside the svg");
        assertEq(_cnt(svg, "<"), _cnt(svg, ">"), "balanced angle brackets");
        assertEq(_cnt(svg, "<g"), _cnt(svg, "</g>"), "balanced groups");
        // exactly one "http": the xmlns namespace declaration
        assertEq(_cntCI(svg, "http"), 1, "one http");
        assertEq(_cnt(svg, "xmlns='http://www.w3.org/2000/svg'"), 1, "xmlns");
        string[10] memory banned = [
            "href", "xlink", "src=", "url(http", "@import", "<script", "<foreignobject", "javascript:", "onload",
            "onerror"
        ];
        for (uint256 i; i < banned.length; ++i) {
            assertEq(_cntCI(svg, banned[i]), 0, string.concat("svg contains: ", banned[i]));
        }
        // the only url() is the local gradient reference
        assertEq(_cntCI(svg, "url("), 1);
        assertEq(_cnt(svg, "url(#glow)"), 1);
        _assertNoWords(svg, "svg");
        // tick count matches the density attribute
        assertEq(_cnt(svg, TICK), 24 + 12 * uint256(gen.traits(id).density));
    }

    function _chunk(uint256 a, uint256 b) internal view {
        for (uint256 id = a; id <= b; ++id) _checkSvg(id);
    }

    function test_Svg_Ids001To025() public view {
        _chunk(1, 25);
    }

    function test_Svg_Ids026To050() public view {
        _chunk(26, 50);
    }

    function test_Svg_Ids051To075() public view {
        _chunk(51, 75);
    }

    function test_Svg_Ids076To100() public view {
        _chunk(76, 100);
    }

    function test_Svg_Ids101To125() public view {
        _chunk(101, 125);
    }

    function test_Svg_Ids126To150() public view {
        _chunk(126, 150);
    }

    function test_Svg_Ids151To175() public view {
        _chunk(151, 175);
    }

    function test_Svg_Ids176To200() public view {
        _chunk(176, 200);
    }

    // ---------- forbidden words in all JSON ----------

    function test_NoForbiddenWords_ContractUri() public view {
        string memory ctr = _j(gen.contractURI());
        assertTrue(_has(ctr, "BNB"), "BNB appears (inside the eligibility sentence)");
        _assertNoWords(_strip(ctr, SENTENCE), "contractURI");
    }

    function _previewWords(uint256 a, uint256 b) internal view {
        for (uint256 id = a; id <= b; ++id) {
            string memory json = _j(gen.previewURI(id));
            assertTrue(_has(json, "BNB"));
            _assertNoWords(_strip(json, SENTENCE), "previewURI json");
        }
    }

    function test_NoForbiddenWords_PreviewJson_Ids001To100() public view {
        _previewWords(1, 100);
    }

    function test_NoForbiddenWords_PreviewJson_Ids101To200() public view {
        _previewWords(101, 200);
    }

    /// Minted tokens carry the spec-mandated `Earned by` trait label; that exact label is removed before the scan
    /// (the rest of the JSON, including the trait VALUES "Circle member" / "Stack purchase", is still checked).
    function _tokenWords(uint256 a, uint256 b) internal {
        _fillAll();
        for (uint256 id = a; id <= b; ++id) {
            string memory json = _j(gen.tokenURI(id));
            assertEq(_cnt(json, '"trait_type":"Earned by"'), 1);
            _assertNoWords(_strip(_strip(json, SENTENCE), '"trait_type":"Earned by"'), "tokenURI json");
        }
    }

    function test_NoForbiddenWords_TokenUriJson_Minted_Ids001To050() public {
        _tokenWords(1, 50);
    }

    function test_NoForbiddenWords_TokenUriJson_Minted_Ids051To100() public {
        _tokenWords(51, 100);
    }

    function test_NoForbiddenWords_TokenUriJson_Minted_Ids101To150() public {
        _tokenWords(101, 150);
    }

    function test_NoForbiddenWords_TokenUriJson_Minted_Ids151To200() public {
        _tokenWords(151, 200);
    }

    function test_FastDecoder_MatchesReferenceDecoder_AndRoundTrips() public view {
        uint256[5] memory ids = [uint256(1), 2, 77, 106, 200];
        for (uint256 i; i < ids.length; ++i) {
            string memory uri = gen.previewURI(ids[i]);
            string memory ref = _json(uri); // slow, independent reference decoder from the Genesis I suite
            assertEq(_j(uri), ref);
            assertEq(Base64.encode(bytes(_j(uri))), _from(uri, bytes(JSON_PREFIX).length), "re-encodes to the same base64");
            string memory img = vm.parseJsonString(ref, ".image");
            assertEq(_s(ref), _svgOf(ref));
            assertEq(Base64.encode(bytes(_s(ref))), _from(img, bytes(SVG_PREFIX).length));
        }
    }

    // ---------- uniqueness ----------

    function test_AllPreviewUris_PairwiseDistinct() public view {
        bytes32[200] memory h;
        for (uint256 i; i < 200; ++i) {
            h[i] = keccak256(bytes(gen.previewURI(i + 1)));
            for (uint256 j; j < i; ++j) {
                assertTrue(h[i] != h[j], "duplicate previewURI");
            }
        }
    }

    function test_AllTraitTuples_PairwiseDistinct_AndMixedRadixInverse() public view {
        uint256[200] memory key;
        for (uint256 i; i < 200; ++i) {
            TontineGenesisII.Traits memory t = gen.traits(i + 1);
            key[i] = uint256(t.nodes) * 1000 + uint256(t.palette) * 100 + uint256(t.density) * 10 + t.pose;
            for (uint256 j; j < i; ++j) {
                assertTrue(key[i] != key[j], "duplicate (nodes,palette,density,pose)");
            }
            uint256 idx = uint256(t.nodes) - 6 + 7 * uint256(t.palette) + 35 * uint256(t.density) + 105 * uint256(t.pose);
            assertEq(idx, i, "inverse mapping");
        }
    }

    function test_AllSvgs_PairwiseDistinct() public view {
        bytes32[200] memory h;
        for (uint256 i; i < 200; ++i) {
            h[i] = keccak256(bytes(_svgOfId(i + 1)));
            for (uint256 j; j < i; ++j) {
                assertTrue(h[i] != h[j], "duplicate svg");
            }
        }
    }

    function test_AllPalettesDensitiesPosesAndNodeCounts_AreUsed() public view {
        bool[5] memory pal;
        bool[3] memory den;
        bool[2] memory pose;
        bool[13] memory nod;
        for (uint256 id = 1; id <= 200; ++id) {
            TontineGenesisII.Traits memory t = gen.traits(id);
            pal[t.palette] = true;
            den[t.density] = true;
            pose[t.pose] = true;
            nod[t.nodes] = true;
        }
        for (uint256 i; i < 5; ++i) assertTrue(pal[i]);
        for (uint256 i; i < 3; ++i) assertTrue(den[i]);
        assertTrue(pose[0]);
        assertTrue(pose[1]);
        for (uint256 i = 6; i <= 12; ++i) assertTrue(nod[i]);
        assertFalse(nod[5]);
    }

    // ---------- pose mirror ----------

    function test_Pose1_IsTheMirrorOfPose0_ForAllPairs() public view {
        for (uint256 id = 106; id <= 200; ++id) {
            uint256 twin = id - 105; // same nodes, palette and density, pose 0
            TontineGenesisII.Traits memory a = gen.traits(twin);
            TontineGenesisII.Traits memory b = gen.traits(id);
            assertEq(a.nodes, b.nodes);
            assertEq(a.palette, b.palette);
            assertEq(a.density, b.density);
            assertEq(a.pose, 0);
            assertEq(b.pose, 1);
            string memory s0 = _svgOfId(twin);
            string memory s1 = _svgOfId(id);
            assertEq(_cnt(s0, PLAIN), 1, "pose 0 plain group");
            assertEq(_cnt(s0, "scale(-1"), 0, "pose 0 has no mirror");
            assertEq(_cnt(s1, MIRROR), 1, "pose 1 mirrored group");
            assertEq(_cnt(s1, PLAIN), 0, "pose 1 has no plain group");
            // everything from the coin stack on is identical apart from the group opener
            string memory f0 = _tailFrom(s0, "<g fill='");
            string memory f1 = _tailFrom(s1, "<g fill='");
            assertTrue(_eq(f1, _replaceOnce(f0, PLAIN, MIRROR)), "pose 1 == mirror(pose 0)");
            // the outer ring (ticks) is identical too
            assertTrue(_eq(_between(s0, "<g stroke='#899395'", "</g>"), _between(s1, "<g stroke='#899395'", "</g>")));
        }
    }

    function test_MirrorTransformIsReflectionAboutTheStackAxis() public view {
        // x' = 400 - x, i.e. a reflection about x=200 where the coin stack (cx='200') sits unchanged
        string memory s = _svgOfId(106);
        assertEq(_cnt(s, "translate(400 0) scale(-1 1)"), 1);
        assertEq(_cnt(s, "cx='200' cy='236' rx='49'"), 1, "stack on the axis");
    }

    // ---------- parity with Genesis I ----------

    function test_PalettesAndDensities_SameMeaningAsGenesisI() public {
        TontineGenesis g1 = new TontineGenesis(address(agent), 0, 0);
        bool[3] memory densityChecked;
        for (uint256 id1 = 1; id1 <= 50; ++id1) {
            TontineGenesis.Traits memory t1 = g1.traits(id1);
            uint256 match2;
            for (uint256 id2 = 1; id2 <= 200; ++id2) {
                TontineGenesisII.Traits memory t2 = gen.traits(id2);
                if (t2.palette == t1.palette && t2.density == t1.density) {
                    match2 = id2;
                    break;
                }
            }
            assertGt(match2, 0, "Genesis II has a piece with this palette+density");
            string memory j1 = _j(g1.previewURI(id1));
            string memory j2 = _j(gen.previewURI(match2));
            assertEq(vm.parseJsonString(j1, ".attributes[2].value"), vm.parseJsonString(j2, ".attributes[2].value"), "palette name");
            assertEq(vm.parseJsonUint(j1, ".attributes[3].value"), vm.parseJsonUint(j2, ".attributes[3].value"), "density value");
            string memory s1 = _s(j1);
            string memory s2 = _s(j2);
            assertTrue(
                _eq(_between(s1, "<g fill='", "' stroke-width='2'>"), _between(s2, "<g fill='", "' stroke-width='2'>")),
                "palette colours"
            );
            assertEq(_cnt(s1, TICK), _cnt(s2, TICK), "tick count");
            assertEq(_cnt(s2, TICK), 24 + 12 * uint256(t1.density));
            assertTrue(
                _eq(_between(s1, "<g stroke='#899395'", "</g>"), _between(s2, "<g stroke='#899395'", "</g>")),
                "tick geometry"
            );
            densityChecked[t1.density] = true;
        }
        assertTrue(densityChecked[0] && densityChecked[1], "Genesis I uses densities 24 and 36");
        // density 2 (48 ticks) is new in Genesis II
        assertEq(_cnt(_svgOfId(71), TICK), 48);
        assertEq(gen.traits(71).density, 2);
    }

    function test_PaletteNamesAndColours_Table() public view {
        string[5] memory names = ["Teal and Gold", "Violet and Gold", "Ivory and Copper", "Emerald and Silver", "Rose and Gold"];
        string[5] memory cols = [
            "#238C87' stroke='#E8BE68",
            "#8062BC' stroke='#E8BE68",
            "#E8E0CD' stroke='#B97A56",
            "#268664' stroke='#C5CED4",
            "#BC6D86' stroke='#E8BE68"
        ];
        for (uint256 p; p < 5; ++p) {
            uint256 id = 1 + 7 * p; // idx = 7*p -> palette p, density 0, pose 0
            assertEq(gen.traits(id).palette, p);
            string memory json = _j(gen.previewURI(id));
            assertEq(vm.parseJsonString(json, ".attributes[2].value"), names[p]);
            assertTrue(_eq(_between(_s(json), "<g fill='", "' stroke-width='2'>"), cols[p]));
        }
    }
}

// forge-lint: disable-end(unsafe-typecast, block-timestamp)
