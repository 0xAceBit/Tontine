// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @title IReputationRegistry
/// @notice Wallet-keyed reputation for circles whose Agent IDs are soulbound.
/// @dev Registered circles may report only their own seat holders; the factory cannot edit records.
interface IReputationRegistry {
    /// @notice Lifetime counters, current default flag, clean size limit, and current tier.
    struct Stats {
        uint32 completedCircles;
        uint32 onTimeContributions;
        uint32 defaults;
        bool activeDefault;
        uint128 largestCleanContribution;
        uint16 tierBps;
    }

    /// @notice Registers a circle once; callable only by the immutable factory.
    function registerCircle(address circle) external;

    /// @notice Records payment by the round's scheduled end, excluding grace.
    function recordOnTime(address member) external;

    /// @notice Records a circle's first default; any lifetime default requires full bonds forever.
    function recordDefault(address member) external;

    /// @notice Increments the number of circles with an unresolved shortfall.
    function recordShortfallOpened(address member) external;

    /// @notice Decrements unresolved shortfalls, silently doing nothing at zero.
    function recordShortfallResolved(address member) external;

    /// @notice Records a clean completion, ignoring undersized circles or contributions above uint128.
    function recordCompletion(address member, uint256 contribution, uint8 memberCount) external;

    /// @notice Returns the lifetime tier, or 10000 after any default.
    function tierOf(address member) external view returns (uint16);

    /// @notice Returns the tier, or 10000 above the largest clean contribution.
    /// @dev Raw units are comparable because the factory's two supported stablecoins both use 18 decimals.
    function bondFactorBps(address member, uint256 contribution) external view returns (uint16);

    /// @notice Returns whether any circle has reported an unresolved shortfall.
    function hasActiveDefault(address member) external view returns (bool);

    /// @notice Returns completed circles times 100, capped at 1000; zero during an active default.
    function score(address member) external view returns (uint256);

    /// @notice Returns the wallet's counters and derived default flag and tier.
    function stats(address member) external view returns (Stats memory);

    /// @notice Reports whether the immutable factory registered a circle.
    function isCircle(address circle) external view returns (bool);

    /// @notice Returns the immutable tier at an existing zero-based index.
    function tierBpsAt(uint256 index) external view returns (uint16);

    /// @notice Returns the number of packed tiers.
    function tierCount() external view returns (uint256);

    /// @notice Returns the immutable minimum membership for clean credit; recommended deployment value is 5.
    function minCreditMembers() external view returns (uint8);
}
