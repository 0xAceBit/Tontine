// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// TEST ONLY token: optional fee on transferFrom, optional "does not spend allowance",
/// and optional re-entry into a target during transferFrom (kind 1) and/or transfer (kind 2).
contract HostileToken is ERC20 {
    uint256 public feeBps;
    bool public skipAllowanceSpend;

    address public reTarget;
    bytes public reData;
    uint8 public reOn; // bit0: inbound (transferFrom), bit1: outbound (transfer)
    uint256 public reMax;
    bool public reBubble;
    uint256 public reAttempts;
    bool public reLastOk;
    bytes4 public reLastSel;

    constructor() ERC20("Hostile", "HST") {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    function setFeeBps(uint256 bps) external {
        feeBps = bps;
    }

    function setSkipAllowanceSpend(bool b) external {
        skipAllowanceSpend = b;
    }

    function setReentry(address target, bytes calldata data, uint8 on, uint256 max, bool bubble) external {
        reTarget = target;
        reData = data;
        reOn = on;
        reMax = max;
        reBubble = bubble;
    }

    function transferFrom(address from, address to, uint256 value) public override returns (bool) {
        if (!skipAllowanceSpend) _spendAllowance(from, msg.sender, value);
        uint256 fee = (value * feeBps) / 10000;
        _transfer(from, to, value - fee);
        if (fee != 0) _burn(from, fee);
        _hook(1);
        return true;
    }

    function transfer(address to, uint256 value) public override returns (bool) {
        _transfer(msg.sender, to, value);
        _hook(2);
        return true;
    }

    function _hook(uint8 kind) private {
        if (reTarget == address(0) || (reOn & kind) == 0 || reAttempts >= reMax) return;
        ++reAttempts;
        (bool ok, bytes memory ret) = reTarget.call(reData);
        if (!ok && reBubble) {
            assembly {
                revert(add(ret, 32), mload(ret))
            }
        }
        reLastOk = ok;
        reLastSel = ret.length >= 4 ? bytes4(ret) : bytes4(0);
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
