// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {GenesisBase} from "./helpers/GenesisBase.sol";
import {TontineGenesis} from "../../TontineGenesis.sol";

/// Schedule window, supply cap, ordering and events.
contract GenesisMintTest is GenesisBase {
    function test_Mint_HappyPath_SetsState() public {
        address a = _w("alice");
        _holder(a);
        vm.expectEmit(true, true, true, true, address(gen));
        emit IERC721.Transfer(address(0), a, 1);
        vm.expectEmit(true, true, false, true, address(gen));
        emit TontineGenesis.Minted(a, 1);
        vm.prank(a);
        gen.mint();
        assertEq(gen.totalMinted(), 1);
        assertEq(gen.mintedId(a), 1);
        assertTrue(gen.hasMinted(a));
        assertEq(gen.ownerOf(1), a);
        assertEq(gen.balanceOf(a), 1);
    }

    // ---------- schedule ----------

    function test_Mint_BeforeStart_RevertsNotStarted() public {
        uint64 start = T0 + 1000;
        TontineGenesis g = _deployAt(start, 0);
        address a = _w("alice");
        _holder(a);
        vm.prank(a);
        vm.expectRevert(abi.encodeWithSelector(TontineGenesis.NotStarted.selector, start));
        g.mint();
        vm.warp(start - 1);
        vm.prank(a);
        vm.expectRevert(abi.encodeWithSelector(TontineGenesis.NotStarted.selector, start));
        g.mint();
        assertEq(g.totalMinted(), 0);
    }

    function test_Mint_ExactlyAtStart_Works() public {
        uint64 start = T0 + 1000;
        TontineGenesis g = _deployAt(start, 0);
        address a = _w("alice");
        _holder(a);
        vm.warp(start);
        assertEq(_mintOn(g, a), 1);
    }

    function test_Mint_NotStartedPrecedesNoAgentId() public {
        uint64 start = T0 + 1000;
        TontineGenesis g = _deployAt(start, 0);
        vm.prank(_w("nobody"));
        vm.expectRevert(abi.encodeWithSelector(TontineGenesis.NotStarted.selector, start));
        g.mint();
    }

    function test_Mint_ExactlyAtEnd_Works() public {
        uint64 end = T0 + 500;
        TontineGenesis g = _deployAt(0, end);
        address a = _w("alice");
        _holder(a);
        vm.warp(end);
        assertEq(_mintOn(g, a), 1);
    }

    function test_Mint_OneSecondAfterEnd_RevertsMintEnded() public {
        uint64 end = T0 + 500;
        TontineGenesis g = _deployAt(0, end);
        address a = _w("alice");
        _holder(a);
        vm.warp(end + 1);
        vm.prank(a);
        vm.expectRevert(TontineGenesis.MintEnded.selector);
        g.mint();
        assertEq(g.totalMinted(), 0);
    }

    function test_Mint_EndedPrecedesSoldOut() public {
        TontineGenesis g = _deployAt(0, T0 + 500);
        for (uint256 i = 1; i <= 50; ++i) {
            address w = _wi(i);
            _holder(w);
            _mintOn(g, w);
        }
        vm.warp(T0 + 501);
        address late = _wi(51);
        _holder(late);
        vm.prank(late);
        vm.expectRevert(TontineGenesis.MintEnded.selector);
        g.mint();
    }

    function test_Mint_NoEndTime_WorksFarInFuture() public {
        address a = _w("alice");
        _holder(a);
        vm.warp(type(uint64).max);
        assertEq(_mintAs(a), 1);
    }

    function test_Mint_WindowOpenThenClosed() public {
        uint64 start = T0 + 10;
        uint64 end = T0 + 20;
        TontineGenesis g = _deployAt(start, end);
        address a = _w("a");
        address b = _w("b");
        _holder(a);
        _holder(b);
        vm.warp(start);
        assertEq(_mintOn(g, a), 1);
        vm.warp(end);
        assertEq(_mintOn(g, b), 2);
        vm.warp(end + 1);
        address c = _w("c");
        _holder(c);
        vm.prank(c);
        vm.expectRevert(TontineGenesis.MintEnded.selector);
        g.mint();
    }

    // ---------- supply ----------

    function test_Mint_50DistinctWallets_IdsInOrder_WithEvents() public {
        for (uint256 i = 1; i <= 50; ++i) {
            address w = _wi(i);
            _holder(w);
            vm.expectEmit(true, true, true, true, address(gen));
            emit IERC721.Transfer(address(0), w, i);
            vm.expectEmit(true, true, false, true, address(gen));
            emit TontineGenesis.Minted(w, i);
            vm.prank(w);
            gen.mint();
            assertEq(gen.totalMinted(), i);
            assertEq(gen.mintedId(w), i);
            assertEq(gen.ownerOf(i), w);
        }
        assertEq(gen.totalMinted(), 50);
    }

    function test_Mint_51st_RevertsSoldOut() public {
        _mintN(50);
        address w = _wi(51);
        _holder(w);
        vm.prank(w);
        vm.expectRevert(TontineGenesis.SoldOut.selector);
        gen.mint();
        assertEq(gen.totalMinted(), 50);
        assertEq(gen.mintedId(w), 0);
        vm.expectRevert(abi.encodeWithSignature("ERC721NonexistentToken(uint256)", 51));
        gen.ownerOf(51);
    }

    function test_Mint_SoldOut_PrecedesAlreadyMintedAndNoAgentId() public {
        _mintN(50);
        vm.prank(_wi(1)); // already minted
        vm.expectRevert(TontineGenesis.SoldOut.selector);
        gen.mint();
        vm.prank(_w("no-id")); // no Agent ID
        vm.expectRevert(TontineGenesis.SoldOut.selector);
        gen.mint();
    }

    function test_Mint_NextIdIsAlwaysTotalMintedPlusOne() public {
        address a = _w("a");
        address b = _w("b");
        _holder(a);
        _holder(b);
        assertEq(_mintAs(a), 1);
        // transferring does not renumber anything
        vm.prank(a);
        gen.transferFrom(a, b, 1);
        assertEq(_mintAs(b), 2);
        assertEq(gen.balanceOf(b), 2);
        assertEq(gen.totalMinted(), 2);
    }
}
