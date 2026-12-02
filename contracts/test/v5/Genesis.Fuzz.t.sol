// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {GenesisBase} from "./helpers/GenesisBase.sol";
import {TontineGenesis} from "../../TontineGenesis.sol";

contract GenesisFuzzTest is GenesisBase {
    /// forge-config: default.fuzz.runs = 40
    function testFuzz_ValidIds_TraitsAndUriAreValid(uint256 id) public view {
        id = bound(id, 1, 50);
        TontineGenesis.Traits memory t = gen.traits(id);
        assertGe(t.nodes, 6);
        assertLe(t.nodes, 12);
        assertLe(t.palette, 4);
        assertLe(t.density, 1);
        assertLt(t.highlight, t.nodes);
        assertEq(t.founding, id <= 25);

        string memory uri = gen.previewURI(id);
        assertTrue(_startsWith(uri, JSON_PREFIX));
        string memory json = _json(uri);
        assertEq(vm.parseJsonString(json, ".name"), string.concat("Tontine Genesis #", vm.toString(id)));
        string memory svg = _svgOf(json);
        assertTrue(_startsWith(svg, "<svg"));
        assertTrue(_endsWith(svg, "</svg>"));
        assertEq(_countChar(svg, "'") % 2, 0);
        assertFalse(_contains(svg, "<script"));
        assertEq(keccak256(bytes(uri)), keccak256(bytes(gen.previewURI(id))), "deterministic");
    }

    function testFuzz_OutOfRangeIds_Revert(uint256 id) public {
        if (id >= 1 && id <= 50) id = 0;
        vm.expectRevert(TontineGenesis.InvalidToken.selector);
        gen.previewURI(id);
        vm.expectRevert(TontineGenesis.InvalidToken.selector);
        gen.traits(id);
    }

    function testFuzz_DistinctIds_DistinctUris(uint256 a, uint256 b) public view {
        a = bound(a, 1, 50);
        b = bound(b, 1, 50);
        vm.assume(a != b);
        assertTrue(keccak256(bytes(gen.previewURI(a))) != keccak256(bytes(gen.previewURI(b))));
    }

    /// Random wallet sequences with repeats: a mint succeeds iff the wallet never minted and fewer than 50 exist.
    /// forge-config: default.fuzz.runs = 64
    function testFuzz_WalletSequences_OnePerWalletAndCap(uint256 seed, uint256 pool, uint256 steps) public {
        pool = bound(pool, 1, 90);
        steps = bound(steps, 1, 140);
        bool[] memory minted = new bool[](pool);
        bool[] memory hasId = new bool[](pool);
        uint256 count;
        for (uint256 s; s < steps; ++s) {
            uint256 h = uint256(keccak256(abi.encode(seed, s)));
            uint256 k = h % pool;
            address w = _wi(k + 1);
            if (!hasId[k] && (h >> 128) % 4 != 0) {
                _holder(w);
                hasId[k] = true;
            }
            vm.prank(w);
            if (count >= 50) {
                vm.expectRevert(TontineGenesis.SoldOut.selector);
            } else if (minted[k]) {
                vm.expectRevert(TontineGenesis.AlreadyMinted.selector);
            } else if (!hasId[k]) {
                vm.expectRevert(TontineGenesis.NoAgentId.selector);
            } else {
                minted[k] = true;
                ++count;
            }
            gen.mint();
            assertEq(gen.totalMinted(), count);
            assertLe(gen.totalMinted(), 50);
        }
        // every recorded id is unique, within 1..count, and owned by the wallet that minted it
        uint256 seen;
        for (uint256 k; k < pool; ++k) {
            address w = _wi(k + 1);
            uint256 id = gen.mintedId(w);
            assertEq(id != 0, minted[k]);
            if (id != 0) {
                assertLe(id, count);
                assertEq(gen.ownerOf(id), w);
                assertEq((seen >> id) & 1, 0, "duplicate id");
                seen |= uint256(1) << id;
            }
        }
    }

    /// canMint and mint agree for any schedule, time and wallet state.
    function testFuzz_Schedule_CanMintAgreesWithMint(uint64 start, uint64 end, uint64 t, bool hasId) public {
        start = uint64(bound(start, 0, type(uint64).max - 1));
        end = uint64(bound(end, 0, type(uint64).max));
        uint64 effective = start == 0 ? T0 : start;
        if (end != 0 && end <= effective) end = 0;
        TontineGenesis g = _deployAt(start, end);
        t = uint64(bound(t, 0, uint256(effective) + 1000));
        vm.warp(t == 0 ? 1 : t);
        address a = _w("fuzz-wallet");
        if (hasId) _holder(a);

        bool open = block.timestamp >= effective && (end == 0 || block.timestamp <= end);
        (bool ok, uint8 reason) = g.canMint(a);
        vm.prank(a);
        if (!open) {
            vm.expectRevert();
        } else if (!hasId) {
            vm.expectRevert(TontineGenesis.NoAgentId.selector);
        }
        g.mint();
        assertEq(ok, open && hasId);
        if (block.timestamp < effective) assertEq(reason, 1);
        else if (end != 0 && block.timestamp > end) assertEq(reason, 2);
        else if (!hasId) assertEq(reason, 5);
        else assertEq(reason, 0);
        assertEq(g.totalMinted(), ok ? 1 : 0);
    }

    function testFuzz_TransferNeverResetsEligibility(address to, uint256 salt) public {
        to = address(uint160(bound(uint160(to), 1, type(uint160).max)));
        vm.assume(to.code.length == 0);
        address a = _w(vm.toString(salt));
        vm.assume(a != to);
        _holder(a);
        _mintAs(a);
        vm.prank(a);
        gen.transferFrom(a, to, 1);
        assertEq(gen.mintedId(a), 1);
        vm.prank(a);
        vm.expectRevert(TontineGenesis.AlreadyMinted.selector);
        gen.mint();
        (bool ok, uint8 r) = gen.canMint(a);
        assertFalse(ok);
        assertEq(r, 4);
    }
}
