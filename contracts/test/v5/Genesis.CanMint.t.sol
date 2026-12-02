// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {GenesisBase} from "./helpers/GenesisBase.sol";
import {TontineGenesis} from "../../TontineGenesis.sol";

/// canMint reason codes: 0 ok, 1 not started, 2 ended, 3 sold out, 4 already minted, 5 no Agent ID / unavailable.
contract GenesisCanMintTest is GenesisBase {
    function _expect(TontineGenesis g, address who, bool ok, uint8 reason) internal view {
        (bool o, uint8 r) = g.canMint(who);
        assertEq(o, ok, "ok flag");
        assertEq(r, reason, "reason");
    }

    function test_CanMint_0_Eligible() public {
        address a = _w("alice");
        _holder(a);
        _expect(gen, a, true, 0);
    }

    function test_CanMint_1_NotStarted_PrecedesNoAgentId() public {
        TontineGenesis g = _deployAt(T0 + 100, T0 + 200);
        address a = _w("alice");
        _holder(a);
        _expect(g, a, false, 1);
        _expect(g, _w("no-id"), false, 1);
        _expect(g, address(0), false, 1);
        vm.warp(T0 + 100);
        _expect(g, a, true, 0);
    }

    function test_CanMint_2_Ended_PrecedesSoldOutAlreadyMintedNoId() public {
        TontineGenesis g = _deployAt(0, T0 + 50);
        for (uint256 i = 1; i <= 50; ++i) {
            address w = _wi(i);
            _holder(w);
            _mintOn(g, w);
        }
        _expect(g, _wi(1), false, 3); // inside window: sold out
        vm.warp(T0 + 50);
        _expect(g, _wi(1), false, 3); // exactly at end is still inside
        vm.warp(T0 + 51);
        _expect(g, _wi(1), false, 2); // already minted + sold out + ended -> ended
        _expect(g, _w("no-id"), false, 2);
        _expect(g, address(0), false, 2);
    }

    function test_CanMint_2_Ended_NoMintsYet() public {
        TontineGenesis g = _deployAt(0, T0 + 50);
        address a = _w("alice");
        _holder(a);
        vm.warp(T0 + 51);
        _expect(g, a, false, 2);
    }

    function test_CanMint_3_SoldOut_PrecedesAlreadyMintedAndNoId() public {
        _mintN(50);
        _expect(gen, _wi(50), false, 3);
        _expect(gen, _w("no-id"), false, 3);
        address fresh = _w("fresh-holder");
        _holder(fresh);
        _expect(gen, fresh, false, 3);
    }

    function test_CanMint_4_AlreadyMinted_PrecedesNoAgentId() public {
        address a = _w("alice");
        _holder(a);
        _mintAs(a);
        _expect(gen, a, false, 4);
        // even if its Agent ID response drops to 0 afterwards
        vm.mockCall(address(agent), abi.encodeWithSignature("balanceOf(address)", a), abi.encode(uint256(0)));
        _expect(gen, a, false, 4);
        // and after transferring the NFT away
        address b = _w("bob");
        vm.prank(a);
        gen.transferFrom(a, b, 1);
        _expect(gen, a, false, 4);
    }

    function test_CanMint_5_NoAgentId() public view {
        _expect(gen, _w("no-id"), false, 5);
    }

    function test_CanMint_5_ZeroAddress() public view {
        _expect(gen, address(0), false, 5);
    }

    function test_CanMint_5_MockedZeroBalance() public {
        address a = _w("alice");
        _holder(a);
        vm.mockCall(address(agent), abi.encodeWithSignature("balanceOf(address)", a), abi.encode(uint256(0)));
        _expect(gen, a, false, 5);
    }

    function test_CanMint_MockedLargeBalance_Eligible() public {
        address a = _w("alice");
        vm.mockCall(address(agent), abi.encodeWithSignature("balanceOf(address)", a), abi.encode(type(uint256).max));
        _expect(gen, a, true, 0);
    }

    // ---------- malformed / failing Agent ID responses ----------

    function test_CanMint_EmptyReturnData_FailsClosed() public {
        address a = _w("alice");
        vm.mockCall(address(agent), abi.encodeWithSignature("balanceOf(address)", a), hex"");
        _expect(gen, a, false, 5);
    }

    function test_CanMint_31ByteReturnData_FailsClosed() public {
        address a = _w("alice");
        bytes memory short = new bytes(31);
        for (uint256 i; i < 31; ++i) short[i] = 0xff;
        vm.mockCall(address(agent), abi.encodeWithSignature("balanceOf(address)", a), short);
        _expect(gen, a, false, 5);
    }

    function test_CanMint_RevertingAgent_FailsClosed() public {
        address a = _w("alice");
        vm.mockCallRevert(address(agent), abi.encodeWithSignature("balanceOf(address)", a), "boom");
        _expect(gen, a, false, 5);
    }

    function test_CanMint_RevertingAgentWithEmptyData_FailsClosed() public {
        address a = _w("alice");
        vm.mockCallRevert(address(agent), abi.encodeWithSignature("balanceOf(address)", a), hex"");
        _expect(gen, a, false, 5);
    }

    function test_CanMint_Longer64ByteReturnData_UsesFirstWord() public {
        address a = _w("alice");
        vm.mockCall(address(agent), abi.encodeWithSignature("balanceOf(address)", a), abi.encode(uint256(2), uint256(0)));
        _expect(gen, a, true, 0);
    }

    function test_Mint_EmptyReturnData_FailsClosed_NoStateChange() public {
        address a = _w("alice");
        vm.mockCall(address(agent), abi.encodeWithSignature("balanceOf(address)", a), hex"");
        _assertMintFailsClosed(a);
    }

    function test_Mint_31ByteReturnData_FailsClosed_NoStateChange() public {
        address a = _w("alice");
        vm.mockCall(address(agent), abi.encodeWithSignature("balanceOf(address)", a), new bytes(31));
        _assertMintFailsClosed(a);
    }

    function test_Mint_RevertingAgent_FailsClosed_NoStateChange() public {
        address a = _w("alice");
        _holder(a);
        vm.mockCallRevert(address(agent), abi.encodeWithSignature("balanceOf(address)", a), "boom");
        _assertMintFailsClosed(a);
    }

    function _assertMintFailsClosed(address a) internal {
        vm.prank(a);
        vm.expectRevert();
        gen.mint();
        assertEq(gen.totalMinted(), 0);
        assertEq(gen.mintedId(a), 0);
        assertFalse(gen.hasMinted(a));
        assertEq(gen.balanceOf(a), 0);
    }

    function test_CanMint_AgreesWithMint_AtBoundaries() public {
        TontineGenesis g = _deployAt(T0 + 10, T0 + 20);
        address a = _w("alice");
        _holder(a);
        uint64[4] memory ts = [T0 + 9, T0 + 10, T0 + 20, T0 + 21];
        bool[4] memory expectOk = [false, true, true, false];
        for (uint256 i; i < 4; ++i) {
            uint256 snap = vm.snapshotState();
            vm.warp(ts[i]);
            (bool ok,) = g.canMint(a);
            assertEq(ok, expectOk[i]);
            vm.prank(a);
            try g.mint() {
                assertTrue(expectOk[i]);
            } catch {
                assertFalse(expectOk[i]);
            }
            vm.revertToState(snap);
        }
    }
}
