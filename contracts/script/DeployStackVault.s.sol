// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console} from "forge-std/Script.sol";
import {StackVault} from "../StackVault.sol";

/// @title Mainnet deployment of StackVault (BNB Smart Chain, chain id 56)
/// @notice Deploys the standalone vault. It has no owner and no setup step afterwards. The signer comes
/// from the command line (keystore or hardware wallet); no key is stored here or in env vars.
/// @dev Review every constant yourself. The router is the PancakeSwap V2 router you confirmed; the
/// constructor checks its WETH() equals WBNB, but it cannot prove the router is genuine.
contract DeployStackVault is Script {
    /// @notice PancakeSwap V2 router on BNB Smart Chain.
    address internal constant ROUTER = 0x10ED43C718714eb63d5aA57B78B54704E256024E;
    /// @notice Wrapped BNB.
    address internal constant WBNB = 0xbb4CdB9CBd36B01bD1cBaEBF2De08d9173bc095c;
    /// @notice USDC on BNB Smart Chain (18 decimals).
    address internal constant USDC = 0x8AC76a51cc950d9822D68b83fE1Ad97B32Cd580d;
    /// @notice USDT on BNB Smart Chain (18 decimals).
    address internal constant USDT = 0x55d398326f99059fF775485246999027B3197955;

    /// @notice Deploys the vault.
    function run() external returns (StackVault vault) {
        require(block.chainid == 56, "wrong chain: expected BNB Smart Chain mainnet (56)");
        vm.startBroadcast();
        vault = new StackVault(ROUTER, WBNB, USDC, USDT);
        vm.stopBroadcast();
        console.log("StackVault", address(vault));
    }
}
