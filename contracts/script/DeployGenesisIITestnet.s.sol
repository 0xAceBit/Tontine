// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console} from "forge-std/Script.sol";
import {TontineGenesisII} from "../TontineGenesisII.sol";

/// @title Testnet deployment of Tontine Genesis II (BNB Smart Chain testnet, chain id 97): TEST ONLY
/// @notice Uses the testnet mock Agent ID and the testnet CircleFactory. The testnet has no StackVault, so
/// the vault address must be supplied as the env var GENESIS_VAULT (any contract with code, for example
/// a testnet vault you deployed). Never use these settings on mainnet.
contract DeployGenesisIITestnet is Script {
    /// @notice The mock Agent ID deployed by DeployCirclesTestnet.
    address internal constant MOCK_AGENT_ID = 0xf10a842037c61c894Febc5cE8FC97ffAd4531A68;
    /// @notice The testnet CircleFactory deployed by DeployCirclesTestnet.
    address internal constant FACTORY = 0x6b3d66bF55d2A8A6D4DF12342eeAA9102e01cD14;

    /// @notice Deploys the collection open immediately, with no end time.
    function run() external returns (TontineGenesisII genesis) {
        require(block.chainid == 97, "wrong chain: expected BNB Smart Chain testnet (97)");
        address vault = vm.envAddress("GENESIS_VAULT");
        require(MOCK_AGENT_ID.code.length > 0 && FACTORY.code.length > 0 && vault.code.length > 0, "dependency has no code");

        vm.startBroadcast();
        genesis = new TontineGenesisII(MOCK_AGENT_ID, FACTORY, vault, 0, 0);
        vm.stopBroadcast();

        console.log("TontineGenesisII (testnet)", address(genesis));
    }
}
