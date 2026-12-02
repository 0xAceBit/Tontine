// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {G2Base} from "./helpers/G2Base.sol";
import {G2Wallet} from "./helpers/G2Hostile.sol";
import {TontineGenesisII} from "../../TontineGenesisII.sol";
import {StackVault} from "../../StackVault.sol";
import {Circle} from "../../Circle.sol";
import {Vm} from "forge-std/Vm.sol";

/// mintWithPlan against the REAL StackVault (MockRouter behind it) + earnedBy / Minted path.
contract G2PlanTest is G2Base {
    event Minted(address indexed minter, uint256 indexed tokenId, uint8 path);

    function test_PlanOwnerWithCompletedStack_Mints() public {
        address w = _wallet("planner");
        uint256 id = _stackedPlan(w);
        assertGt(vault.getPlan(id).lastStackedAt, 0);
        vm.expectEmit(true, true, false, true, address(gen));
        emit Minted(w, 1, 2);
        assertEq(_mintP(w, id), 1);
        assertEq(gen.ownerOf(1), w);
        assertEq(gen.earnedBy(1), 2);
        vm.prank(w);
        vm.expectRevert(TontineGenesisII.AlreadyMinted.selector);
        gen.mintWithPlan(id);
    }

    function test_CreatePlanWithoutStack_NoPurchaseYet() public {
        address w = _wallet("planner");
        uint256 id = _plan(w);
        assertEq(vault.getPlan(id).lastStackedAt, 0);
        vm.prank(w);
        vm.expectRevert(abi.encodeWithSelector(TontineGenesisII.NoPurchaseYet.selector, id));
        gen.mintWithPlan(id);
        assertEq(gen.totalMinted(), 0);
        // after the stack it works
        vm.prank(w);
        vault.stack(id, 0, 0, block.timestamp + 1 hours);
        assertEq(_mintP(w, id), 1);
    }

    function test_SomeoneElsesPlan_NotPlanOwner() public {
        address owner_ = _wallet("owner");
        address thief = _wallet("thief");
        uint256 id = _stackedPlan(owner_);
        vm.prank(thief);
        vm.expectRevert(abi.encodeWithSelector(TontineGenesisII.NotPlanOwner.selector, id));
        gen.mintWithPlan(id);
        assertEq(gen.totalMinted(), 0);
        // the owner can
        assertEq(_mintP(owner_, id), 1);
    }

    function test_NotPlanOwnerBeforeNoPurchaseYet() public {
        address owner_ = _wallet("owner");
        address other = _wallet("other");
        uint256 id = _plan(owner_); // not stacked, not other's
        vm.prank(other);
        vm.expectRevert(abi.encodeWithSelector(TontineGenesisII.NotPlanOwner.selector, id));
        gen.mintWithPlan(id);
    }

    function test_UnknownPlanId_PropagatesVaultRevert() public {
        address w = _wallet("planner");
        uint256[3] memory ids = [uint256(0), 1, type(uint256).max];
        for (uint256 i; i < ids.length; ++i) {
            vm.prank(w);
            vm.expectRevert(StackVault.PlanNotFound.selector);
            gen.mintWithPlan(ids[i]);
        }
        uint256 id = _stackedPlan(w);
        vm.prank(w);
        vm.expectRevert(StackVault.PlanNotFound.selector);
        gen.mintWithPlan(id + 1);
    }

    function test_PlanProofIsPerWallet_NotTransferableByWithdraw() public {
        // a fully withdrawn plan that had a purchase still proves the purchase (history, not balance)
        address w = _wallet("planner");
        uint256 id = _stackedPlan(w);
        vm.prank(w);
        vault.withdrawRemaining(id);
        assertEq(vault.getPlan(id).remaining, 0);
        assertEq(_mintP(w, id), 1);
    }

    function test_UsdtPlan_Counts() public {
        address w = _wallet("usdt-planner");
        vm.startPrank(w);
        usdt.approve(address(vault), 10e18);
        uint256 id = vault.createPlan(address(usdt), 10e18, 1e18, 1 days, 100);
        vault.stack(id, 0, 0, block.timestamp + 1 hours);
        vm.stopPrank();
        assertEq(_mintP(w, id), 1);
        assertEq(gen.earnedBy(1), 2);
    }

    function test_ContractWallet_CanMintViaPlan() public {
        G2Wallet w = new G2Wallet();
        _holder(address(w));
        _fund(address(w));
        uint256 id = w.plan(vault, usdc, 10e18, 1e18);
        w.stack(vault, id);
        w.mintPlan(gen, id);
        assertEq(gen.ownerOf(1), address(w));
        assertEq(gen.earnedBy(1), 2);
    }

    // ---------- both paths: earnedBy + one NFT per wallet ----------

    function test_EarnedBy_BothPaths_AndOneNftPerWalletAcrossPaths() public {
        Circle c = _mk(12);
        _join(c, 1);
        _join(c, 2);
        address p = _wallet("planner");
        uint256 id = _stackedPlan(p);
        // u1 mints by circle, p by plan, u2 by circle
        assertEq(_mintC(u[1], address(c)), 1);
        assertEq(_mintP(p, id), 2);
        assertEq(_mintC(u[2], address(c)), 3);
        assertEq(gen.earnedBy(1), 1);
        assertEq(gen.earnedBy(2), 2);
        assertEq(gen.earnedBy(3), 1);
        assertEq(gen.earnedBy(4), 0, "unminted");
        // a wallet with BOTH proofs still gets only one piece, whichever path is used second
        uint256 id1 = _stackedPlan(u[1]);
        vm.prank(u[1]);
        vm.expectRevert(TontineGenesisII.AlreadyMinted.selector);
        gen.mintWithPlan(id1);
        _join(c, 5);
        uint256 id5 = _stackedPlan(u[5]);
        assertEq(_mintP(u[5], id5), 4);
        vm.prank(u[5]);
        vm.expectRevert(TontineGenesisII.AlreadyMinted.selector);
        gen.mintWithCircle(address(c));
        assertEq(gen.totalMinted(), 4);
    }

    function test_MintedEventCarriesPath_Circle() public {
        Circle c = _mk(12);
        _join(c, 7);
        vm.recordLogs();
        _mintC(u[7], address(c));
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bool found;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == address(gen) && logs[i].topics[0] == TontineGenesisII.Minted.selector) {
                found = true;
                assertEq(address(uint160(uint256(logs[i].topics[1]))), u[7]);
                assertEq(uint256(logs[i].topics[2]), 1);
                assertEq(abi.decode(logs[i].data, (uint8)), 1);
            }
        }
        assertTrue(found, "Minted emitted");
    }
}

// forge-lint: disable-end(unsafe-typecast, block-timestamp)
