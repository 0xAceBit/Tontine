// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {IReputationRegistry} from "./interfaces/IReputationRegistry.sol";

/// @title ReputationRegistry
/// @notice Immutable-factory, wallet-keyed reputation with one packed slot per wallet.
/// @dev Agent IDs are soulbound (transfers revert Soulbound()), so the wallet is the identity.
/// No privileged record editor, setters, upgrades, or fund-handling functions exist. The
/// factory is precomputed and need not contain code at construction. Registered factory
/// circles report only their own seat holders. Record storage is constant-sized per wallet;
/// there are no stored arrays, histories, or runtime loops.
///
/// Recommended deploy tiers (index = completed circles, capped at the final index):
/// | Index | Bond factor (bps) |
/// |-------|-------------------|
/// | 0     | 10000             |
/// | 1     | 7500              |
/// | 2     | 5000              |
/// | 3     | 3000              |
/// | 4+    | 1500              |
/// Any lifetime default requires a full bond forever, including after repayment.
/// On-time means paid by the round's scheduled end, not during grace. Completion
/// credit requires minCreditMembers (recommended deploy value 5). The farming guard
/// allows discounts only up to the largest contribution completed cleanly. Comparisons
/// use raw base units: the factory's two supported stablecoins must both use 18 decimals.
/// @custom:upgrade-strategy Non-upgradeable with immutable configuration and dependencies.
contract ReputationRegistry is IReputationRegistry {
    /// @notice One 30-byte packed record per wallet, with saturating lifetime counters.
    struct Record {
        uint32 completedCircles;
        uint32 onTimeContributions;
        uint32 defaults;
        uint16 activeDefaults;
        uint128 largestCleanContribution;
    }

    /// @notice The caller is not the immutable factory.
    error NotFactory();
    /// @notice Only factory-registered circles may write reputation.
    error NotRegisteredCircle();
    /// @notice A required address is zero.
    error ZeroAddress();
    /// @notice The circle was already registered.
    error AlreadyRegistered();
    /// @notice The tier length, ordering, initial value, or floor is invalid.
    error InvalidTiers();
    /// @notice The requested tier index does not exist.
    error InvalidTierIndex();
    /// @notice The deploy-time credit membership threshold is outside 3 through 12.
    error InvalidMinCreditMembers();
    /// @notice The unresolved-circle counter cannot represent another shortfall.
    error ActiveDefaultsOverflow();

    /// @notice The immutable factory registered a circle.
    event CircleRegistered(address indexed circle);
    /// @notice A wallet's on-time payment counter was recorded.
    event OnTimeRecorded(address indexed member, uint32 onTimeContributions);
    /// @notice A wallet's lifetime default counter was recorded.
    event DefaultRecorded(address indexed member, uint32 defaults);
    /// @notice Another circle reported an unresolved shortfall.
    event ShortfallOpened(address indexed member, uint16 activeDefaults);
    /// @notice One circle's unresolved shortfall was resolved.
    event ShortfallResolved(address indexed member, uint16 activeDefaults);
    /// @notice A qualifying clean completion and its contribution limit were recorded.
    event CompletionRecorded(address indexed member, uint32 completedCircles, uint128 largestCleanContribution);

    /// @notice Lowest supported bond factor, in basis points.
    uint16 public constant MIN_FLOOR_BPS = 1500;
    /// @inheritdoc IReputationRegistry
    uint8 public immutable override minCreditMembers;
    /// @notice Sole address permitted to register circles, with no replacement path.
    address public immutable factory;
    /// @inheritdoc IReputationRegistry
    uint256 public immutable override tierCount;
    /// @inheritdoc IReputationRegistry
    mapping(address => bool) public override isCircle;
    /// @notice Immutable tier table, encoded as consecutive little-endian 16-bit entries.
    uint256 private immutable _packedTiers;
    /// @notice Fixed-size lifetime and unresolved-shortfall accounting per wallet.
    mapping(address => Record) private _records;

    /// @notice Fixes the precomputed factory, packed tier table, and credit membership threshold.
    /// @param factory_ Nonzero precomputed factory address; no setter exists.
    /// @param tierBps Non-increasing two-to-six-entry table, starting at 10000 and ending at least 1500.
    /// @param minCreditMembers_ Minimum membership earning credit, from 3 through 12; recommended 5.
    constructor(address factory_, uint16[] memory tierBps, uint8 minCreditMembers_) {
        if (factory_ == address(0)) revert ZeroAddress();
        if (minCreditMembers_ < 3 || minCreditMembers_ > 12) revert InvalidMinCreditMembers();
        uint256 length = tierBps.length;
        if (length < 2 || length > 6) revert InvalidTiers();
        if (tierBps[0] != 10000 || tierBps[length - 1] < MIN_FLOOR_BPS) revert InvalidTiers();
        uint256 packed;
        for (uint256 i; i < length; ++i) {
            if (tierBps[i] > 10000 || (i != 0 && tierBps[i] > tierBps[i - 1])) revert InvalidTiers();
            packed |= uint256(tierBps[i]) << (16 * i);
        }
        factory = factory_;
        minCreditMembers = minCreditMembers_;
        tierCount = length;
        _packedTiers = packed;
    }

    /// @inheritdoc IReputationRegistry
    function registerCircle(address circle) external override {
        if (msg.sender != factory) revert NotFactory();
        if (circle == address(0)) revert ZeroAddress();
        if (isCircle[circle]) revert AlreadyRegistered();
        isCircle[circle] = true;
        emit CircleRegistered(circle);
    }

    /// @inheritdoc IReputationRegistry
    function recordOnTime(address member) external override {
        _requireCircle();
        Record storage record = _records[member];
        if (record.onTimeContributions < type(uint32).max) ++record.onTimeContributions;
        emit OnTimeRecorded(member, record.onTimeContributions);
    }

    /// @inheritdoc IReputationRegistry
    function recordDefault(address member) external override {
        _requireCircle();
        Record storage record = _records[member];
        if (record.defaults < type(uint32).max) ++record.defaults;
        emit DefaultRecorded(member, record.defaults);
    }

    /// @inheritdoc IReputationRegistry
    function recordShortfallOpened(address member) external override {
        _requireCircle();
        Record storage record = _records[member];
        if (record.activeDefaults == type(uint16).max) revert ActiveDefaultsOverflow();
        ++record.activeDefaults;
        emit ShortfallOpened(member, record.activeDefaults);
    }

    /// @inheritdoc IReputationRegistry
    function recordShortfallResolved(address member) external override {
        _requireCircle();
        Record storage record = _records[member];
        if (record.activeDefaults == 0) return;
        --record.activeDefaults;
        emit ShortfallResolved(member, record.activeDefaults);
    }

    /// @inheritdoc IReputationRegistry
    function recordCompletion(address member, uint256 contribution, uint8 memberCount) external override {
        _requireCircle();
        if (memberCount < minCreditMembers || contribution > type(uint128).max) return;
        Record storage record = _records[member];
        if (record.completedCircles < type(uint32).max) ++record.completedCircles;
        if (contribution > record.largestCleanContribution) record.largestCleanContribution = uint128(contribution);
        emit CompletionRecorded(member, record.completedCircles, record.largestCleanContribution);
    }

    /// @inheritdoc IReputationRegistry
    function tierOf(address member) public view override returns (uint16) {
        Record storage record = _records[member];
        if (record.defaults != 0) return 10000;
        uint256 index = record.completedCircles;
        if (index >= tierCount) index = tierCount - 1;
        return uint16(_packedTiers >> (16 * index));
    }

    /// @inheritdoc IReputationRegistry
    function bondFactorBps(address member, uint256 contribution) external view override returns (uint16) {
        if (contribution > _records[member].largestCleanContribution) return 10000;
        return tierOf(member);
    }

    /// @inheritdoc IReputationRegistry
    function hasActiveDefault(address member) external view override returns (bool) {
        return _records[member].activeDefaults > 0;
    }

    /// @inheritdoc IReputationRegistry
    function score(address member) external view override returns (uint256) {
        Record storage record = _records[member];
        if (record.activeDefaults != 0) return 0;
        uint256 completed = record.completedCircles;
        return (completed > 10 ? 10 : completed) * 100;
    }

    /// @inheritdoc IReputationRegistry
    function stats(address member) external view override returns (Stats memory) {
        Record storage record = _records[member];
        return Stats(record.completedCircles, record.onTimeContributions, record.defaults,
            record.activeDefaults > 0, record.largestCleanContribution, tierOf(member));
    }

    /// @inheritdoc IReputationRegistry
    function tierBpsAt(uint256 index) external view override returns (uint16) {
        if (index >= tierCount) revert InvalidTierIndex();
        return uint16(_packedTiers >> (16 * index));
    }

    /// @notice Restricts record writes to immutable-factory circle implementations.
    function _requireCircle() private view {
        if (!isCircle[msg.sender]) revert NotRegisteredCircle();
    }
}
