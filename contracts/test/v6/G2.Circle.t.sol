// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {G2Base} from "./helpers/G2Base.sol";
import {G2FakeCircle, G2Wallet, G2RevertingReceiver} from "./helpers/G2Hostile.sol";
import {TontineGenesisII} from "../../TontineGenesisII.sol";
import {Circle} from "../../Circle.sol";

/// mintWithCircle against a REAL factory, real circles and real membership.
contract G2CircleTest is G2Base {
    event Minted(address indexed minter, uint256 indexed tokenId, uint8 path);

    function test_MemberOfStartedCircle_MintsOnce() public {
        Circle c = _mk(3);
        _joinAll(c, 3); // users 0..2 -> circle starts
        assertTrue(c.started());
        vm.expectEmit(true, true, false, true, address(gen));
        emit Minted(u[1], 1, 1);
        assertEq(_mintC(u[1], address(c)), 1);
        assertEq(gen.ownerOf(1), u[1]);
        assertEq(gen.earnedBy(1), 1);
        assertEq(gen.balanceOf(u[1]), 1);
        assertTrue(gen.hasMinted(u[1]));
        vm.prank(u[1]);
        vm.expectRevert(TontineGenesisII.AlreadyMinted.selector);
        gen.mintWithCircle(address(c));
        assertEq(gen.totalMinted(), 1);
    }

    function test_MemberOfOpenCircleThatHasNotStarted_CanMint() public {
        Circle c = _mk(12);
        _join(c, 4);
        assertFalse(c.started());
        assertEq(c.getMembers().length, 1);
        assertEq(_mintC(u[4], address(c)), 1);
        assertEq(gen.earnedBy(1), 1);
    }

    function test_MemberOfPrivateCircle_CanMint() public {
        bytes32 code = keccak256("invite");
        vm.prank(u[0]);
        Circle c = Circle(factory.createPrivateCircle(address(usdc), C, 3, D, G, keccak256(abi.encodePacked(code))));
        uint256 bond = c.requiredBond(u[5]);
        vm.startPrank(u[5]);
        usdc.approve(address(c), bond);
        c.joinWithCode(code);
        vm.stopPrank();
        assertEq(_mintC(u[5], address(c)), 1);
    }

    function test_MemberOfSettledCircle_CanStillMint() public {
        Circle c = _cleanCircle(address(usdc), C, 3); // users 0..2 all played and withdrew
        assertTrue(c.finalized());
        // seats persist after settlement, so membership is still "current"
        assertTrue(c.memberStatus(u[2]).isMember);
        assertEq(_mintC(u[2], address(c)), 1);
    }

    function test_CreatorWhoNeverJoined_CannotMint() public {
        Circle c = _mk(12); // creator is u[0]
        _join(c, 1);
        vm.prank(u[0]);
        vm.expectRevert(abi.encodeWithSelector(TontineGenesisII.NotCircleMember.selector, address(c)));
        gen.mintWithCircle(address(c));
        // by also joining, the creator qualifies
        _join(c, 0);
        assertEq(_mintC(u[0], address(c)), 1);
    }

    function test_JoinedThenLeft_CannotMint() public {
        Circle c = _mk(12);
        _join(c, 3);
        _leaveW(c, u[3]);
        assertFalse(c.memberStatus(u[3]).isMember);
        vm.prank(u[3]);
        vm.expectRevert(abi.encodeWithSelector(TontineGenesisII.NotCircleMember.selector, address(c)));
        gen.mintWithCircle(address(c));
        assertEq(gen.totalMinted(), 0);
        assertFalse(gen.hasMinted(u[3]));
    }

    function test_MintedThenLeft_KeepsNftAndCannotMintAgain() public {
        Circle c = _mk(12);
        Circle c2 = _mk(12);
        _join(c, 3);
        _join(c2, 3);
        assertEq(_mintC(u[3], address(c)), 1);
        _leaveW(c, u[3]);
        assertEq(gen.ownerOf(1), u[3], "NFT survives leaving");
        assertEq(gen.mintedId(u[3]), 1);
        // still a member of another circle, but the one-per-wallet record wins
        vm.prank(u[3]);
        vm.expectRevert(TontineGenesisII.AlreadyMinted.selector);
        gen.mintWithCircle(address(c2));
        vm.prank(u[3]);
        vm.expectRevert(TontineGenesisII.AlreadyMinted.selector);
        gen.mintWithCircle(address(c));
        assertEq(gen.totalMinted(), 1);
    }

    function test_MemberOfOtherCircleOnly_CannotUseThisCircle() public {
        Circle a = _mk(12);
        Circle b = _mk(12);
        _join(a, 1);
        _join(b, 2);
        vm.prank(u[1]);
        vm.expectRevert(abi.encodeWithSelector(TontineGenesisII.NotCircleMember.selector, address(b)));
        gen.mintWithCircle(address(b));
        assertEq(_mintC(u[1], address(a)), 1);
    }

    function test_NonMemberFundedWalletWithAgentId_Reverts() public {
        Circle c = _mk(12);
        _join(c, 1);
        address w = _wallet("outsider");
        vm.prank(w);
        vm.expectRevert(abi.encodeWithSelector(TontineGenesisII.NotCircleMember.selector, address(c)));
        gen.mintWithCircle(address(c));
    }

    // ---------- circle address not from the factory ----------

    function test_HandMadeContract_CircleNotFromFactory() public {
        G2FakeCircle fake = new G2FakeCircle();
        vm.prank(u[1]);
        vm.expectRevert(abi.encodeWithSelector(TontineGenesisII.CircleNotFromFactory.selector, address(fake)));
        gen.mintWithCircle(address(fake));
        assertEq(gen.totalMinted(), 0);
    }

    function test_FakeReturningIsMemberTrue_IsRejected_EvenWhenAlsoFakingFactoryAnswer() public {
        G2FakeCircle fake = new G2FakeCircle();
        // the fake really reports membership for u[1]...
        assertTrue(fake.memberStatus(u[1]).isMember);
        // ...yet the real factory never registered it
        assertFalse(factory.isCircle(address(fake)));
        vm.prank(u[1]);
        vm.expectRevert(abi.encodeWithSelector(TontineGenesisII.CircleNotFromFactory.selector, address(fake)));
        gen.mintWithCircle(address(fake));
        (bool ok, uint8 reason) = gen.checkCircleProof(u[1], address(fake));
        assertFalse(ok);
        assertEq(reason, 6);
    }

    function test_EoaZeroAndVault_CircleNotFromFactory() public {
        address[4] memory bad = [_v6("eoa"), address(0), address(vault), address(factory)];
        for (uint256 i; i < bad.length; ++i) {
            vm.prank(u[1]);
            vm.expectRevert(abi.encodeWithSelector(TontineGenesisII.CircleNotFromFactory.selector, bad[i]));
            gen.mintWithCircle(bad[i]);
        }
        // other non-circle contracts too
        address[3] memory more = [address(gen), address(agent), address(registry)];
        for (uint256 i; i < more.length; ++i) {
            vm.prank(u[1]);
            vm.expectRevert(abi.encodeWithSelector(TontineGenesisII.CircleNotFromFactory.selector, more[i]));
            gen.mintWithCircle(more[i]);
        }
    }

    // ---------- contract wallets ----------

    function test_ContractWallet_CanMintViaCircle_NoReceiverNeeded() public {
        G2Wallet w = new G2Wallet();
        _holder(address(w));
        _fund(address(w));
        Circle c = _mk(12);
        w.join(c);
        w.mintCircle(gen, address(c));
        assertEq(gen.ownerOf(1), address(w));
        assertEq(gen.earnedBy(1), 1);
        // it can move the NFT out and still cannot mint again
        address b = _v6("bob");
        w.move(gen, b, 1);
        assertEq(gen.ownerOf(1), b);
        vm.expectRevert(TontineGenesisII.AlreadyMinted.selector);
        w.mintCircle(gen, address(c));
    }

    function test_RevertingReceiverHook_DoesNotBlockMint() public {
        G2RevertingReceiver w = new G2RevertingReceiver();
        _holder(address(w));
        _fund(address(w));
        Circle c = _mk(12);
        w.join(c);
        w.mintCircle(gen, address(c));
        assertEq(gen.ownerOf(1), address(w));
        assertEq(w.hookCalls(), 0, "_mint never calls the hook");
    }

    // ---------- circles of different shapes ----------

    function test_UsdtCircle_AndSeveralCircles_AllWork() public {
        vm.prank(u[0]);
        Circle c = Circle(factory.createCircle(address(usdt), C, 5, D, G));
        uint256 bond = c.requiredBond(u[2]);
        vm.startPrank(u[2]);
        usdt.approve(address(c), bond);
        c.join();
        vm.stopPrank();
        assertEq(_mintC(u[2], address(c)), 1);
        assertEq(gen.earnedBy(1), 1);
    }
}

// forge-lint: disable-end(unsafe-typecast, block-timestamp)
