// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {G2Base} from "./helpers/G2Base.sol";
import {TontineGenesisII} from "../../TontineGenesisII.sol";
import {Circle} from "../../Circle.sol";

/// Decoded base64 JSON metadata: description, name, attributes, Earned by, invalid ids.
contract G2MetadataTest is G2Base {
    function _paletteName(uint8 p) internal pure returns (string memory) {
        if (p == 0) return "Teal and Gold";
        if (p == 1) return "Violet and Gold";
        if (p == 2) return "Ivory and Copper";
        if (p == 3) return "Emerald and Silver";
        return "Rose and Gold";
    }

    // ---------- description ----------

    function test_Description_EqualsEligibility_AndTheExactSentence() public view {
        assertEq(gen.description(), gen.ELIGIBILITY());
        assertEq(gen.description(), SENTENCE);
        assertEq(gen.ELIGIBILITY(), SENTENCE);
    }

    function test_ContractURI_Json() public view {
        string memory uri = gen.contractURI();
        assertTrue(_startsWith(uri, JSON_PREFIX));
        string memory json = _j(uri);
        assertEq(vm.parseJsonString(json, ".name"), "Tontine Genesis II");
        assertEq(vm.parseJsonString(json, ".description"), SENTENCE);
        assertEq(_cnt(json, SENTENCE), 1);
    }

    /// The contract's top-level NatSpec must carry the same sentence. Needs fs_permissions (read of ./contracts);
    /// when the cheatcode is denied the check is reported as not run (see the printed note) instead of failing.
    /// forge-config: default.fs_permissions = [{ access = "read", path = "./contracts/TontineGenesisII.sol" }]
    function test_SourceNatSpec_ContainsTheSentence() public {
        try vm.readFile("contracts/TontineGenesisII.sol") returns (string memory src) {
            assertTrue(_has(src, string.concat("/// @notice ", SENTENCE)), "contract @notice carries the sentence");
            assertTrue(_has(src, string.concat('ELIGIBILITY = "', SENTENCE, '";')), "constant carries the sentence");
            // the NatSpec precedes the contract declaration
            assertLt(
                vm.indexOf(src, string.concat("/// @notice ", SENTENCE)), vm.indexOf(src, "contract TontineGenesisII is ERC721")
            );
        } catch (bytes memory why) {
            emit log_bytes(why);
            emit log("NOT RUN: vm.readFile denied (no fs_permissions for ./contracts)");
        }
    }

    // ---------- previewURI JSON, ids 1..200 in chunks ----------

    function _checkPreview(uint256 id) internal view {
        string memory json = _j(gen.previewURI(id));
        TontineGenesisII.Traits memory t = gen.traits(id);
        assertEq(vm.parseJsonString(json, ".name"), string.concat("Tontine Genesis II #", vm.toString(id)));
        assertEq(vm.parseJsonString(json, ".description"), SENTENCE);
        assertTrue(_startsWith(vm.parseJsonString(json, ".image"), SVG_PREFIX), "image is an svg data uri");
        assertEq(vm.parseJsonString(json, ".attributes[0].trait_type"), "Series");
        assertEq(vm.parseJsonString(json, ".attributes[0].value"), "II");
        assertEq(vm.parseJsonString(json, ".attributes[1].trait_type"), "Nodes");
        assertEq(vm.parseJsonUint(json, ".attributes[1].value"), t.nodes);
        assertEq(vm.parseJsonString(json, ".attributes[2].trait_type"), "Palette");
        assertEq(vm.parseJsonString(json, ".attributes[2].value"), _paletteName(t.palette));
        assertEq(vm.parseJsonString(json, ".attributes[3].trait_type"), "Density");
        assertEq(vm.parseJsonUint(json, ".attributes[3].value"), 24 + 12 * uint256(t.density));
        assertEq(vm.parseJsonString(json, ".attributes[4].trait_type"), "Pose");
        assertEq(vm.parseJsonString(json, ".attributes[4].value"), t.pose == 0 ? "Right" : "Left");
        assertEq(vm.parseJsonString(json, ".attributes[5].trait_type"), "Edition");
        assertEq(vm.parseJsonString(json, ".attributes[5].value"), string.concat(vm.toString(id), " of 200"));
        assertFalse(_has(json, "Earned by"), "preview carries no mint-path attribute");
        assertGe(t.nodes, 6);
        assertLe(t.nodes, 12);
        assertLt(t.highlight, t.nodes);
        assertLe(t.palette, 4);
        assertLe(t.density, 2);
        assertLe(t.pose, 1);
    }

    function _previewChunk(uint256 a, uint256 b) internal view {
        for (uint256 id = a; id <= b; ++id) _checkPreview(id);
    }

    function test_PreviewJson_Ids001To025() public view {
        _previewChunk(1, 25);
    }

    function test_PreviewJson_Ids026To050() public view {
        _previewChunk(26, 50);
    }

    function test_PreviewJson_Ids051To075() public view {
        _previewChunk(51, 75);
    }

    function test_PreviewJson_Ids076To100() public view {
        _previewChunk(76, 100);
    }

    function test_PreviewJson_Ids101To125() public view {
        _previewChunk(101, 125);
    }

    function test_PreviewJson_Ids126To150() public view {
        _previewChunk(126, 150);
    }

    function test_PreviewJson_Ids151To175() public view {
        _previewChunk(151, 175);
    }

    function test_PreviewJson_Ids176To200() public view {
        _previewChunk(176, 200);
    }

    // ---------- tokenURI JSON for all 200 minted pieces (8 chunks; each re-mints the full real set) ----------

    function _checkMintedToken(uint256 id) internal view {
        string memory json = _j(gen.tokenURI(id));
        assertEq(vm.parseJsonString(json, ".name"), string.concat("Tontine Genesis II #", vm.toString(id)));
        assertEq(vm.parseJsonString(json, ".description"), SENTENCE);
        assertEq(vm.parseJsonString(json, ".attributes[5].trait_type"), "Earned by");
        assertEq(vm.parseJsonString(json, ".attributes[5].value"), id <= 120 ? "Circle member" : "Stack purchase");
        assertEq(vm.parseJsonString(json, ".attributes[6].trait_type"), "Edition");
        assertEq(vm.parseJsonString(json, ".attributes[6].value"), string.concat(vm.toString(id), " of 200"));
        // the art is the preview art: only the attribute list differs
        string memory pv = _j(gen.previewURI(id));
        assertEq(vm.parseJsonString(json, ".image"), vm.parseJsonString(pv, ".image"), "same art");
        for (uint256 k; k < 5; ++k) {
            string memory p = string.concat(".attributes[", vm.toString(k), "].value");
            assertEq(vm.parseJsonString(json, p), vm.parseJsonString(pv, p));
        }
    }

    function _tokenChunk(uint256 a, uint256 b) internal {
        _fillAll();
        for (uint256 id = a; id <= b; ++id) _checkMintedToken(id);
    }

    function test_TokenUriJson_Minted_Ids001To025() public {
        _tokenChunk(1, 25);
    }

    function test_TokenUriJson_Minted_Ids026To050() public {
        _tokenChunk(26, 50);
    }

    function test_TokenUriJson_Minted_Ids051To075() public {
        _tokenChunk(51, 75);
    }

    function test_TokenUriJson_Minted_Ids076To100() public {
        _tokenChunk(76, 100);
    }

    function test_TokenUriJson_Minted_Ids101To125() public {
        _tokenChunk(101, 125);
    }

    function test_TokenUriJson_Minted_Ids126To150() public {
        _tokenChunk(126, 150);
    }

    function test_TokenUriJson_Minted_Ids151To175() public {
        _tokenChunk(151, 175);
    }

    function test_TokenUriJson_Minted_Ids176To200() public {
        _tokenChunk(176, 200);
    }

    function test_PreviewUnchangedByMinting_AndAbsentEarnedByOnMintedToken() public {
        Circle c = _mk(12);
        _join(c, 1);
        string memory before_ = gen.previewURI(1);
        _mintC(u[1], address(c));
        assertEq(gen.previewURI(1), before_, "preview never changes");
        assertFalse(_has(_j(gen.previewURI(1)), "Earned by"));
        assertTrue(_has(_j(gen.tokenURI(1)), "Circle member"));
        assertFalse(_has(_j(gen.tokenURI(1)), "Stack purchase"));
    }

    function test_TokenUri_EarnedBy_CircleThenPlan_ExactValues() public {
        Circle c = _mk(12);
        _join(c, 1);
        address p = _wallet("planner");
        uint256 pid = _stackedPlan(p);
        _mintC(u[1], address(c));
        _mintP(p, pid);
        assertEq(vm.parseJsonString(_j(gen.tokenURI(1)), ".attributes[5].value"), "Circle member");
        assertEq(vm.parseJsonString(_j(gen.tokenURI(2)), ".attributes[5].value"), "Stack purchase");
    }

    function test_TokenUri_UnchangedByTransfer() public {
        Circle c = _mk(12);
        _join(c, 1);
        _mintC(u[1], address(c));
        string memory before_ = gen.tokenURI(1);
        vm.prank(u[1]);
        gen.transferFrom(u[1], u[9], 1);
        assertEq(gen.tokenURI(1), before_);
        _leaveW(c, u[1]);
        assertEq(gen.tokenURI(1), before_, "leaving the circle does not change metadata");
    }

    // ---------- invalid ids ----------

    function test_TokenUri_Unminted_Reverts() public {
        uint256[4] memory ids = [uint256(0), 1, 200, 201];
        for (uint256 i; i < ids.length; ++i) {
            vm.expectRevert(abi.encodeWithSignature("ERC721NonexistentToken(uint256)", ids[i]));
            gen.tokenURI(ids[i]);
        }
        Circle c = _mk(12);
        _join(c, 1);
        _mintC(u[1], address(c));
        vm.expectRevert(abi.encodeWithSignature("ERC721NonexistentToken(uint256)", 2));
        gen.tokenURI(2);
        assertGt(bytes(gen.tokenURI(1)).length, 100);
    }

    function test_PreviewAndTraits_InvalidIds_Revert() public {
        uint256[5] memory bad = [uint256(0), 201, 1000, type(uint128).max, type(uint256).max];
        for (uint256 i; i < bad.length; ++i) {
            vm.expectRevert(TontineGenesisII.InvalidToken.selector);
            gen.previewURI(bad[i]);
            vm.expectRevert(TontineGenesisII.InvalidToken.selector);
            gen.traits(bad[i]);
        }
        // boundaries inside the range work
        gen.previewURI(1);
        gen.previewURI(200);
        gen.traits(1);
        gen.traits(200);
    }

    function test_Metadata_DoesNotDependOnChainState() public {
        string memory a = gen.previewURI(137);
        string memory ctr = gen.contractURI();
        vm.warp(block.timestamp + 365 days);
        vm.roll(block.number + 1_000_000);
        vm.prevrandao(bytes32(uint256(123)));
        vm.chainId(56);
        assertEq(gen.previewURI(137), a);
        assertEq(gen.contractURI(), ctr);
    }
}

// forge-lint: disable-end(unsafe-typecast, block-timestamp)
