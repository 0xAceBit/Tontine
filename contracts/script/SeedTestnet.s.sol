// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console} from "forge-std/Script.sol";
import {MockAgentId} from "../mocks/MockAgentId.sol";
import {MockStable} from "../mocks/MockStable.sol";

/// @title Testnet seeding (BNB Smart Chain testnet, chain id 97): TEST ONLY
/// @notice Gives each wallet in the WALLETS list a mock Agent ID and 10,000 of each mock stablecoin, in one
/// broadcast (one keystore password prompt). It only works with the mock contracts from DeployCirclesTestnet.
/// @dev WALLETS is a comma-separated list of addresses, for example
/// `WALLETS=0xabc...,0xdef... forge script contracts/script/SeedTestnet.s.sol --rpc-url ... --account deployer --sender <YOU> --broadcast`.
/// Wallets that already hold an Agent ID are not given a second one.
contract SeedTestnet is Script {
    MockAgentId internal constant AGENT = MockAgentId(0xf10a842037c61c894Febc5cE8FC97ffAd4531A68);
    MockStable internal constant USDC = MockStable(0x36A9BcF687899a82BAe5DE66F0F9e985349fE637);
    MockStable internal constant USDT = MockStable(0xDc54783B854A029F7E3a8e78C48b799D6a4Cd3c8);
    uint256 internal constant AMOUNT = 10_000 ether;

    /// @notice Mints a mock Agent ID and test tokens to every wallet in WALLETS.
    function run() external {
        require(block.chainid == 97, "wrong chain: expected BNB Smart Chain testnet (97)");
        address[] memory wallets = vm.envAddress("WALLETS", ",");
        require(wallets.length > 0 && wallets.length <= 20, "WALLETS must list 1 to 20 addresses");

        vm.startBroadcast();
        for (uint256 i = 0; i < wallets.length; i++) {
            address w = wallets[i];
            if (AGENT.balanceOf(w) == 0) {
                AGENT.mint(w, uint256(keccak256(abi.encode("tontine-testnet-agent-id", w))));
            }
            USDC.mint(w, AMOUNT);
            USDT.mint(w, AMOUNT);
            console.log("seeded", w);
        }
        vm.stopBroadcast();
    }
}
