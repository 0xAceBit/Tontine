// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {G2Util} from "./G2Util.sol";
import {TontineGenesisII} from "../../../TontineGenesisII.sol";

/// BSC mainnet fork fixture against the REAL deployed factory, vault and Agent ID. Skips cleanly (vm.skip) when
/// the RPC is unreachable. Wallets are keccak-derived (NOT makeAddr: those addresses can carry EIP-7702 code on BSC).
abstract contract G2ForkBase is G2Util {
    address internal constant REAL_FACTORY = 0x36A9BcF687899a82BAe5DE66F0F9e985349fE637;
    address internal constant REAL_VAULT = 0xDc54783B854A029F7E3a8e78C48b799D6a4Cd3c8;
    address internal constant AGENT = 0x60B9262456dE011F7d15a54CdD8c48bAaa8B022F;
    address internal constant USDT = 0x55d398326f99059fF775485246999027B3197955;
    address internal constant ROUTER = 0x10ED43C718714eb63d5aA57B78B54704E256024E;

    /// Hard-coded recent BSC block = latest at (re-)pin time (136_579_740) minus 50, so a public (non-archive)
    /// node still serves its state. To re-pin when the node prunes it:
    ///   cast block-number --rpc-url https://bsc-rpc.publicnode.com   # then subtract ~50
    uint256 internal constant BSC_FORK_BLOCK = 136_579_690;

    TontineGenesisII internal gen;
    bool internal forkReady;

    function setUp() public virtual {
        string memory url = vm.envOr("BSC_RPC_URL", string("https://bsc-rpc.publicnode.com"));
        try vm.createSelectFork(url, vm.envOr("BSC_FORK_BLOCK", BSC_FORK_BLOCK)) returns (uint256) {}
        catch {
            vm.skip(true);
            return;
        }
        forkReady = true;
        assertGt(AGENT.code.length, 0, "real Agent ID has code on the fork");
        assertGt(REAL_FACTORY.code.length, 0, "real factory has code on the fork");
        assertGt(REAL_VAULT.code.length, 0, "real vault has code on the fork");
        gen = new TontineGenesisII(AGENT, REAL_FACTORY, REAL_VAULT, 0, 0);
    }

    /// Mocks the REAL Agent ID balance of a synthetic wallet (seen by the collection AND by real circles).
    function _mockHolder(address a, uint256 n) internal {
        vm.mockCall(AGENT, abi.encodeWithSignature("balanceOf(address)", a), abi.encode(n));
    }
}

// forge-lint: disable-end(unsafe-typecast, block-timestamp)
