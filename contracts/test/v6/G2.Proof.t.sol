// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {G2Base} from "./helpers/G2Base.sol";
import {G2FakeCircle} from "./helpers/G2Hostile.sol";
import {TontineGenesisII} from "../../TontineGenesisII.sol";
import {Circle} from "../../Circle.sol";

/// checkCircleProof (codes 0, 6, 7, 10) and checkPlanProof (codes 0, 8, 9, 10): real answers, then malformed,
/// short and reverting dependency responses injected with vm.mockCall / vm.mockCallRevert. Never reverts.
contract G2ProofTest is G2Base {
    Circle internal c;
    address internal dummy; // an address with code that we mock as a "factory circle"

    function setUp() public override {
        super.setUp();
        c = _mk(12);
        _join(c, 1);
        dummy = address(new G2FakeCircle());
    }

    function _isCircleCall(address a) internal pure returns (bytes memory) {
        return abi.encodeWithSignature("isCircle(address)", a);
    }

    function _msCall(address who) internal pure returns (bytes memory) {
        return abi.encodeWithSignature("memberStatus(address)", who);
    }

    function _planCall(uint256 id) internal pure returns (bytes memory) {
        return abi.encodeWithSignature("getPlan(uint256)", id);
    }

    function _expectCircle(address who, address circle, bool okWant, uint8 reasonWant, string memory tag) internal view {
        (bool ok, uint8 r) = gen.checkCircleProof(who, circle);
        assertEq(ok, okWant, tag);
        assertEq(r, reasonWant, tag);
    }

    function _expectPlan(address who, uint256 id, bool okWant, uint8 reasonWant, string memory tag) internal view {
        (bool ok, uint8 r) = gen.checkPlanProof(who, id);
        assertEq(ok, okWant, tag);
        assertEq(r, reasonWant, tag);
    }

    // ---------- checkCircleProof: real dependencies ----------

    function test_CircleProof_Real_Ok_NotMember_NotFromFactory() public {
        _expectCircle(u[1], address(c), true, 0, "member");
        _expectCircle(u[2], address(c), false, 7, "non-member");
        _expectCircle(u[0], address(c), false, 7, "creator who did not join");
        _expectCircle(u[1], dummy, false, 6, "hand-made");
        _expectCircle(u[1], address(0), false, 6, "zero");
        _expectCircle(u[1], _v6("eoa"), false, 6, "eoa");
        _expectCircle(u[1], address(vault), false, 6, "vault");
        // does not apply the common checks: a wallet with no Agent ID still gets 0 for a real seat
        _leaveW(c, u[1]);
        _expectCircle(u[1], address(c), false, 7, "left");
        _join(c, 1);
        _mockBal(u[1], 0);
        _expectCircle(u[1], address(c), true, 0, "no common checks");
    }

    // ---------- checkCircleProof: factory misbehaviour ----------

    function test_CircleProof_FactoryRevert_Short_Noncanonical() public {
        bytes memory call_ = _isCircleCall(dummy);
        vm.mockCallRevert(address(factory), call_, "factory down");
        _expectCircle(u[1], dummy, false, 10, "factory reverts");
        vm.mockCallRevert(address(factory), call_, "");
        _expectCircle(u[1], dummy, false, 10, "factory reverts empty");
        vm.mockCall(address(factory), call_, "");
        _expectCircle(u[1], dummy, false, 10, "factory returns empty");
        vm.mockCall(address(factory), call_, new bytes(31));
        _expectCircle(u[1], dummy, false, 10, "factory returns 31 bytes");
        vm.mockCall(address(factory), call_, abi.encode(uint256(2)));
        _expectCircle(u[1], dummy, false, 10, "factory returns 2");
        vm.mockCall(address(factory), call_, abi.encode(type(uint256).max));
        _expectCircle(u[1], dummy, false, 10, "factory returns max");
        vm.mockCall(address(factory), call_, abi.encode(uint256(0)));
        _expectCircle(u[1], dummy, false, 6, "factory says no");
    }

    // ---------- checkCircleProof: circle misbehaviour (factory says yes) ----------

    function _factoryYes() internal {
        vm.mockCall(address(factory), _isCircleCall(dummy), abi.encode(uint256(1)));
    }

    function _status(uint256 w0, uint256 w1, uint256 w2, uint256 w3, uint256 w4) internal pure returns (bytes memory) {
        return abi.encode(w0, w1, w2, w3, w4, uint256(0), uint256(0), uint256(0), uint256(0), uint256(0));
    }

    function test_CircleProof_CircleShort_Revert_Empty_Eoa() public {
        _factoryYes();
        bytes memory ms = _msCall(u[1]);
        vm.mockCall(dummy, ms, new bytes(9 * 32));
        _expectCircle(u[1], dummy, false, 10, "9 words");
        vm.mockCall(dummy, ms, new bytes(10 * 32 - 1));
        _expectCircle(u[1], dummy, false, 10, "319 bytes");
        vm.mockCall(dummy, ms, "");
        _expectCircle(u[1], dummy, false, 10, "empty");
        vm.mockCallRevert(dummy, ms, "member lookup down");
        _expectCircle(u[1], dummy, false, 10, "reverts");
        vm.mockCallRevert(dummy, ms, "");
        _expectCircle(u[1], dummy, false, 10, "reverts empty");
        // a factory-registered "circle" without code (staticcall to an EOA succeeds with empty returndata)
        address eoa = _v6("registered-eoa");
        vm.mockCall(address(factory), _isCircleCall(eoa), abi.encode(uint256(1)));
        _expectCircle(u[1], eoa, false, 10, "registered address has no code");
    }

    function test_CircleProof_ExactTenWords_MemberAndNonMember() public {
        _factoryYes();
        bytes memory ms = _msCall(u[1]);
        vm.mockCall(dummy, ms, new bytes(10 * 32)); // all zero -> not a member
        _expectCircle(u[1], dummy, false, 7, "zero struct");
        vm.mockCall(dummy, ms, _status(1, 0, 0, 0, 0));
        _expectCircle(u[1], dummy, true, 0, "member");
        vm.mockCall(dummy, ms, _status(1, 255, type(uint128).max, 255, 1));
        _expectCircle(u[1], dummy, true, 0, "max-width canonical fields");
    }

    function test_CircleProof_LongerResponse_StillDecodesFirstTenWords() public {
        _factoryYes();
        bytes memory ms = _msCall(u[1]);
        vm.mockCall(dummy, ms, abi.encodePacked(_status(1, 0, 0, 0, 0), uint256(77)));
        _expectCircle(u[1], dummy, true, 0, "11 words");
        vm.mockCall(dummy, ms, abi.encodePacked(_status(0, 0, 0, 0, 0), uint256(1)));
        _expectCircle(u[1], dummy, false, 7, "11 words, not member");
    }

    function test_CircleProof_EachNoncanonicalField_Is10_NeverRevert() public {
        _factoryYes();
        bytes memory ms = _msCall(u[1]);
        // limits[i]: largest valid value of word i
        uint256[10] memory lim = [uint256(1), 255, type(uint128).max, 255, 1, 1, 1, type(uint128).max, 1, 255];
        for (uint256 i; i < 10; ++i) {
            uint256[10] memory w;
            w[0] = 1;
            w[i] = lim[i] + 1; // first invalid value (word 0 becomes 2)
            vm.mockCall(dummy, ms, abi.encode(w));
            _expectCircle(u[1], dummy, false, 10, string.concat("word ", vm.toString(i), " too wide"));
            w[i] = type(uint256).max;
            vm.mockCall(dummy, ms, abi.encode(w));
            _expectCircle(u[1], dummy, false, 10, string.concat("word ", vm.toString(i), " max"));
            // noncanonical even when the wallet looks like a non-member
            w[0] = i == 0 ? 2 : 0;
            if (i != 0) w[i] = lim[i] + 1;
            vm.mockCall(dummy, ms, abi.encode(w));
            _expectCircle(u[1], dummy, false, 10, string.concat("word ", vm.toString(i), " beats non-member"));
        }
    }

    function test_CircleProof_NeverRevertsOnGarbage() public {
        _factoryYes();
        bytes memory ms = _msCall(u[1]);
        vm.mockCall(dummy, ms, hex"08c379a0");
        _expectCircle(u[1], dummy, false, 10, "error selector as success data");
        vm.mockCall(dummy, ms, abi.encodePacked(bytes32(uint256(2)), new bytes(300)));
        _expectCircle(u[1], dummy, false, 10, "word0 = 2");
    }

    // ---------- checkPlanProof ----------

    function test_PlanProof_Real_Ok_NotOwner_NoPurchase_Unknown() public {
        address w = _wallet("planner");
        address o = _wallet("other");
        uint256 stacked = _stackedPlan(w);
        uint256 fresh = _plan(w);
        _expectPlan(w, stacked, true, 0, "stacked");
        _expectPlan(o, stacked, false, 8, "someone else's");
        _expectPlan(w, fresh, false, 9, "no purchase");
        _expectPlan(o, fresh, false, 8, "not owner beats no purchase");
        _expectPlan(w, 0, false, 10, "id 0");
        _expectPlan(w, 99, false, 10, "unknown id");
        _expectPlan(w, type(uint256).max, false, 10, "max id");
    }

    function test_PlanProof_VaultMisbehaviour_Is10() public {
        address w = _v6("pw");
        bytes memory call_ = _planCall(5);
        vm.mockCallRevert(address(vault), call_, "vault down");
        _expectPlan(w, 5, false, 10, "reverts");
        vm.mockCallRevert(address(vault), call_, "");
        _expectPlan(w, 5, false, 10, "reverts empty");
        vm.mockCall(address(vault), call_, "");
        _expectPlan(w, 5, false, 10, "empty");
        vm.mockCall(address(vault), call_, new bytes(31));
        _expectPlan(w, 5, false, 10, "31 bytes");
        vm.mockCall(address(vault), call_, new bytes(6 * 32));
        _expectPlan(w, 5, false, 10, "6 words");
        vm.mockCall(address(vault), call_, new bytes(7 * 32 - 1));
        _expectPlan(w, 5, false, 10, "223 bytes");
    }

    function _plan7(address owner_, uint256 last) internal pure returns (bytes memory) {
        return abi.encode(uint256(uint160(owner_)), uint256(1 days), uint256(100), last, uint256(1), uint256(5), uint256(1));
    }

    function test_PlanProof_ExactSevenWords_Codes() public {
        address w = _v6("pw");
        bytes memory call_ = _planCall(5);
        vm.mockCall(address(vault), call_, _plan7(w, 1));
        _expectPlan(w, 5, true, 0, "ok");
        vm.mockCall(address(vault), call_, _plan7(w, 0));
        _expectPlan(w, 5, false, 9, "no purchase");
        vm.mockCall(address(vault), call_, _plan7(_v6("x"), 1));
        _expectPlan(w, 5, false, 8, "wrong owner");
        vm.mockCall(address(vault), call_, _plan7(_v6("x"), 0));
        _expectPlan(w, 5, false, 8, "wrong owner beats no purchase");
        vm.mockCall(address(vault), call_, abi.encodePacked(_plan7(w, 1), uint256(9)));
        _expectPlan(w, 5, true, 0, "8 words");
        // the zero owner: who == address(0) is not special-cased, equality is what matters
        vm.mockCall(address(vault), call_, _plan7(address(0), 1));
        _expectPlan(address(0), 5, true, 0, "zero owner equals zero wallet");
        _expectPlan(w, 5, false, 8, "zero owner vs real wallet");
    }

    function test_PlanProof_EachNoncanonicalField_Is10() public {
        address w = _v6("pw");
        bytes memory call_ = _planCall(5);
        uint256[7] memory lim = [
            uint256(type(uint160).max),
            uint256(type(uint32).max),
            uint256(type(uint16).max),
            uint256(type(uint40).max),
            uint256(type(uint160).max),
            uint256(type(uint128).max),
            uint256(type(uint128).max)
        ];
        for (uint256 i; i < 7; ++i) {
            uint256[7] memory words;
            words[0] = uint256(uint160(w));
            words[3] = 1;
            words[i] = lim[i] + 1;
            vm.mockCall(address(vault), call_, abi.encode(words));
            _expectPlan(w, 5, false, 10, string.concat("word ", vm.toString(i), " too wide"));
            words[i] = type(uint256).max;
            vm.mockCall(address(vault), call_, abi.encode(words));
            _expectPlan(w, 5, false, 10, string.concat("word ", vm.toString(i), " max"));
            // maximum VALID width still decodes
            words[0] = uint256(uint160(w));
            words[3] = 1;
            words[i] = lim[i];
            if (i == 0) words[0] = lim[0]; // owner = 0xffff..ff: valid width, simply not `w`
            vm.mockCall(address(vault), call_, abi.encode(words));
            (bool ok, uint8 r) = gen.checkPlanProof(w, 5);
            assertEq(ok, i != 0, "max valid width decodes");
            assertEq(r, i == 0 ? 8 : 0);
        }
    }

    // ---------- the proof views agree with the mint paths ----------

    function test_ProofViews_AgreeWithMint() public {
        (bool ok, uint8 r) = gen.checkCircleProof(u[1], address(c));
        assertTrue(ok);
        assertEq(r, 0);
        assertEq(_mintC(u[1], address(c)), 1);
        (ok, r) = gen.checkCircleProof(u[2], address(c));
        assertFalse(ok);
        assertEq(r, 7);
        vm.prank(u[2]);
        vm.expectRevert(abi.encodeWithSelector(TontineGenesisII.NotCircleMember.selector, address(c)));
        gen.mintWithCircle(address(c));
    }
}

// forge-lint: disable-end(unsafe-typecast, block-timestamp)
