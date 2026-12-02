// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {G2Base} from "./helpers/G2Base.sol";
import {G2FakeCircle} from "./helpers/G2Hostile.sol";
import {TontineGenesisII} from "../../TontineGenesisII.sol";
import {Circle} from "../../Circle.sol";

/// Shared checks (NotStarted, MintEnded, SoldOut, AlreadyMinted, NoAgentId) in their exact precedence,
/// canMintBase reason codes, and one-per-wallet vs transfers.
contract G2CommonTest is G2Base {
    Circle internal c;
    address internal fakeCircle;

    function setUp() public override {
        super.setUp();
        c = _mk(12);
        _join(c, 1);
        _join(c, 2);
        fakeCircle = address(new G2FakeCircle());
    }

    function _notStartedErr(uint64 s) internal pure returns (bytes memory) {
        return abi.encodeWithSelector(TontineGenesisII.NotStarted.selector, s);
    }

    // ---------- NotStarted ----------

    function test_NotStarted_ExactBoundary() public {
        uint64 start = uint64(block.timestamp) + 100;
        TontineGenesisII g = _deployAt(start, 0);
        vm.warp(start - 1);
        vm.prank(u[1]);
        vm.expectRevert(_notStartedErr(start));
        g.mintWithCircle(address(c));
        (bool ok, uint8 r) = g.canMintBase(u[1]);
        assertFalse(ok);
        assertEq(r, 1);
        vm.warp(start);
        (ok, r) = g.canMintBase(u[1]);
        assertTrue(ok);
        assertEq(r, 0);
        vm.prank(u[1]);
        g.mintWithCircle(address(c));
        assertEq(g.ownerOf(1), u[1]);
    }

    function test_NotStarted_AlsoForPlan_AndPrecedesEverything() public {
        uint64 start = uint64(block.timestamp) + 100;
        TontineGenesisII g = _deployAt(start, 0);
        address nobody = _v6("no-agent-no-proof");
        vm.prank(nobody);
        vm.expectRevert(_notStartedErr(start));
        g.mintWithPlan(999);
        vm.prank(nobody);
        vm.expectRevert(_notStartedErr(start));
        g.mintWithCircle(fakeCircle);
        // even when sold out and ended: NotStarted is first (forced state, ordering only)
        _forceTotalMinted(g, 200);
        vm.prank(nobody);
        vm.expectRevert(_notStartedErr(start));
        g.mintWithCircle(fakeCircle);
    }

    // ---------- MintEnded ----------

    function test_MintEnded_ExactBoundary() public {
        uint64 start = uint64(block.timestamp);
        TontineGenesisII g = _deployAt(start, start + 100);
        vm.warp(start + 100); // end is inclusive
        (bool ok, uint8 r) = g.canMintBase(u[1]);
        assertTrue(ok);
        assertEq(r, 0);
        vm.prank(u[1]);
        g.mintWithCircle(address(c));
        vm.warp(start + 101);
        vm.prank(u[2]);
        vm.expectRevert(TontineGenesisII.MintEnded.selector);
        g.mintWithCircle(address(c));
        (ok, r) = g.canMintBase(u[2]);
        assertFalse(ok);
        assertEq(r, 2);
        assertEq(g.totalMinted(), 1);
    }

    function test_MintEnded_PlanPath_AndPrecedesSoldOutAndAgentChecks() public {
        uint64 start = uint64(block.timestamp);
        TontineGenesisII g = _deployAt(start, start + 10);
        vm.warp(start + 11);
        _forceTotalMinted(g, 200);
        address nobody = _v6("nobody");
        vm.prank(nobody);
        vm.expectRevert(TontineGenesisII.MintEnded.selector);
        g.mintWithPlan(1);
        vm.prank(nobody);
        vm.expectRevert(TontineGenesisII.MintEnded.selector);
        g.mintWithCircle(fakeCircle);
        (bool ok, uint8 r) = g.canMintBase(nobody);
        assertFalse(ok);
        assertEq(r, 2);
    }

    function test_NoEnd_NeverEnds() public {
        vm.warp(type(uint40).max);
        (bool ok, uint8 r) = gen.canMintBase(u[1]);
        assertTrue(ok);
        assertEq(r, 0);
        assertEq(_mintC(u[1], address(c)), 1);
    }

    // ---------- SoldOut (state forced ONLY to check ordering; the real 200 mints are in G2.Volume) ----------

    function test_SoldOut_Reverts_BothPaths_AndReasonThree() public {
        _forceTotalMinted(gen, 200);
        vm.prank(u[1]);
        vm.expectRevert(TontineGenesisII.SoldOut.selector);
        gen.mintWithCircle(address(c));
        address p = _wallet("planner");
        uint256 id = _stackedPlan(p);
        vm.prank(p);
        vm.expectRevert(TontineGenesisII.SoldOut.selector);
        gen.mintWithPlan(id);
        (bool ok, uint8 r) = gen.canMintBase(u[1]);
        assertFalse(ok);
        assertEq(r, 3);
    }

    function test_SoldOut_PrecedesAlreadyMintedAndNoAgentId() public {
        _mintC(u[1], address(c));
        _forceTotalMinted(gen, 200);
        vm.prank(u[1]); // already minted AND sold out -> SoldOut wins
        vm.expectRevert(TontineGenesisII.SoldOut.selector);
        gen.mintWithCircle(address(c));
        (, uint8 r) = gen.canMintBase(u[1]);
        assertEq(r, 3);
        address nobody = _v6("nobody");
        vm.prank(nobody);
        vm.expectRevert(TontineGenesisII.SoldOut.selector);
        gen.mintWithCircle(address(c));
    }

    function test_OneBelowCap_StillMints_ThenSoldOut() public {
        _forceTotalMinted(gen, 199);
        assertEq(_mintC(u[1], address(c)), 200);
        vm.prank(u[2]);
        vm.expectRevert(TontineGenesisII.SoldOut.selector);
        gen.mintWithCircle(address(c));
        assertEq(gen.totalMinted(), 200);
    }

    // ---------- AlreadyMinted precedence ----------

    function test_AlreadyMinted_PrecedesNoAgentId_AndProofChecks() public {
        _mintC(u[1], address(c));
        _mockBal(u[1], 0);
        vm.prank(u[1]);
        vm.expectRevert(TontineGenesisII.AlreadyMinted.selector);
        gen.mintWithCircle(fakeCircle);
        vm.prank(u[1]);
        vm.expectRevert(TontineGenesisII.AlreadyMinted.selector);
        gen.mintWithPlan(12345);
        (bool ok, uint8 r) = gen.canMintBase(u[1]);
        assertFalse(ok);
        assertEq(r, 4);
    }

    // ---------- NoAgentId ----------

    function test_NoAgentId_RealZeroBalance() public {
        address w = _v6("never-had-agent");
        assertEq(agent.balanceOf(w), 0);
        vm.prank(w);
        vm.expectRevert(TontineGenesisII.NoAgentId.selector);
        gen.mintWithCircle(address(c));
        vm.prank(w);
        vm.expectRevert(TontineGenesisII.NoAgentId.selector);
        gen.mintWithPlan(1);
        (bool ok, uint8 r) = gen.canMintBase(w);
        assertFalse(ok);
        assertEq(r, 5);
    }

    function test_NoAgentId_MockedZero_EvenForARealMember() public {
        _mockBal(u[1], 0);
        vm.prank(u[1]);
        vm.expectRevert(TontineGenesisII.NoAgentId.selector);
        gen.mintWithCircle(address(c));
        (bool ok, uint8 r) = gen.canMintBase(u[1]);
        assertFalse(ok);
        assertEq(r, 5);
    }

    function test_NoAgentId_PrecedesProofChecks() public {
        address w = _v6("no-agent");
        vm.prank(w);
        vm.expectRevert(TontineGenesisII.NoAgentId.selector);
        gen.mintWithCircle(fakeCircle); // would be CircleNotFromFactory
        vm.prank(w);
        vm.expectRevert(TontineGenesisII.NoAgentId.selector);
        gen.mintWithPlan(777); // would be PlanNotFound
    }

    function test_BalanceDropAfterMint_NftUnaffected() public {
        _mintC(u[1], address(c));
        _mockBal(u[1], 0);
        assertEq(gen.ownerOf(1), u[1]);
        assertEq(gen.mintedId(u[1]), 1);
    }

    function test_MultipleAgentIds_StillOnePiece() public {
        _holder(u[1]); // second Agent ID
        assertEq(agent.balanceOf(u[1]), 2);
        _mintC(u[1], address(c));
        vm.prank(u[1]);
        vm.expectRevert(TontineGenesisII.AlreadyMinted.selector);
        gen.mintWithCircle(address(c));
    }

    // ---------- canMintBase ----------

    function test_CanMintBase_Eligible_ZeroAddress_AndPrecedence() public {
        (bool ok, uint8 r) = gen.canMintBase(u[1]);
        assertTrue(ok);
        assertEq(r, 0);
        (ok, r) = gen.canMintBase(address(0));
        assertFalse(ok);
        assertEq(r, 5);
        // 1 beats 2 beats 3 beats 4 beats 5 : start in the future with the end already "passed" cannot happen,
        // so check pairs that can coexist: sold out + already minted -> 3; already minted + no agent -> 4
        _mintC(u[1], address(c));
        _mockBal(u[1], 0);
        (ok, r) = gen.canMintBase(u[1]);
        assertEq(r, 4);
        _forceTotalMinted(gen, 200);
        (ok, r) = gen.canMintBase(u[1]);
        assertEq(r, 3);
    }

    function test_CanMintBase_MalformedAgentResponses_ReturnFive_NeverRevert() public {
        address w = u[1];
        bytes memory sel = abi.encodeWithSignature("balanceOf(address)", w);
        // empty
        vm.mockCall(address(agent), sel, "");
        (bool ok, uint8 r) = gen.canMintBase(w);
        assertFalse(ok);
        assertEq(r, 5, "empty");
        // 31 bytes
        vm.mockCall(address(agent), sel, new bytes(31));
        (ok, r) = gen.canMintBase(w);
        assertFalse(ok);
        assertEq(r, 5, "31 bytes");
        // revert
        vm.mockCallRevert(address(agent), sel, "boom");
        (ok, r) = gen.canMintBase(w);
        assertFalse(ok);
        assertEq(r, 5, "reverting");
        // revert with empty data
        vm.mockCallRevert(address(agent), sel, "");
        (ok, r) = gen.canMintBase(w);
        assertEq(r, 5, "reverting (empty)");
        // exactly 32 bytes, nonzero -> ok
        vm.mockCall(address(agent), sel, abi.encode(uint256(3)));
        (ok, r) = gen.canMintBase(w);
        assertTrue(ok);
        assertEq(r, 0);
        // longer than 32 bytes, first word nonzero -> ok; first word zero -> 5
        vm.mockCall(address(agent), sel, abi.encode(uint256(1), uint256(0)));
        (ok, r) = gen.canMintBase(w);
        assertTrue(ok);
        vm.mockCall(address(agent), sel, abi.encode(uint256(0), uint256(1)));
        (ok, r) = gen.canMintBase(w);
        assertFalse(ok);
        assertEq(r, 5);
    }

    function test_Mint_WithMalformedOrRevertingAgentId_Reverts_NothingMinted() public {
        address w = u[1];
        bytes memory sel = abi.encodeWithSignature("balanceOf(address)", w);
        vm.mockCall(address(agent), sel, "");
        vm.prank(w);
        vm.expectRevert();
        gen.mintWithCircle(address(c));
        vm.mockCall(address(agent), sel, new bytes(31));
        vm.prank(w);
        vm.expectRevert();
        gen.mintWithCircle(address(c));
        vm.mockCallRevert(address(agent), sel, "agent down");
        vm.prank(w);
        vm.expectRevert(bytes("agent down"));
        gen.mintWithCircle(address(c));
        assertEq(gen.totalMinted(), 0);
        assertFalse(gen.hasMinted(w));
    }

    // ---------- one per wallet vs transfers ----------

    function test_TransferAway_ThenAlreadyMinted_Circle() public {
        _mintC(u[1], address(c));
        vm.prank(u[1]);
        gen.transferFrom(u[1], u[9], 1);
        assertEq(gen.balanceOf(u[1]), 0, "holds none");
        assertEq(gen.mintedId(u[1]), 1, "record survives");
        assertTrue(gen.hasMinted(u[1]));
        vm.prank(u[1]);
        vm.expectRevert(TontineGenesisII.AlreadyMinted.selector);
        gen.mintWithCircle(address(c));
        (, uint8 r) = gen.canMintBase(u[1]);
        assertEq(r, 4);
    }

    function test_TransferAway_ThenAlreadyMinted_Plan() public {
        address p = _wallet("planner");
        uint256 id = _stackedPlan(p);
        _mintP(p, id);
        vm.prank(p);
        gen.transferFrom(p, u[9], 1);
        vm.prank(p);
        vm.expectRevert(TontineGenesisII.AlreadyMinted.selector);
        gen.mintWithPlan(id);
    }

    function test_RecipientWithOwnProof_CanStillMint_AndHoldsTwo() public {
        _mintC(u[1], address(c));
        vm.prank(u[1]);
        gen.transferFrom(u[1], u[2], 1);
        assertFalse(gen.hasMinted(u[2]), "receiving is not minting");
        assertEq(_mintC(u[2], address(c)), 2);
        assertEq(gen.balanceOf(u[2]), 2);
        assertEq(gen.ownerOf(1), u[2]);
        // holding two does not allow a third
        vm.prank(u[2]);
        vm.expectRevert(TontineGenesisII.AlreadyMinted.selector);
        gen.mintWithCircle(address(c));
    }

    function test_RecipientWithoutProof_StillCannotMint() public {
        _mintC(u[1], address(c));
        address r = _wallet("recipient");
        vm.prank(u[1]);
        gen.transferFrom(u[1], r, 1);
        vm.prank(r);
        vm.expectRevert(abi.encodeWithSelector(TontineGenesisII.NotCircleMember.selector, address(c)));
        gen.mintWithCircle(address(c));
    }

    function test_ApprovedOperatorTransfers_DoNotTouchMintRecord() public {
        _mintC(u[1], address(c));
        vm.prank(u[1]);
        gen.approve(u[9], 1);
        vm.prank(u[9]);
        gen.transferFrom(u[1], u[8], 1);
        assertEq(gen.ownerOf(1), u[8]);
        assertEq(gen.mintedId(u[1]), 1);
        assertEq(gen.mintedId(u[8]), 0);
        assertEq(gen.mintedId(u[9]), 0);
    }
}

// forge-lint: disable-end(unsafe-typecast, block-timestamp)
