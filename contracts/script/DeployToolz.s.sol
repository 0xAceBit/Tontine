// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console} from "forge-std/Script.sol";
import {Toolz} from "../Toolz.sol";

/// @title Mainnet deployment of Toolz (BNB Smart Chain, chain id 56)
/// @notice Deploys the 66-piece collection with its image stored onchain. It has no owner, so no step follows.
/// The signer comes from the command line (keystore or hardware wallet); no key is stored in this file.
/// @dev The image is read from assets/toolz.webp (made by `bun run toolz:image`). Optional env settings, fixed
/// forever in the contract: TOOLZ_START (unix seconds, default 0 = opens when deployed), TOOLZ_END (unix seconds,
/// default 0 = no end) and TOOLZ_MIME (default image/webp; image/png and image/jpeg also work).
contract DeployToolz is Script {
    /// @notice The deployed Torntine CircleFactory (mainnet).
    address internal constant FACTORY = 0x36A9BcF687899a82BAe5DE66F0F9e985349fE637;
    /// @notice The deployed Torntine StackVault (mainnet).
    address internal constant VAULT = 0xDc54783B854A029F7E3a8e78C48b799D6a4Cd3c8;

    /// @notice Deploys the collection and prints its address.
    function run() external returns (Toolz toolz) {
        require(block.chainid == 56, "wrong chain: expected BNB Smart Chain mainnet (56)");
        require(FACTORY.code.length > 0 && VAULT.code.length > 0, "dependency has no code");
        uint64 start = uint64(vm.envOr("TOOLZ_START", uint256(0)));
        uint64 end = uint64(vm.envOr("TOOLZ_END", uint256(0)));
        string memory mime = vm.envOr("TOOLZ_MIME", string("image/webp"));
        bytes memory image = vm.readFileBinary("assets/toolz.webp");
        require(image.length > 0 && image.length <= 32000, "image missing or larger than 32000 bytes");

        vm.startBroadcast();
        toolz = new Toolz(FACTORY, VAULT, start, end, mime, image);
        vm.stopBroadcast();

        console.log("Toolz", address(toolz));
        console.log("image bytes", image.length);
        console.log("image chunks", toolz.chunkCount());
        console.log("opens at", uint256(toolz.START_TIME()));
        console.log("closes at (0 = never)", uint256(toolz.END_TIME()));
    }
}
