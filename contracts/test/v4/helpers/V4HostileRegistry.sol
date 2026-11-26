// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {IReputationRegistry} from "../../../interfaces/IReputationRegistry.sol";

/// TEST ONLY hostile registry. mode 0: records counters only. mode 1: re-enters `target` with `payload` from every
/// write. mode 2: burns every bit of forwarded gas (invalid opcode). Reads are configurable so circles can join.
contract HostileRegistry is IReputationRegistry {
    address public target;
    bytes public payload;
    uint8 public mode;
    uint16 public factor = 10000;
    bool public activeDefault;
    uint256 public attempts;
    bool public lastOk;
    bytes4 public lastSel;
    uint256 public nOnTime;
    uint256 public nDefault;
    uint256 public nOpened;
    uint256 public nResolved;
    uint256 public nCompletion;

    function configure(address target_, bytes calldata payload_, uint8 mode_) external {
        target = target_;
        payload = payload_;
        mode = mode_;
        attempts = 0;
        lastOk = true;
        lastSel = bytes4(0);
    }

    function setMode(uint8 mode_) external {
        mode = mode_;
    }

    function setFactor(uint16 f) external {
        factor = f;
    }

    function _hit() private {
        if (mode == 1) {
            ++attempts;
            (bool ok, bytes memory ret) = target.call(payload);
            lastOk = ok;
            lastSel = ret.length >= 4 ? bytes4(ret) : bytes4(0);
        } else if (mode == 2) {
            ++attempts;
            assembly {
                invalid()
            }
        }
    }

    function registerCircle(address) external {}

    function recordOnTime(address) external {
        ++nOnTime;
        _hit();
    }

    function recordDefault(address) external {
        ++nDefault;
        _hit();
    }

    function recordShortfallOpened(address) external {
        ++nOpened;
        activeDefault = true;
        _hit();
    }

    function recordShortfallResolved(address) external {
        ++nResolved;
        activeDefault = false;
        _hit();
    }

    function recordCompletion(address, uint256, uint8) external {
        ++nCompletion;
        _hit();
    }

    function tierOf(address) external view returns (uint16) {
        return factor;
    }

    function bondFactorBps(address, uint256) external view returns (uint16) {
        return factor;
    }

    function hasActiveDefault(address) external view returns (bool) {
        return activeDefault;
    }

    function score(address) external pure returns (uint256) {
        return 0;
    }

    function stats(address) external pure returns (Stats memory s) {
        return s;
    }

    function isCircle(address) external pure returns (bool) {
        return true;
    }

    function tierBpsAt(uint256) external pure returns (uint16) {
        return 10000;
    }

    function tierCount() external pure returns (uint256) {
        return 1;
    }

    function minCreditMembers() external pure returns (uint8) {
        return 3;
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
