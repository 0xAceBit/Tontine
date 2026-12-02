// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {GenesisBase} from "./helpers/GenesisBase.sol";
import {TontineGenesis} from "../../TontineGenesis.sol";
import {GenesisSettableAgent, GenesisWallet, GenesisRevertingReceiver} from "./helpers/GenesisHostile.sol";

/// Per-wallet rules: one mint, Agent ID gating, contract wallets, non-payable.
contract GenesisWalletTest is GenesisBase {
    function test_Mint_Twice_RevertsAlreadyMinted() public {
        address a = _w("alice");
        _holder(a);
        _mintAs(a);
        vm.prank(a);
        vm.expectRevert(TontineGenesis.AlreadyMinted.selector);
        gen.mint();
        assertEq(gen.totalMinted(), 1);
    }

    function test_Mint_AfterTransferringAway_StillAlreadyMinted() public {
        address a = _w("alice");
        address b = _w("bob");
        _holder(a);
        _mintAs(a);
        vm.prank(a);
        gen.transferFrom(a, b, 1);
        assertEq(gen.balanceOf(a), 0);
        assertEq(gen.mintedId(a), 1, "permanent record survives transfer");
        assertTrue(gen.hasMinted(a));
        vm.prank(a);
        vm.expectRevert(TontineGenesis.AlreadyMinted.selector);
        gen.mint();
    }

    function test_Mint_RecipientOfTransferredNft_CanMintOwnIfAgentIdHolder() public {
        address a = _w("alice");
        address b = _w("bob");
        _holder(a);
        _holder(b);
        _mintAs(a);
        vm.prank(a);
        gen.transferFrom(a, b, 1);
        assertFalse(gen.hasMinted(b), "receiving an NFT does not count as minting");
        assertEq(_mintAs(b), 2);
        assertEq(gen.balanceOf(b), 2);
        assertEq(gen.ownerOf(1), b);
        assertEq(gen.ownerOf(2), b);
    }

    function test_Mint_RecipientWithoutAgentId_RevertsNoAgentId() public {
        address a = _w("alice");
        address c = _w("carol");
        _holder(a);
        _mintAs(a);
        vm.prank(a);
        gen.transferFrom(a, c, 1);
        vm.prank(c);
        vm.expectRevert(TontineGenesis.NoAgentId.selector);
        gen.mint();
        assertEq(gen.totalMinted(), 1);
    }

    function test_Mint_NoAgentId_RealZeroBalance() public {
        address a = _w("alice");
        assertEq(agent.balanceOf(a), 0);
        vm.prank(a);
        vm.expectRevert(TontineGenesis.NoAgentId.selector);
        gen.mint();
        assertEq(gen.totalMinted(), 0);
        assertFalse(gen.hasMinted(a));
    }

    function test_Mint_NoAgentId_MockedZeroBalance() public {
        address a = _w("alice");
        _holder(a); // really holds an ID...
        vm.mockCall(address(agent), abi.encodeWithSignature("balanceOf(address)", a), abi.encode(uint256(0)));
        vm.prank(a); // ...but the (mocked) response says 0
        vm.expectRevert(TontineGenesis.NoAgentId.selector);
        gen.mint();
        assertEq(gen.totalMinted(), 0);
    }

    function test_Mint_MultipleAgentIds_StillOnlyOneMint() public {
        address a = _w("alice");
        _holder(a);
        _holder(a);
        _mintAs(a);
        vm.prank(a);
        vm.expectRevert(TontineGenesis.AlreadyMinted.selector);
        gen.mint();
    }

    function test_Mint_WithValue_Reverts_NotPayable() public {
        address a = _w("alice");
        _holder(a);
        vm.deal(a, 1 ether);
        vm.prank(a);
        (bool ok,) = address(gen).call{value: 1}(abi.encodeCall(TontineGenesis.mint, ()));
        assertFalse(ok, "mint must reject value");
        assertEq(gen.totalMinted(), 0);
        assertEq(address(gen).balance, 0);
        assertEq(a.balance, 1 ether);
        // and still mints with zero value
        assertEq(_mintAs(a), 1);
    }

    function test_Mint_ContractWalletWithoutReceiver_Works() public {
        GenesisWallet w = new GenesisWallet();
        _holder(address(w));
        w.doMint(gen);
        assertEq(gen.ownerOf(1), address(w));
        assertEq(gen.mintedId(address(w)), 1);
        // it can also move the NFT out, and still cannot mint again
        address b = _w("bob");
        w.doTransfer(gen, b, 1);
        assertEq(gen.ownerOf(1), b);
        vm.expectRevert(TontineGenesis.AlreadyMinted.selector);
        w.doMint(gen);
    }

    function test_Mint_ContractWalletWithRevertingReceiverHook_Works() public {
        GenesisRevertingReceiver w = new GenesisRevertingReceiver();
        _holder(address(w));
        w.doMint(gen);
        assertEq(gen.ownerOf(1), address(w));
        assertEq(w.hookCalls(), 0, "mint does not invoke the ERC721 receiver callback");
    }

    function test_Mint_AgentBalanceFlipsBetweenCalls() public {
        GenesisSettableAgent sa = new GenesisSettableAgent();
        TontineGenesis g = new TontineGenesis(address(sa), 0, 0);
        GenesisWallet w1 = new GenesisWallet();
        GenesisWallet w2 = new GenesisWallet();

        // w1: no ID -> rejected; gets ID -> mints; loses ID -> AlreadyMinted wins, NFT stays
        vm.expectRevert(TontineGenesis.NoAgentId.selector);
        w1.doMint(g);
        sa.set(address(w1), 1);
        (bool ok, uint8 r) = g.canMint(address(w1));
        assertTrue(ok);
        assertEq(r, 0);
        w1.doMint(g);
        sa.set(address(w1), 0);
        (ok, r) = g.canMint(address(w1));
        assertFalse(ok);
        assertEq(r, 4);
        vm.expectRevert(TontineGenesis.AlreadyMinted.selector);
        w1.doMint(g);
        assertEq(g.ownerOf(1), address(w1));

        // w2: eligible at canMint time, loses ID before mint -> rejected, regains -> mints as id 2
        sa.set(address(w2), 1);
        (ok,) = g.canMint(address(w2));
        assertTrue(ok);
        sa.set(address(w2), 0);
        vm.expectRevert(TontineGenesis.NoAgentId.selector);
        w2.doMint(g);
        assertEq(g.totalMinted(), 1);
        sa.set(address(w2), 3);
        w2.doMint(g);
        assertEq(g.mintedId(address(w2)), 2);
    }

    function test_Mint_ApprovalsAndTransfersStayEnabled_MintedIdUnchanged() public {
        address a = _w("alice");
        address b = _w("bob");
        address op = _w("operator");
        _holder(a);
        _mintAs(a);
        vm.prank(a);
        gen.setApprovalForAll(op, true);
        vm.prank(op);
        gen.transferFrom(a, b, 1);
        assertEq(gen.ownerOf(1), b);
        assertEq(gen.mintedId(a), 1);
        assertEq(gen.mintedId(b), 0);
    }
}
