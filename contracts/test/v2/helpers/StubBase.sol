// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {Test} from "forge-std/Test.sol";
import {Circle} from "../../../Circle.sol";
import {MockStable} from "../../../mocks/MockStable.sol";
import {MockAgentId} from "../../../mocks/MockAgentId.sol";
import {StubRegistry} from "./StubRegistry.sol";

/// Fixture for a Circle deployed DIRECTLY against a StubRegistry (no factory), so registry behaviour is scripted.
/// 3 members, factor 10000 by default; set `stub.setFactor` BEFORE joining to get a discounted bond.
abstract contract StubBase is Test {
    uint256 internal constant C = 100e18;
    uint32 internal constant D = 7 days;
    uint32 internal constant G = 2 days;

    MockAgentId internal agent;
    MockStable internal tok;
    StubRegistry internal stub;
    address[] internal u;

    function setUp() public virtual {
        vm.warp(1_700_000_000);
        agent = new MockAgentId();
        tok = new MockStable();
        stub = new StubRegistry();
        for (uint256 i; i < 12; ++i) {
            address a = makeAddr(string.concat("s", vm.toString(i)));
            u.push(a);
            agent.mint(a, 500 + i);
            tok.mint(a, 1_000_000e18);
        }
    }

    function _direct(uint8 n) internal returns (Circle) {
        return new Circle(
            Circle.Config(address(agent), address(stub), address(tok), uint128(C), n, D, G, bytes32(0), address(this))
        );
    }

    function _joinN(Circle ci, uint256 n) internal {
        for (uint256 i; i < n; ++i) {
            uint256 bond = ci.requiredBond(u[i]);
            vm.startPrank(u[i]);
            tok.approve(address(ci), bond);
            ci.join();
            vm.stopPrank();
        }
    }

    function _pay(Circle ci, uint256 i) internal {
        vm.startPrank(u[i]);
        tok.approve(address(ci), C);
        ci.contribute();
        vm.stopPrank();
    }

    function _repay(Circle ci, uint256 i) internal {
        uint128 owed = ci.memberStatus(u[i]).owed;
        vm.startPrank(u[i]);
        tok.approve(address(ci), owed);
        ci.repayShortfall();
        vm.stopPrank();
    }

    function _dl(Circle ci, uint256 r) internal view returns (uint256) {
        return uint256(ci.startTime()) + (r + 1) * D + G;
    }

    /// Low-level call with an explicit gas limit; returns (ok, revert selector).
    function _callGas(address target, bytes memory data, uint256 gasLimit) internal returns (bool ok, bytes4 sel) {
        bytes memory ret;
        (ok, ret) = target.call{gas: gasLimit}(data);
        sel = ret.length >= 4 ? bytes4(ret) : bytes4(0);
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
