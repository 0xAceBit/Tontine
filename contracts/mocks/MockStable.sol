// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @title TEST ONLY: MockStable
/// @notice An unrestricted-mint, eighteen-decimal ERC20 for local and testnet fixtures.
/// @dev Derived from the OpenZeppelin ERC20 scaffold, deliberately without ownership or permit.
/// Never use this token as a production stablecoin.
contract MockStable is ERC20 {
    /// @notice Initializes a token named MockStable with symbol MST.
    /// @dev OpenZeppelin's default decimals value is eighteen.
    constructor() ERC20("MockStable", "MST") {}

    /// @notice Mints any quantity to a test account.
    /// @dev Intentionally public and unrestricted; ERC20 rejects the zero recipient.
    function mint(address to, uint256 amount) public {
        _mint(to, amount);
    }
}
