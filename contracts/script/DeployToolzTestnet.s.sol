// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console} from "forge-std/Script.sol";
import {Toolz} from "../Toolz.sol";

/// @title Testnet deployment of Toolz (BNB Smart Chain testnet, chain id 97): TEST ONLY
/// @notice Uses the testnet CircleFactory. The testnet has no StackVault by default, so the vault address
/// must be supplied as the env var TOOLZ_VAULT (a testnet vault you deployed). Never use these settings on mainnet.
/// @dev The image is read from assets/toolz.webp (made by `bun run toolz:image`).
contract DeployToolzTestnet is Script {
    /// @notice The testnet CircleFactory deployed by DeployCirclesTestnet.
    address internal constant FACTORY = 0x6b3d66bF55d2A8A6D4DF12342eeAA9102e01cD14;

    /// @notice Deploys the collection open immediately, with no end time.
    function run() external returns (Toolz toolz) {
        require(block.chainid == 97, "wrong chain: expected BNB Smart Chain testnet (97)");
        address vault = vm.envAddress("TOOLZ_VAULT");
        require(FACTORY.code.length > 0 && vault.code.length > 0, "dependency has no code");
        string memory mime = vm.envOr("TOOLZ_MIME", string("image/webp"));
        bytes memory image = vm.readFileBinary("assets/toolz.webp");
        require(image.length > 0 && image.length <= 32000, "image missing or larger than 32000 bytes");

        vm.startBroadcast();
        toolz = new Toolz(FACTORY, vault, 0, 0, mime, image);
        vm.stopBroadcast();

        console.log("Toolz (testnet)", address(toolz));
    }
}
