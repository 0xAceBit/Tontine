// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// TEST ONLY: ERC-20 with configurable decimals, used to prove the factory rejects non-18-decimal tokens.
contract DecimalsToken is ERC20 {
    uint8 private immutable _dec;

    constructor(uint8 dec_) ERC20("Dec", "DEC") {
        _dec = dec_;
    }

    function decimals() public view override returns (uint8) {
        return _dec;
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

/// TEST ONLY: identity contract whose balances can be revoked and whose reads can be broken.
/// The real Agent ID is soulbound, so there is no transfer; this fixture only models loss of the
/// credential (burn) and an unavailable identity contract (broken), to prove exits never depend on it.
contract RevocableAgentId {
    mapping(address => uint256) private _balances;
    bool public broken;

    function setBroken(bool b) external {
        broken = b;
    }

    function mint(address to) external {
        ++_balances[to];
    }

    function burnAll(address from) external {
        _balances[from] = 0;
    }

    function balanceOf(address a) external view returns (uint256) {
        require(!broken, "agent id broken");
        return _balances[a];
    }
}

/// TEST ONLY: an arbitrary unregistered contract that forwards calls, to prove writer functions reject it.
contract Forwarder {
    function fwd(address target, bytes calldata data) external returns (bool ok, bytes memory ret) {
        (ok, ret) = target.call(data);
    }
}

/// TEST ONLY: a contract that can hold a Circle seat and records the outcome of the last call it made, so
/// reentrancy attempts launched from a token or registry hook can be inspected afterwards without bubbling.
contract Reenterer {
    bool public lastOk;
    bytes4 public lastSel;
    uint256 public attempts;

    function exec(address target, bytes calldata data) external {
        ++attempts;
        (bool ok, bytes memory ret) = target.call(data);
        lastOk = ok;
        lastSel = ret.length >= 4 ? bytes4(ret) : bytes4(0);
    }

    function approve(address token, address spender, uint256 amount) external {
        (bool ok,) = token.call(abi.encodeWithSignature("approve(address,uint256)", spender, amount));
        require(ok, "approve failed");
    }

    function run(address target, bytes calldata data) external returns (bytes memory ret) {
        bool ok;
        (ok, ret) = target.call(data);
        if (!ok) {
            assembly {
                revert(add(ret, 32), mload(ret))
            }
        }
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
