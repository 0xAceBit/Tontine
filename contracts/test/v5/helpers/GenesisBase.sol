// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {GenesisUtil} from "./GenesisUtil.sol";
import {TontineGenesis} from "../../../TontineGenesis.sol";
import {MockAgentId} from "../../../mocks/MockAgentId.sol";

/// In-process fixture: MockAgentId as the Agent ID, collection open immediately (start = deployment, no end).
abstract contract GenesisBase is GenesisUtil {
    uint64 internal constant T0 = 1_000_000;

    MockAgentId internal agent;
    TontineGenesis internal gen;
    uint256 internal agentSeq;

    function setUp() public virtual {
        vm.warp(T0);
        agent = new MockAgentId();
        gen = new TontineGenesis(address(agent), 0, 0);
    }

    /// Gives `w` one Agent ID in the mock.
    function _holder(address w) internal {
        agent.mint(w, ++agentSeq);
    }

    function _mintOn(TontineGenesis g, address w) internal returns (uint256 id) {
        vm.prank(w);
        g.mint();
        id = g.mintedId(w);
    }

    /// Mints as `w` (which must hold an Agent ID) and returns the id.
    function _mintAs(address w) internal returns (uint256) {
        return _mintOn(gen, w);
    }

    /// Mints wallets _wi(1).._wi(n), each given an Agent ID; ids come out 1..n.
    function _mintN(uint256 n) internal {
        for (uint256 i = 1; i <= n; ++i) {
            address w = _wi(i);
            _holder(w);
            assertEq(_mintAs(w), i);
        }
    }

    function _deployAt(uint64 start, uint64 end) internal returns (TontineGenesis) {
        return new TontineGenesis(address(agent), start, end);
    }
}
