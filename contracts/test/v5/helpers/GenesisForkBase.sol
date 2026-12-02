// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {GenesisUtil} from "./GenesisUtil.sol";
import {TontineGenesis} from "../../../TontineGenesis.sol";

/// BSC mainnet fork fixture with the REAL Agent ID. Skips cleanly (vm.skip) when the RPC is unreachable.
/// Wallets are keccak-derived (NOT makeAddr: those addresses can carry EIP-7702 code on BSC).
abstract contract GenesisForkBase is GenesisUtil {
    address internal constant AGENT = 0x60B9262456dE011F7d15a54CdD8c48bAaa8B022F;

    /// Hard-coded recent BSC block = latest at (re-)pin time (136_270_470) minus 50, so a public (non-archive)
    /// node still serves its state. To re-pin when the node prunes it:
    ///   cast block-number --rpc-url https://bsc-rpc.publicnode.com   # then subtract ~50
    uint256 internal constant PINNED_BLOCK = 136_270_420;

    TontineGenesis internal gen;
    bool internal forkReady;

    function setUp() public virtual {
        string memory url = vm.envOr("BSC_RPC_URL", string("https://bsc-rpc.publicnode.com"));
        try vm.createSelectFork(url, vm.envOr("BSC_FORK_BLOCK", PINNED_BLOCK)) returns (uint256) {}
        catch {
            vm.skip(true);
            return;
        }
        forkReady = true;
        assertGt(AGENT.code.length, 0, "real Agent ID has code on the fork");
        gen = new TontineGenesis(AGENT, 0, 0);
    }

    function _mockHolder(address a, uint256 n) internal {
        vm.mockCall(AGENT, abi.encodeWithSignature("balanceOf(address)", a), abi.encode(n));
    }
}
