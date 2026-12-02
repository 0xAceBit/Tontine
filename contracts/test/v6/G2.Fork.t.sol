// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {console} from "forge-std/console.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {G2ForkBase} from "./helpers/G2ForkBase.sol";
import {G2FakeCircle} from "./helpers/G2Hostile.sol";
import {TontineGenesisII} from "../../TontineGenesisII.sol";
import {Circle} from "../../Circle.sol";
import {CircleFactory} from "../../CircleFactory.sol";
import {StackVault} from "../../StackVault.sol";

interface IRealAgentId {
    function balanceOf(address who) external view returns (uint256);
}

/// BSC mainnet fork against the REAL factory, vault, Agent ID, USDT and PancakeSwap router.
contract G2ForkTest is G2ForkBase {
    uint256 internal constant TOTAL = 10_000e18;
    uint256 internal constant PER = 1_000e18;
    uint256 internal constant CONTRIB = 100e18;

    CircleFactory internal factory = CircleFactory(REAL_FACTORY);
    StackVault internal vault = StackVault(payable(REAL_VAULT));

    // ---------- helpers ----------

    function _wallet(string memory label) internal returns (address w) {
        w = _v6(label);
        assertEq(w.code.length, 0, "plain EOA");
        _mockHolder(w, 1);
        deal(USDT, w, 1_000_000e18);
    }

    function _newCircle(address creator, uint8 n) internal returns (Circle c) {
        vm.prank(creator);
        c = Circle(factory.createCircle(USDT, CONTRIB, n, 7 days, 2 days));
        assertTrue(factory.isCircle(address(c)), "registered by the real factory");
    }

    /// Joins with EXACTLY the required bond approved.
    function _join(Circle c, address w) internal {
        uint256 bond = c.requiredBond(w);
        assertGt(bond, 0);
        vm.startPrank(w);
        IERC20(USDT).approve(address(c), bond);
        c.join();
        vm.stopPrank();
        assertTrue(c.memberStatus(w).isMember);
    }

    function _stackedPlan(address w) internal returns (uint256 id) {
        id = _plan(w);
        (uint256 amountIn, uint256 quoted, uint256 floorOut) = vault.previewStack(id, 50);
        assertEq(amountIn, PER);
        assertGt(quoted, 0);
        assertGt(floorOut, 0);
        uint256 bnb0 = w.balance;
        vm.prank(w);
        vault.stack(id, 50, floorOut, block.timestamp + 1 hours);
        assertGe(w.balance - bnb0, floorOut, "real swap paid BNB to the owner");
        assertGt(vault.getPlan(id).lastStackedAt, 0);
    }

    function _plan(address w) internal returns (uint256 id) {
        vm.startPrank(w);
        IERC20(USDT).approve(address(vault), TOTAL);
        id = vault.createPlan(USDT, TOTAL, PER, 1 days, 100);
        vm.stopPrank();
    }

    // ---------- deployment against the real dependencies ----------

    function test_Fork_DeploysAgainstRealContracts() public view {
        assertEq(address(gen.AGENT_ID()), AGENT);
        assertEq(address(gen.FACTORY()), REAL_FACTORY);
        assertEq(address(gen.VAULT()), REAL_VAULT);
        assertEq(gen.START_TIME(), block.timestamp);
        assertEq(gen.totalMinted(), 0);
        assertFalse(factory.isCircle(address(0xdead)));
        assertFalse(factory.isCircle(REAL_VAULT));
    }

    // ---------- circles ----------

    function test_Fork_RealCircle_JoinedWallet_MintsOnce() public {
        address creator = _v6("creator");
        address member = _wallet("member-1");
        Circle c = _newCircle(creator, 5);
        _join(c, member);
        assertFalse(c.started(), "still open: that is enough to qualify");
        (bool ok, uint8 r) = gen.checkCircleProof(member, address(c));
        assertTrue(ok);
        assertEq(r, 0);
        vm.expectEmit(true, true, false, true, address(gen));
        emit TontineGenesisII.Minted(member, 1, 1);
        vm.prank(member);
        gen.mintWithCircle(address(c));
        assertEq(gen.ownerOf(1), member);
        assertEq(gen.earnedBy(1), 1);
        vm.prank(member);
        vm.expectRevert(TontineGenesisII.AlreadyMinted.selector);
        gen.mintWithCircle(address(c));
        assertTrue(_has(_j(gen.tokenURI(1)), "Circle member"));
    }

    function test_Fork_RealCircle_StartedCircleMember_Mints() public {
        Circle c = _newCircle(_v6("creator"), 3);
        address a = _wallet("m-a");
        address b = _wallet("m-b");
        address d = _wallet("m-c");
        _join(c, a);
        _join(c, b);
        _join(c, d);
        assertTrue(c.started());
        vm.prank(b);
        gen.mintWithCircle(address(c));
        assertEq(gen.ownerOf(1), b);
    }

    function test_Fork_RealCircle_CreatorWhoNeverJoined_And_Outsider_AndLeaver() public {
        address creator = _wallet("creator-no-join");
        address other = _wallet("other-member");
        address leaver = _wallet("leaver");
        address outsider = _wallet("outsider");
        Circle c = _newCircle(creator, 5);
        _join(c, other);
        _join(c, leaver);
        vm.prank(leaver);
        c.leave();
        address[3] memory no = [creator, outsider, leaver];
        for (uint256 i; i < 3; ++i) {
            vm.prank(no[i]);
            vm.expectRevert(abi.encodeWithSelector(TontineGenesisII.NotCircleMember.selector, address(c)));
            gen.mintWithCircle(address(c));
            (bool ok, uint8 r) = gen.checkCircleProof(no[i], address(c));
            assertFalse(ok);
            assertEq(r, 7);
        }
        vm.prank(other);
        gen.mintWithCircle(address(c));
        assertEq(gen.totalMinted(), 1);
    }

    function test_Fork_NotFromFactory_Rejected() public {
        address w = _wallet("prober");
        address fake = address(new G2FakeCircle());
        address[5] memory bad = [fake, _v6("eoa"), address(0), REAL_VAULT, AGENT];
        for (uint256 i; i < bad.length; ++i) {
            vm.prank(w);
            vm.expectRevert(abi.encodeWithSelector(TontineGenesisII.CircleNotFromFactory.selector, bad[i]));
            gen.mintWithCircle(bad[i]);
            (bool ok, uint8 r) = gen.checkCircleProof(w, bad[i]);
            assertFalse(ok);
            assertEq(r, 6);
        }
    }

    // ---------- plans ----------

    function test_Fork_RealPlan_StackedThroughPancake_Mints() public {
        address alice = _wallet("alice-planner");
        assertEq(alice.balance, 0);
        uint256 id = _stackedPlan(alice);
        (bool ok, uint8 r) = gen.checkPlanProof(alice, id);
        assertTrue(ok);
        assertEq(r, 0);
        vm.expectEmit(true, true, false, true, address(gen));
        emit TontineGenesisII.Minted(alice, 1, 2);
        vm.prank(alice);
        gen.mintWithPlan(id);
        assertEq(gen.ownerOf(1), alice);
        assertEq(gen.earnedBy(1), 2);
        assertTrue(_has(_j(gen.tokenURI(1)), "Stack purchase"));
        console.log("router used for the real stack:", ROUTER);
    }

    function test_Fork_RealPlan_WithoutPurchase_Fails() public {
        address bob = _wallet("bob-planner");
        uint256 id = _plan(bob);
        assertEq(vault.getPlan(id).lastStackedAt, 0);
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(TontineGenesisII.NoPurchaseYet.selector, id));
        gen.mintWithPlan(id);
        (bool ok, uint8 r) = gen.checkPlanProof(bob, id);
        assertFalse(ok);
        assertEq(r, 9);
        assertEq(gen.totalMinted(), 0);
    }

    function test_Fork_RealPlan_NotOwner_AndUnknownPlan() public {
        address owner_ = _wallet("plan-owner");
        address thief = _wallet("plan-thief");
        uint256 id = _stackedPlan(owner_);
        vm.prank(thief);
        vm.expectRevert(abi.encodeWithSelector(TontineGenesisII.NotPlanOwner.selector, id));
        gen.mintWithPlan(id);
        (bool ok, uint8 r) = gen.checkPlanProof(thief, id);
        assertFalse(ok);
        assertEq(r, 8);
        uint256 unknown = vault.planCount() + 1;
        vm.prank(thief);
        vm.expectRevert(StackVault.PlanNotFound.selector);
        gen.mintWithPlan(unknown);
        (ok, r) = gen.checkPlanProof(thief, unknown);
        assertFalse(ok);
        assertEq(r, 10);
    }

    // ---------- Agent ID ----------

    function test_Fork_FreshWallet_RealZeroBalance_NoAgentId() public {
        address fresh = _v6("fork-fresh-wallet");
        assertEq(IRealAgentId(AGENT).balanceOf(fresh), 0, "real Agent ID: a fresh wallet holds none");
        (bool ok, uint8 r) = gen.canMintBase(fresh);
        assertFalse(ok);
        assertEq(r, 5);
        vm.prank(fresh);
        vm.expectRevert(TontineGenesisII.NoAgentId.selector);
        gen.mintWithCircle(address(0));
        vm.prank(fresh);
        vm.expectRevert(TontineGenesisII.NoAgentId.selector);
        gen.mintWithPlan(1);
        assertEq(gen.totalMinted(), 0);
    }

    function test_Fork_MockedAgentBalanceZero_Rejects() public {
        address w = _wallet("mocked-zero");
        _mockHolder(w, 0);
        (bool ok, uint8 r) = gen.canMintBase(w);
        assertFalse(ok);
        assertEq(r, 5);
    }

    // ---------- printed output (run with -vv | tee /tmp/genesis2-preview.log) ----------

    function test_Fork_PrintPreviews() public view {
        uint256[5] memory ids = [uint256(1), 2, 105, 106, 200];
        for (uint256 i; i < ids.length; ++i) {
            console.log("previewURI id:", ids[i]);
            console.log(gen.previewURI(ids[i]));
        }
        console.log("contractURI:");
        console.log(gen.contractURI());
    }
}

// forge-lint: disable-end(unsafe-typecast, block-timestamp)
