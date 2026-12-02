// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console} from "forge-std/Script.sol";
import {ReputationRegistry} from "../ReputationRegistry.sol";
import {CircleFactory} from "../CircleFactory.sol";

/// @title Mainnet deployment of the circle system (BNB Smart Chain, chain id 56)
/// @notice Deploys ReputationRegistry then CircleFactory. Neither contract has an owner, so no
/// ownership step or whitelist step follows. The signer comes from the command line (keystore or
/// hardware wallet); no key is stored in this file or in env vars.
/// @dev The registry needs the factory address at construction, so the factory address is
/// precomputed from the deployer's nonce and asserted after deployment. Review every constant.
contract DeployCircles is Script {
    /// @notice Agent ID ERC-721 (soulbound) on BNB Smart Chain mainnet.
    address internal constant AGENT_ID = 0x60B9262456dE011F7d15a54CdD8c48bAaa8B022F;
    /// @notice USDC on BNB Smart Chain (18 decimals).
    address internal constant USDC = 0x8AC76a51cc950d9822D68b83fE1Ad97B32Cd580d;
    /// @notice USDT on BNB Smart Chain (18 decimals).
    address internal constant USDT = 0x55d398326f99059fF775485246999027B3197955;
    /// @notice Minimum circle size that earns reputation credit. Chosen: 2 (every circle earns credit).
    /// @dev The smallest circle has 3 members and the registry accepts 3..12, so "2" is deployed as 3,
    /// which has exactly the same effect: all circles earn credit.
    uint8 internal constant MIN_CREDIT_MEMBERS = 3;

    /// @notice Deploys registry and factory and checks the wiring.
    function run() external returns (ReputationRegistry registry, CircleFactory factory) {
        require(block.chainid == 56, "wrong chain: expected BNB Smart Chain mainnet (56)");
        require(AGENT_ID.code.length > 0 && USDC.code.length > 0 && USDT.code.length > 0, "dependency has no code");

        // Tier table: index = completed circles (capped at the last index), value = bond share in bps.
        uint16[] memory tiers = new uint16[](5);
        tiers[0] = 10000;
        tiers[1] = 7500;
        tiers[2] = 5000;
        tiers[3] = 3000;
        tiers[4] = 1500;

        vm.startBroadcast();
        (, address deployer,) = vm.readCallers();
        address predictedFactory = vm.computeCreateAddress(deployer, vm.getNonce(deployer) + 1);
        registry = new ReputationRegistry(predictedFactory, tiers, MIN_CREDIT_MEMBERS);
        factory = new CircleFactory(AGENT_ID, address(registry), USDC, USDT);
        vm.stopBroadcast();

        require(address(factory) == predictedFactory, "factory address mismatch");
        console.log("ReputationRegistry", address(registry));
        console.log("CircleFactory", address(factory));
    }
}
