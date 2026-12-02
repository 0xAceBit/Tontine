// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {G2Base} from "./helpers/G2Base.sol";
import {TontineGenesisII} from "../../TontineGenesisII.sol";
import {Circle} from "../../Circle.sol";

/// Constructor, getters, ERC-165 and the no-admin / non-payable surface.
contract G2DeployTest is G2Base {
    function test_Getters() public view {
        assertEq(gen.name(), "Tontine Genesis II");
        assertEq(gen.symbol(), "TGEN2");
        assertEq(gen.MAX_SUPPLY(), 200);
        assertEq(address(gen.AGENT_ID()), address(agent));
        assertEq(address(gen.FACTORY()), address(factory));
        assertEq(address(gen.VAULT()), address(vault));
        assertEq(gen.END_TIME(), 0);
        assertEq(gen.totalMinted(), 0);
    }

    function test_StartTimeZero_MeansDeploymentTime() public {
        vm.warp(1_800_000_123);
        TontineGenesisII g = _deployAt(0, 0);
        assertEq(g.START_TIME(), 1_800_000_123);
        assertEq(gen.START_TIME(), 1_700_000_000, "setUp deployment time");
    }

    function test_ExplicitSchedule_Stored() public {
        TontineGenesisII g = _deployAt(1_700_000_100, 1_700_000_200);
        assertEq(g.START_TIME(), 1_700_000_100);
        assertEq(g.END_TIME(), 1_700_000_200);
    }

    function test_StartInThePast_Allowed() public {
        TontineGenesisII g = _deployAt(5, 0);
        assertEq(g.START_TIME(), 5);
    }

    // ---------- dependency validation ----------

    function test_Revert_ZeroAgentId() public {
        vm.expectRevert(TontineGenesisII.ZeroAddress.selector);
        new TontineGenesisII(address(0), address(factory), address(vault), 0, 0);
    }

    function test_Revert_ZeroFactory() public {
        vm.expectRevert(TontineGenesisII.ZeroAddress.selector);
        new TontineGenesisII(address(agent), address(0), address(vault), 0, 0);
    }

    function test_Revert_ZeroVault() public {
        vm.expectRevert(TontineGenesisII.ZeroAddress.selector);
        new TontineGenesisII(address(agent), address(factory), address(0), 0, 0);
    }

    function test_Revert_NoCodeAgentId() public {
        address eoa = _v6("eoa-agent");
        vm.expectRevert(abi.encodeWithSelector(TontineGenesisII.DependencyHasNoCode.selector, eoa));
        new TontineGenesisII(eoa, address(factory), address(vault), 0, 0);
    }

    function test_Revert_NoCodeFactory() public {
        address eoa = _v6("eoa-factory");
        vm.expectRevert(abi.encodeWithSelector(TontineGenesisII.DependencyHasNoCode.selector, eoa));
        new TontineGenesisII(address(agent), eoa, address(vault), 0, 0);
    }

    function test_Revert_NoCodeVault() public {
        address eoa = _v6("eoa-vault");
        vm.expectRevert(abi.encodeWithSelector(TontineGenesisII.DependencyHasNoCode.selector, eoa));
        new TontineGenesisII(address(agent), address(factory), eoa, 0, 0);
    }

    function test_Revert_ZeroCheckedBeforeNoCode() public {
        // agent has no code but factory is zero: agent's check runs first
        address eoa = _v6("eoa-first");
        vm.expectRevert(abi.encodeWithSelector(TontineGenesisII.DependencyHasNoCode.selector, eoa));
        new TontineGenesisII(eoa, address(0), address(vault), 0, 0);
    }

    // ---------- schedule validation ----------

    function test_Revert_EndEqualsStart() public {
        vm.expectRevert(abi.encodeWithSelector(TontineGenesisII.InvalidSchedule.selector, uint64(100), uint64(100)));
        _deployAt(100, 100);
    }

    function test_Revert_EndBeforeStart() public {
        vm.expectRevert(abi.encodeWithSelector(TontineGenesisII.InvalidSchedule.selector, uint64(100), uint64(99)));
        _deployAt(100, 99);
    }

    function test_EndOneAfterStart_Ok() public {
        TontineGenesisII g = _deployAt(100, 101);
        assertEq(g.END_TIME(), 101);
    }

    function test_Revert_StartZero_EndNotAfterDeploymentTime() public {
        uint64 nowTs = uint64(block.timestamp);
        vm.expectRevert(abi.encodeWithSelector(TontineGenesisII.InvalidSchedule.selector, nowTs, nowTs));
        _deployAt(0, nowTs);
        vm.expectRevert(abi.encodeWithSelector(TontineGenesisII.InvalidSchedule.selector, nowTs, nowTs - 1));
        _deployAt(0, nowTs - 1);
        TontineGenesisII g = _deployAt(0, nowTs + 1);
        assertEq(g.START_TIME(), nowTs);
    }

    function testFuzz_Schedule(uint64 s, uint64 e) public {
        uint64 start = s == 0 ? uint64(block.timestamp) : s;
        if (e != 0 && e <= start) {
            vm.expectRevert(abi.encodeWithSelector(TontineGenesisII.InvalidSchedule.selector, start, e));
            _deployAt(s, e);
        } else {
            TontineGenesisII g = _deployAt(s, e);
            assertEq(g.START_TIME(), start);
            assertEq(g.END_TIME(), e);
        }
    }

    // ---------- ERC-165 ----------

    function test_Erc165() public view {
        assertTrue(gen.supportsInterface(0x01ffc9a7), "ERC165");
        assertTrue(gen.supportsInterface(0x80ac58cd), "ERC721");
        assertTrue(gen.supportsInterface(0x5b5e139f), "ERC721Metadata");
        assertFalse(gen.supportsInterface(0xffffffff), "invalid id");
        assertFalse(gen.supportsInterface(0x2a55205a), "no ERC2981 royalties");
        assertFalse(gen.supportsInterface(0x780e9d63), "no enumerable");
    }

    // ---------- surface ----------

    function test_NoAdminSelectors() public {
        string[16] memory sigs = [
            "owner()",
            "admin()",
            "pause()",
            "unpause()",
            "paused()",
            "withdraw()",
            "setPrice(uint256)",
            "setBaseURI(string)",
            "upgradeTo(address)",
            "upgradeToAndCall(address,bytes)",
            "royaltyInfo(uint256,uint256)",
            "transferOwnership(address)",
            "renounceOwnership()",
            "mint()",
            "setStartTime(uint64)",
            "burn(uint256)"
        ];
        for (uint256 i; i < sigs.length; ++i) {
            assertFalse(_present(address(gen), sigs[i]), string.concat("unexpected selector: ", sigs[i]));
        }
        // sanity: the probe does see real functions
        assertTrue(_present(address(gen), "totalMinted()"));
        assertTrue(_present(address(gen), "mintWithCircle(address)"));
    }

    function test_NoReceiveNoFallback() public {
        vm.deal(address(this), 10 ether);
        (bool ok,) = address(gen).call{value: 1 ether}("");
        assertFalse(ok, "plain send rejected");
        (ok,) = address(gen).call{value: 1 ether}(hex"deadbeef");
        assertFalse(ok, "unknown selector with value rejected");
        (ok,) = address(gen).call(hex"deadbeef");
        assertFalse(ok, "unknown selector rejected");
        assertEq(address(gen).balance, 0);
    }

    function test_MintFunctions_NonPayable() public {
        address w = _wallet("payable-minter");
        Circle c = Circle(_mkOpenWith(w));
        uint256 planId = _stackedPlan(w);
        vm.deal(w, 1 ether);
        vm.prank(w);
        (bool ok,) = address(gen).call{value: 1}(abi.encodeCall(TontineGenesisII.mintWithCircle, (address(c))));
        assertFalse(ok, "mintWithCircle rejects value");
        vm.prank(w);
        (ok,) = address(gen).call{value: 1}(abi.encodeCall(TontineGenesisII.mintWithPlan, (planId)));
        assertFalse(ok, "mintWithPlan rejects value");
        assertEq(address(gen).balance, 0);
        assertEq(w.balance, 1 ether);
        assertEq(gen.totalMinted(), 0);
        // and both still work with zero value
        assertEq(_mintC(w, address(c)), 1);
    }

    function _mkOpenWith(address w) internal returns (address) {
        Circle c = _mk(12);
        _joinW(c, w);
        return address(c);
    }
}

// forge-lint: disable-end(unsafe-typecast, block-timestamp)
