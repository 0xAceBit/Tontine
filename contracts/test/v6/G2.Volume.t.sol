// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {G2Base} from "./helpers/G2Base.sol";
import {TontineGenesisII} from "../../TontineGenesisII.sol";
import {Circle} from "../../Circle.sol";

/// All 200 pieces minted by 200 DISTINCT wallets, each with its OWN genuine proof. No mocks and no state forcing:
/// wallets 1..120 each join one of ten real 12-seat circles made by the real factory; wallets 121..200 each own a
/// real StackVault plan with a completed (MockRouter) purchase.
contract G2VolumeTest is G2Base {
    function test_TwoHundredDistinctWallets_MintIds1To200_Then201stSoldOut() public {
        _fillAll();
        assertEq(gen.totalMinted(), 200);
        for (uint256 id = 1; id <= 200; ++id) {
            address w = wallets[id - 1];
            assertEq(gen.ownerOf(id), w);
            assertEq(gen.mintedId(w), id);
            assertEq(gen.balanceOf(w), 1);
            assertEq(gen.earnedBy(id), id <= 120 ? 1 : 2);
        }
        // the 201st: a wallet with a perfectly valid proof of each kind is turned away
        address extra = _walletI(201);
        Circle ci = _mk(12);
        _joinW(ci, extra);
        uint256 pid = _stackedPlan(extra);
        vm.prank(extra);
        vm.expectRevert(TontineGenesisII.SoldOut.selector);
        gen.mintWithCircle(address(ci));
        vm.prank(extra);
        vm.expectRevert(TontineGenesisII.SoldOut.selector);
        gen.mintWithPlan(pid);
        (bool ok, uint8 r) = gen.canMintBase(extra);
        assertFalse(ok);
        assertEq(r, 3);
        assertEq(gen.totalMinted(), 200);
        assertFalse(gen.hasMinted(extra));
        // an existing holder also gets SoldOut (precedes AlreadyMinted)
        vm.prank(wallets[0]);
        vm.expectRevert(TontineGenesisII.SoldOut.selector);
        gen.mintWithCircle(circles[0]);
    }

    function test_AllTwoHundredPiecesReadable_AfterSellOut() public {
        _fillAll();
        bytes32 prev;
        for (uint256 id = 1; id <= 200; ++id) {
            bytes32 h = keccak256(bytes(gen.tokenURI(id)));
            assertTrue(h != prev);
            prev = h;
        }
        vm.expectRevert(abi.encodeWithSignature("ERC721NonexistentToken(uint256)", 201));
        gen.tokenURI(201);
    }
}

// forge-lint: disable-end(unsafe-typecast, block-timestamp)
