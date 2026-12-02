// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {GenesisBase} from "./helpers/GenesisBase.sol";
import {TontineGenesis} from "../../TontineGenesis.sol";

contract GenesisDeployTest is GenesisBase {
    function test_Constructor_ZeroAddress_Reverts() public {
        vm.expectRevert(TontineGenesis.ZeroAddress.selector);
        new TontineGenesis(address(0), 0, 0);
    }

    function test_Constructor_AgentIdWithoutCode_Reverts() public {
        address eoa = _w("plain-eoa");
        assertEq(eoa.code.length, 0);
        vm.expectRevert(abi.encodeWithSelector(TontineGenesis.AgentIdHasNoCode.selector, eoa));
        new TontineGenesis(eoa, 0, 0);
    }

    function test_Constructor_EndEqualToStart_Reverts() public {
        uint64 s = T0 + 10;
        vm.expectRevert(abi.encodeWithSelector(TontineGenesis.InvalidSchedule.selector, s, s));
        new TontineGenesis(address(agent), s, s);
    }

    function test_Constructor_EndBeforeStart_Reverts() public {
        uint64 s = T0 + 10;
        vm.expectRevert(abi.encodeWithSelector(TontineGenesis.InvalidSchedule.selector, s, s - 1));
        new TontineGenesis(address(agent), s, s - 1);
    }

    function test_Constructor_ZeroStartMeansDeploymentTime_EndNotAfterIt_Reverts() public {
        // start 0 -> effective start = block.timestamp, so end == now and end < now are both invalid.
        vm.expectRevert(abi.encodeWithSelector(TontineGenesis.InvalidSchedule.selector, T0, T0));
        new TontineGenesis(address(agent), 0, T0);
        vm.expectRevert(abi.encodeWithSelector(TontineGenesis.InvalidSchedule.selector, T0, T0 - 1));
        new TontineGenesis(address(agent), 0, T0 - 1);
    }

    function test_Constructor_EndOneSecondAfterStart_Ok() public {
        TontineGenesis g = new TontineGenesis(address(agent), T0 + 10, T0 + 11);
        assertEq(g.START_TIME(), T0 + 10);
        assertEq(g.END_TIME(), T0 + 11);
    }

    function test_Constructor_StartZeroIsDeploymentTime() public {
        vm.warp(T0 + 12345);
        TontineGenesis g = new TontineGenesis(address(agent), 0, 0);
        assertEq(g.START_TIME(), T0 + 12345);
        assertEq(g.END_TIME(), 0, "zero end means no closing time");
        (bool ok, uint8 reason) = g.canMint(_w("x"));
        assertFalse(ok);
        assertEq(reason, 5, "open immediately: only eligibility blocks");
    }

    function test_Constructor_StartZeroWithFutureEnd_Ok() public {
        TontineGenesis g = new TontineGenesis(address(agent), 0, T0 + 1);
        assertEq(g.START_TIME(), T0);
        assertEq(g.END_TIME(), T0 + 1);
    }

    function test_Constructor_PastStartIsKept() public {
        TontineGenesis g = new TontineGenesis(address(agent), 5, 0);
        assertEq(g.START_TIME(), 5);
    }

    function test_Getters_AfterDeploy() public view {
        assertEq(address(gen.AGENT_ID()), address(agent));
        assertEq(gen.START_TIME(), T0);
        assertEq(gen.END_TIME(), 0);
        assertEq(gen.MAX_SUPPLY(), 50);
        assertEq(gen.FOUNDING_SUPPLY(), 25);
        assertEq(gen.totalMinted(), 0);
        assertEq(gen.name(), "Tontine Genesis");
        assertEq(gen.symbol(), "TGEN");
        assertEq(gen.balanceOf(_w("anyone")), 0);
        assertFalse(gen.hasMinted(_w("anyone")));
        assertEq(gen.mintedId(_w("anyone")), 0);
    }

    function testFuzz_Constructor_ScheduleValidity(uint64 start, uint64 end) public {
        uint64 effective = start == 0 ? T0 : start;
        if (end != 0 && end <= effective) {
            vm.expectRevert(abi.encodeWithSelector(TontineGenesis.InvalidSchedule.selector, effective, end));
            new TontineGenesis(address(agent), start, end);
        } else {
            TontineGenesis g = new TontineGenesis(address(agent), start, end);
            assertEq(g.START_TIME(), effective);
            assertEq(g.END_TIME(), end);
        }
    }
}
