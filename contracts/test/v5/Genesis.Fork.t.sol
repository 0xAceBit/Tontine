// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {GenesisForkBase} from "./helpers/GenesisForkBase.sol";
import {TontineGenesis} from "../../TontineGenesis.sol";

interface IRealAgentId {
    function balanceOf(address who) external view returns (uint256);
}

/// Against the REAL Agent ID on a BSC mainnet fork. No fuzz/invariant here (every call is a network read).
contract GenesisForkTest is GenesisForkBase {
    function test_Fork_Deploys_AgainstRealAgentId() public view {
        assertEq(address(gen.AGENT_ID()), AGENT);
        assertEq(gen.START_TIME(), block.timestamp);
        assertEq(gen.totalMinted(), 0);
    }

    function test_Fork_FreshWallet_RealZeroBalance_CannotMint() public {
        address fresh = _w("fork-fresh-wallet");
        assertEq(fresh.code.length, 0, "plain EOA");
        assertEq(IRealAgentId(AGENT).balanceOf(fresh), 0, "real Agent ID: fresh wallet holds none");
        (bool ok, uint8 reason) = gen.canMint(fresh);
        assertFalse(ok);
        assertEq(reason, 5);
        vm.prank(fresh);
        vm.expectRevert(TontineGenesis.NoAgentId.selector);
        gen.mint();
        assertEq(gen.totalMinted(), 0);
        assertFalse(gen.hasMinted(fresh));
    }

    function test_Fork_MockedHolder_MintsOnce_NotTwice() public {
        address a = _w("fork-holder");
        assertEq(a.code.length, 0, "plain EOA");
        _mockHolder(a, 1);
        (bool ok, uint8 reason) = gen.canMint(a);
        assertTrue(ok);
        assertEq(reason, 0);

        vm.expectEmit(true, true, false, true, address(gen));
        emit TontineGenesis.Minted(a, 1);
        vm.prank(a);
        gen.mint();
        assertEq(gen.ownerOf(1), a);
        assertEq(gen.mintedId(a), 1);

        vm.prank(a);
        vm.expectRevert(TontineGenesis.AlreadyMinted.selector);
        gen.mint();
        (ok, reason) = gen.canMint(a);
        assertFalse(ok);
        assertEq(reason, 4);
        assertEq(gen.totalMinted(), 1);
    }

    function test_Fork_MockedHolder_ThenBalanceDropsToZero_StillAlreadyMinted() public {
        address a = _w("fork-holder-2");
        _mockHolder(a, 1);
        vm.prank(a);
        gen.mint();
        _mockHolder(a, 0);
        (bool ok, uint8 reason) = gen.canMint(a);
        assertFalse(ok);
        assertEq(reason, 4);
    }

    function test_Fork_OtherWalletUnaffectedByMockedHolder() public {
        address a = _w("fork-holder-3");
        address b = _w("fork-other");
        _mockHolder(a, 1);
        vm.prank(b);
        vm.expectRevert(TontineGenesis.NoAgentId.selector);
        gen.mint();
        vm.prank(a);
        gen.mint();
        vm.prank(b);
        vm.expectRevert(TontineGenesis.NoAgentId.selector);
        gen.mint();
    }

    function test_Fork_ZeroAddress_ReasonFive() public view {
        (bool ok, uint8 reason) = gen.canMint(address(0));
        assertFalse(ok);
        assertEq(reason, 5);
    }

    function test_Fork_TokenUriWorksOnFork() public {
        address a = _w("fork-holder-4");
        _mockHolder(a, 1);
        vm.prank(a);
        gen.mint();
        assertEq(gen.tokenURI(1), gen.previewURI(1));
        assertEq(vm.parseJsonString(_json(gen.tokenURI(1)), ".name"), "Tontine Genesis #1");
    }
}
