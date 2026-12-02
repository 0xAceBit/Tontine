// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console} from "forge-std/Script.sol";
import {TontineGenesis} from "../TontineGenesis.sol";

/// @title Mainnet deployment of Tontine Genesis (BNB Smart Chain, chain id 56)
/// @notice Deploys the 50-piece collection. The contract has no owner, so no step follows the deployment.
/// The signer comes from the command line (keystore or hardware wallet); no key is stored in this file.
/// @dev Optional env settings, read at run time and fixed forever in the contract:
/// GENESIS_START (unix seconds, default 0 = opens when deployed) and GENESIS_END (unix seconds, default 0 = no end).
contract DeployGenesis is Script {
    /// @notice Agent ID ERC-721 (soulbound) on BNB Smart Chain mainnet.
    address internal constant AGENT_ID = 0x60B9262456dE011F7d15a54CdD8c48bAaa8B022F;

    /// @notice Deploys the collection and prints its address.
    function run() external returns (TontineGenesis genesis) {
        require(block.chainid == 56, "wrong chain: expected BNB Smart Chain mainnet (56)");
        require(AGENT_ID.code.length > 0, "Agent ID has no code");
        uint64 start = uint64(vm.envOr("GENESIS_START", uint256(0)));
        uint64 end = uint64(vm.envOr("GENESIS_END", uint256(0)));

        vm.startBroadcast();
        genesis = new TontineGenesis(AGENT_ID, start, end);
        vm.stopBroadcast();

        console.log("TontineGenesis", address(genesis));
        console.log("opens at", uint256(genesis.START_TIME()));
        console.log("closes at (0 = never)", uint256(genesis.END_TIME()));
    }
}
