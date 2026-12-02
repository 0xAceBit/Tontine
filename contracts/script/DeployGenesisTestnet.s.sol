// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console} from "forge-std/Script.sol";
import {TontineGenesis} from "../TontineGenesis.sol";

/// @title Testnet deployment of Tontine Genesis (BNB Smart Chain testnet, chain id 97): TEST ONLY
/// @notice Uses the MockAgentId that the testnet circle deployment created. Never use it on mainnet.
contract DeployGenesisTestnet is Script {
    /// @notice The mock Agent ID deployed by DeployCirclesTestnet.
    address internal constant MOCK_AGENT_ID = 0xf10a842037c61c894Febc5cE8FC97ffAd4531A68;

    /// @notice Deploys the collection open immediately, with no end time.
    function run() external returns (TontineGenesis genesis) {
        require(block.chainid == 97, "wrong chain: expected BNB Smart Chain testnet (97)");
        require(MOCK_AGENT_ID.code.length > 0, "mock Agent ID has no code");

        vm.startBroadcast();
        genesis = new TontineGenesis(MOCK_AGENT_ID, 0, 0);
        vm.stopBroadcast();

        console.log("TontineGenesis (testnet)", address(genesis));
    }
}
