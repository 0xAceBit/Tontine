// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {IReputationRegistry} from "../../../interfaces/IReputationRegistry.sol";

/// TEST ONLY registry stub for Circles deployed directly (no factory).
/// Notice bits mirror the Circle's mask: 1 default, 2 shortfall opened, 4 shortfall resolved, 8 completion;
/// bit 16 is the on-time write.
/// Per-bit failure modes: revert (failMask), burn all forwarded gas (burnMask), or need > the 150k cap (heavyMask).
/// Faults can be cleared at any time to model recovery (a revert cannot persist its own counter). It also keeps a tiny model of activeDefaults.
contract StubRegistry is IReputationRegistry {
    uint8 public failMask;
    uint8 public burnMask;
    uint8 public heavyMask;

    uint256 public heavyWrites = 10; // fresh SSTOREs (~22k gas each) performed in heavy mode
    uint16 public factor = 10000;
    bool public revertFactor;
    bool public revertActive;
    bool public activeFlag;

    uint256 public onTimeCalls;
    uint256 public defaultCalls;
    uint256 public openCalls;
    uint256 public resolvedCalls;
    uint256 public completionCalls;
    uint8[] public callLog; // bit of each SUCCESSFUL call, in order
    mapping(address => uint256) public activeCount; // models the real counter
    mapping(uint256 => uint256) public junk;
    uint256 public junkCursor;

    // optional re-entry into the circle during a write
    address public reTarget;
    bytes public reData;
    bool public reOk;
    bytes4 public reSel;

    function setFail(uint8 m) external {
        failMask = m;
    }

    function setBurn(uint8 m) external {
        burnMask = m;
    }

    function setHeavy(uint8 m) external {
        heavyMask = m;
    }

    function setHeavyWrites(uint256 n) external {
        heavyWrites = n;
    }

    function clearFaults() external {
        failMask = 0;
        burnMask = 0;
        heavyMask = 0;
    }

    function setFactor(uint16 f) external {
        factor = f;
    }

    function setRevertFactor(bool b) external {
        revertFactor = b;
    }

    function setRevertActive(bool b) external {
        revertActive = b;
    }

    function setActiveFlag(bool b) external {
        activeFlag = b;
    }

    function setReenter(address target, bytes calldata data) external {
        reTarget = target;
        reData = data;
    }

    function logLength() external view returns (uint256) {
        return callLog.length;
    }

    function _behave(uint8 bit) private {
        if ((failMask & bit) != 0) revert("stub: down");
        if ((burnMask & bit) != 0) {
            assembly {
                invalid()
            }
        }
        if ((heavyMask & bit) != 0) {
            // default 10 fresh SSTOREs (~220k gas) cannot fit inside the circle's 150k cap; ~5 (~110k) fit only
            // when (nearly) the full cap was forwarded
            for (uint256 i; i < heavyWrites; ++i) junk[++junkCursor] = 1;
        }
        if (reTarget != address(0)) {
            (bool ok, bytes memory ret) = reTarget.call(reData);
            reOk = ok;
            reSel = ret.length >= 4 ? bytes4(ret) : bytes4(0);
        }
        callLog.push(bit);
    }

    function registerCircle(address) external {}

    function isCircle(address) external pure returns (bool) {
        return true;
    }

    function recordOnTime(address) external {
        _behave(16);
        ++onTimeCalls;
    }

    function recordDefault(address) external {
        _behave(1);
        ++defaultCalls;
    }

    function recordShortfallOpened(address m) external {
        _behave(2);
        ++openCalls;
        ++activeCount[m];
    }

    function recordShortfallResolved(address m) external {
        _behave(4);
        ++resolvedCalls;
        if (activeCount[m] != 0) --activeCount[m];
    }

    function recordCompletion(address, uint256, uint8) external {
        _behave(8);
        ++completionCalls;
    }

    function tierOf(address) external pure returns (uint16) {
        return 10000;
    }

    function bondFactorBps(address, uint256) external view returns (uint16) {
        require(!revertFactor, "stub: factor read failed");
        return factor;
    }

    function hasActiveDefault(address m) external view returns (bool) {
        require(!revertActive, "stub: active read failed");
        return activeFlag || activeCount[m] != 0;
    }

    function score(address) external pure returns (uint256) {
        return 0;
    }

    function stats(address) external pure returns (Stats memory s) {
        return s;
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
