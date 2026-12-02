// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {G2Base} from "./helpers/G2Base.sol";
import {G2FakeCircle} from "./helpers/G2Hostile.sol";
import {TontineGenesisII} from "../../TontineGenesisII.sol";
import {StackVault} from "../../StackVault.sol";
import {Circle} from "../../Circle.sol";

/// Fuzz: random ids, random wallet orders for the cap and one-per-wallet, arbitrary proof addresses and arbitrary
/// dependency responses (the diagnostic views must never revert).
contract G2FuzzTest is G2Base {
    Circle internal ca;
    Circle internal cb;
    address[] internal pool; // 24 circle members + 8 plan owners = 32 wallets with a genuine proof
    uint256[] internal poolPlan;
    address internal dummy;

    function setUp() public override {
        super.setUp();
        ca = _mk(12);
        cb = _mk(12);
        for (uint256 i; i < 12; ++i) {
            _join(ca, i);
            _join(cb, 12 + i);
        }
        for (uint256 i; i < 24; ++i) {
            pool.push(u[i]);
            poolPlan.push(0);
        }
        for (uint256 i; i < 8; ++i) {
            address w = _walletI(i + 1);
            pool.push(w);
            poolPlan.push(_stackedPlan(w));
        }
        dummy = address(new G2FakeCircle());
    }

    function _attempt(uint256 k) internal {
        vm.prank(pool[k]);
        if (k < 24) gen.mintWithCircle(k < 12 ? address(ca) : address(cb));
        else gen.mintWithPlan(poolPlan[k]);
    }

    // ---------- random wallet orders ----------

    function testFuzz_RandomOrders_CapAndOnePerWallet(uint256 seed, uint256 prefillRaw, uint256 attemptsRaw) public {
        uint256 prefill = bound(prefillRaw, 0, 199);
        uint256 attempts = bound(attemptsRaw, 1, 100);
        if (prefill != 0) _forceTotalMinted(gen, prefill); // state setup only; real 200 mints are in G2.Volume
        bool[32] memory done;
        uint256 expected = prefill;
        for (uint256 a; a < attempts; ++a) {
            uint256 k = uint256(keccak256(abi.encode(seed, a))) % 32;
            if (expected >= 200) {
                vm.expectRevert(TontineGenesisII.SoldOut.selector);
            } else if (done[k]) {
                vm.expectRevert(TontineGenesisII.AlreadyMinted.selector);
            }
            _attempt(k);
            if (expected < 200 && !done[k]) {
                done[k] = true;
                ++expected;
                assertEq(gen.mintedId(pool[k]), expected, "sequential id");
                assertEq(gen.ownerOf(expected), pool[k]);
                assertEq(gen.earnedBy(expected), k < 24 ? 1 : 2);
            }
            assertLe(gen.totalMinted(), 200);
        }
        assertEq(gen.totalMinted(), expected);
        // each wallet minted at most once
        uint256 holders;
        for (uint256 k; k < 32; ++k) {
            if (gen.mintedId(pool[k]) != 0) ++holders;
            assertEq(gen.balanceOf(pool[k]) <= 1, true);
        }
        assertEq(holders, expected - prefill);
    }

    function testFuzz_TransfersNeverReenableMinting(uint256 seed) public {
        uint256 k = seed % 24;
        _attempt(k);
        uint256 id = gen.mintedId(pool[k]);
        address to = pool[(k + 1) % 24];
        vm.prank(pool[k]);
        gen.transferFrom(pool[k], to, id);
        vm.expectRevert(TontineGenesisII.AlreadyMinted.selector);
        _attempt(k);
        assertEq(gen.mintedId(pool[k]), id);
        assertFalse(gen.hasMinted(to));
    }

    // ---------- ids ----------

    function testFuzz_PreviewInRange(uint256 idRaw) public view {
        uint256 id = bound(idRaw, 1, 200);
        string memory json = _j(gen.previewURI(id));
        assertEq(vm.parseJsonString(json, ".name"), string.concat("Tontine Genesis II #", vm.toString(id)));
        assertEq(vm.parseJsonString(json, ".description"), SENTENCE);
        assertEq(vm.parseJsonString(json, ".attributes[5].value"), string.concat(vm.toString(id), " of 200"));
        TontineGenesisII.Traits memory t = gen.traits(id);
        assertTrue(t.nodes >= 6 && t.nodes <= 12);
        assertTrue(t.palette < 5 && t.density < 3 && t.pose < 2 && t.highlight < t.nodes);
        assertEq(gen.previewURI(id), gen.previewURI(id), "deterministic");
    }

    function testFuzz_OutOfRangeIds_Revert(uint256 id) public {
        vm.assume(id == 0 || id > 200);
        vm.expectRevert(TontineGenesisII.InvalidToken.selector);
        gen.previewURI(id);
        vm.expectRevert(TontineGenesisII.InvalidToken.selector);
        gen.traits(id);
    }

    function testFuzz_TokenUri_UnmintedReverts(uint256 id) public {
        vm.expectRevert(abi.encodeWithSignature("ERC721NonexistentToken(uint256)", id));
        gen.tokenURI(id);
    }

    function testFuzz_DistinctIds_DistinctTraitsAndUris(uint256 aRaw, uint256 bRaw) public view {
        uint256 a = bound(aRaw, 1, 200);
        uint256 b = bound(bRaw, 1, 200);
        vm.assume(a != b);
        TontineGenesisII.Traits memory x = gen.traits(a);
        TontineGenesisII.Traits memory y = gen.traits(b);
        assertTrue(x.nodes != y.nodes || x.palette != y.palette || x.density != y.density || x.pose != y.pose);
        assertTrue(keccak256(bytes(gen.previewURI(a))) != keccak256(bytes(gen.previewURI(b))));
    }

    // ---------- proof inputs ----------

    function testFuzz_MintWithCircle_AnyNonFactoryAddress(address any) public {
        vm.assume(any != address(ca) && any != address(cb));
        vm.prank(u[0]);
        vm.expectRevert(abi.encodeWithSelector(TontineGenesisII.CircleNotFromFactory.selector, any));
        gen.mintWithCircle(any);
        (bool ok, uint8 r) = gen.checkCircleProof(u[0], any);
        assertFalse(ok);
        assertEq(r, 6);
    }

    function testFuzz_MintWithPlan_UnknownId(uint256 idRaw) public {
        uint256 id = bound(idRaw, vault.planCount() + 1, type(uint256).max);
        vm.prank(u[0]);
        vm.expectRevert(StackVault.PlanNotFound.selector);
        gen.mintWithPlan(id);
        (bool ok, uint8 r) = gen.checkPlanProof(u[0], id);
        assertFalse(ok);
        assertEq(r, 10);
    }

    function testFuzz_CircleProof_StructuredResponses(bool member, uint8 slot, uint128 bond, uint8 nr, uint128 owed, uint8 pn, uint8 flags)
        public
    {
        uint256[10] memory w;
        w[0] = member ? 1 : 0;
        w[1] = slot;
        w[2] = bond;
        w[3] = nr;
        w[4] = flags & 1;
        w[5] = (flags >> 1) & 1;
        w[6] = (flags >> 2) & 1;
        w[7] = owed;
        w[8] = (flags >> 3) & 1;
        w[9] = pn;
        vm.mockCall(address(factory), abi.encodeWithSignature("isCircle(address)", dummy), abi.encode(true));
        vm.mockCall(dummy, abi.encodeWithSignature("memberStatus(address)", u[0]), abi.encode(w));
        (bool ok, uint8 r) = gen.checkCircleProof(u[0], dummy);
        assertEq(ok, member);
        assertEq(r, member ? 0 : 7);
    }

    function testFuzz_CircleProof_ArbitraryBytes_NeverRevert(bytes memory factoryRet, bytes memory circleRet, bool fRevert, bool cRevert)
        public
    {
        if (fRevert) vm.mockCallRevert(address(factory), abi.encodeWithSignature("isCircle(address)", dummy), factoryRet);
        else vm.mockCall(address(factory), abi.encodeWithSignature("isCircle(address)", dummy), factoryRet);
        if (cRevert) vm.mockCallRevert(dummy, abi.encodeWithSignature("memberStatus(address)", u[0]), circleRet);
        else vm.mockCall(dummy, abi.encodeWithSignature("memberStatus(address)", u[0]), circleRet);
        (bool ok, uint8 r) = gen.checkCircleProof(u[0], dummy);
        assertTrue(r == 0 || r == 6 || r == 7 || r == 10, "reason in the documented set");
        assertEq(ok, r == 0);
        if (fRevert || factoryRet.length < 32) assertEq(r, 10);
        else if (ok) {
            assertGe(circleRet.length, 320);
            assertFalse(cRevert);
        }
    }

    function testFuzz_PlanProof_ArbitraryBytes_NeverRevert(bytes memory ret, bool doRevert) public {
        address w = _v6("plan-fuzz");
        if (doRevert) vm.mockCallRevert(address(vault), abi.encodeWithSignature("getPlan(uint256)", 9), ret);
        else vm.mockCall(address(vault), abi.encodeWithSignature("getPlan(uint256)", 9), ret);
        (bool ok, uint8 r) = gen.checkPlanProof(w, 9);
        assertTrue(r == 0 || r == 8 || r == 9 || r == 10, "reason in the documented set");
        assertEq(ok, r == 0);
        if (doRevert || ret.length < 224) assertEq(r, 10);
    }

    function testFuzz_PlanProof_Structured(address owner_, uint32 mi, uint16 bps, uint40 last, address token, uint128 rem, uint128 per)
        public
    {
        address w = _v6("plan-fuzz-2");
        uint256[7] memory words;
        words[0] = uint256(uint160(owner_));
        words[1] = mi;
        words[2] = bps;
        words[3] = last;
        words[4] = uint256(uint160(token));
        words[5] = rem;
        words[6] = per;
        vm.mockCall(address(vault), abi.encodeWithSignature("getPlan(uint256)", 9), abi.encode(words));
        (bool ok, uint8 r) = gen.checkPlanProof(w, 9);
        if (owner_ != w) assertEq(r, 8);
        else if (last == 0) assertEq(r, 9);
        else assertEq(r, 0);
        assertEq(ok, r == 0);
    }

    function testFuzz_CanMintBase_AnyAgentResponse_NeverReverts(bytes memory ret, bool doRevert) public {
        bytes memory sel = abi.encodeWithSignature("balanceOf(address)", u[3]);
        if (doRevert) vm.mockCallRevert(address(agent), sel, ret);
        else vm.mockCall(address(agent), sel, ret);
        (bool ok, uint8 r) = gen.canMintBase(u[3]);
        assertTrue(r == 0 || r == 5);
        assertEq(ok, r == 0);
        if (doRevert || ret.length < 32) assertEq(r, 5);
        else assertEq(ok, abi.decode(ret, (uint256)) != 0);
    }
}

// forge-lint: disable-end(unsafe-typecast, block-timestamp)
