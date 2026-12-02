// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {TontineGenesis} from "../../../TontineGenesis.sol";

/// Agent ID stand-in whose balances can be changed at will (to model a balance that flips between calls).
contract GenesisSettableAgent {
    mapping(address => uint256) public balanceOf;

    function set(address who, uint256 n) external {
        balanceOf[who] = n;
    }
}

/// Contract wallet with NO ERC721 receiver hook.
contract GenesisWallet {
    function doMint(TontineGenesis g) external {
        g.mint();
    }

    function doTransfer(TontineGenesis g, address to, uint256 id) external {
        g.transferFrom(address(this), to, id);
    }
}

/// Contract wallet whose receiver hook always reverts: minting must still work because _mint never calls it.
contract GenesisRevertingReceiver {
    uint256 public hookCalls;

    function doMint(TontineGenesis g) external {
        g.mint();
    }

    function onERC721Received(address, address, uint256, bytes calldata) external returns (bytes4) {
        ++hookCalls;
        revert("receiver hook must not be called");
    }
}
