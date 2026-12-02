// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console} from "forge-std/Script.sol";
import {ReputationRegistry} from "../ReputationRegistry.sol";
import {CircleFactory} from "../CircleFactory.sol";
import {MockAgentId} from "../mocks/MockAgentId.sol";
import {MockStable} from "../mocks/MockStable.sol";

/// @title Testnet deployment (BNB Smart Chain testnet, chain id 97) with MOCK contracts
/// @notice TEST ONLY. Deploys a mock Agent ID, two mock 18-decimal stablecoins, the registry and the
/// factory. Never use these mocks on mainnet. Mint test tokens and Agent IDs with the mocks' public
/// mint functions.
contract DeployCirclesTestnet is Script {
    /// @notice Deploys the mock environment and the real circle contracts.
    function run() external {
        require(block.chainid == 97, "wrong chain: expected BNB Smart Chain testnet (97)");
        uint16[] memory tiers = new uint16[](5);
        tiers[0] = 10000;
        tiers[1] = 7500;
        tiers[2] = 5000;
        tiers[3] = 3000;
        tiers[4] = 1500;

        vm.startBroadcast();
        (, address deployer,) = vm.readCallers();
        MockAgentId agent = new MockAgentId();
        MockStable usdc = new MockStable();
        MockStable usdt = new MockStable();
        address predictedFactory = vm.computeCreateAddress(deployer, vm.getNonce(deployer) + 1);
        ReputationRegistry registry = new ReputationRegistry(predictedFactory, tiers, 3);
        CircleFactory factory = new CircleFactory(address(agent), address(registry), address(usdc), address(usdt));
        vm.stopBroadcast();

        require(address(factory) == predictedFactory, "factory address mismatch");
        console.log("MockAgentId", address(agent));
        console.log("MockUSDC", address(usdc));
        console.log("MockUSDT", address(usdt));
        console.log("ReputationRegistry", address(registry));
        console.log("CircleFactory", address(factory));
    }
}
