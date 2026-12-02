// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console} from "forge-std/Script.sol";
import {TontineGenesisII} from "../TontineGenesisII.sol";

/// @title Mainnet deployment of Tontine Genesis II (BNB Smart Chain, chain id 56)
/// @notice Deploys the 200-piece collection. It has no owner, so no step follows the deployment.
/// The signer comes from the command line (keystore or hardware wallet); no key is stored in this file.
/// @dev Optional env settings, read at run time and fixed forever in the contract:
/// GENESIS_START (unix seconds, default 0 = opens when deployed) and GENESIS_END (unix seconds, default 0 = no end).
contract DeployGenesisII is Script {
    /// @notice Agent ID ERC-721 (soulbound) on BNB Smart Chain mainnet.
    address internal constant AGENT_ID = 0x60B9262456dE011F7d15a54CdD8c48bAaa8B022F;
    /// @notice The deployed Tontine CircleFactory (mainnet).
    address internal constant FACTORY = 0x36A9BcF687899a82BAe5DE66F0F9e985349fE637;
    /// @notice The deployed Tontine StackVault (mainnet).
    address internal constant VAULT = 0xDc54783B854A029F7E3a8e78C48b799D6a4Cd3c8;

    /// @notice Deploys the collection and prints its address.
    function run() external returns (TontineGenesisII genesis) {
        require(block.chainid == 56, "wrong chain: expected BNB Smart Chain mainnet (56)");
        require(AGENT_ID.code.length > 0 && FACTORY.code.length > 0 && VAULT.code.length > 0, "dependency has no code");
        uint64 start = uint64(vm.envOr("GENESIS_START", uint256(0)));
        uint64 end = uint64(vm.envOr("GENESIS_END", uint256(0)));

        vm.startBroadcast();
        genesis = new TontineGenesisII(AGENT_ID, FACTORY, VAULT, start, end);
        vm.stopBroadcast();

        console.log("TontineGenesisII", address(genesis));
        console.log("opens at", uint256(genesis.START_TIME()));
        console.log("closes at (0 = never)", uint256(genesis.END_TIME()));
    }
}
