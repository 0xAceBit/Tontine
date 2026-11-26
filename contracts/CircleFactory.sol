// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {Circle} from "./Circle.sol";
import {IReputationRegistry} from "./interfaces/IReputationRegistry.sol";

/// @title CircleFactory
/// @notice Ownerless factory with an allowlist of exactly two distinct stablecoins fixed at deploy.
/// @dev Anyone may deploy an open or invite-only Circle. The factory can only deploy
/// and register new circles, count them, and attest their origin. It cannot modify
/// circles, move member funds, pause anything, replace dependencies, change the
/// allowlist, upgrade contracts, or rescue assets. There is no owner or admin.
/// Registry deployment must use this factory's precomputed address; no setter exists.
/// Agent IDs must be soulbound onchain (transfers revert Soulbound()); reputation is
/// keyed by wallet. Both configured stablecoins must use 18 decimals: the registry's
/// largest-clean-contribution farming guard compares raw base units across these two
/// tokens. Token decimals and soulbinding are deployment assumptions, not probed here.
/// Configuration is permanent; migration means deploying a new factory and registry.
/// @custom:upgrade-strategy Non-upgradeable. No proxy, no admin, no replaceable dependencies.
contract CircleFactory is ReentrancyGuard {
    /// @notice A stablecoin does not report exactly 18 decimals, which the registry's raw-unit comparison requires.
    error UnsupportedDecimals(address token);
    /// @notice A dependency is zero or does not contain deployed code.
    error InvalidAddress(address dependency);
    /// @notice Both stablecoin addresses are identical.
    error IdenticalTokens();
    /// @notice Only the two immutable stablecoins are permitted for new circles.
    error TokenNotAllowed(address token);
    /// @notice The contribution cannot be represented as uint128 without truncation.
    error InvalidContribution();
    /// @notice Private creation requires a nonzero invite hash.
    error InvalidInviteHash();

    /// @notice A distinct Circle was deployed and registered, without enrolling its creator.
    event CircleCreated(
        address indexed circle,
        address indexed creator,
        address indexed token,
        uint256 contribution,
        uint8 memberCount,
        uint32 roundDuration,
        uint32 graceDuration,
        bool inviteOnly
    );

    /// @notice Immutable external Agent ID contract used by every deployed Circle.
    address public immutable agentId;
    /// @notice Immutable registry that accepts registration only from this factory.
    IReputationRegistry public immutable registry;
    /// @notice First immutable allowed stablecoin; deploy with an 18-decimal token.
    address public immutable usdc;
    /// @notice Second immutable allowed stablecoin, distinct from usdc.
    address public immutable usdt;
    /// @notice Number of successfully deployed and registered circles.
    uint256 public circleCount;
    /// @notice Origin attestation, not a directory or an administrative permission.
    mapping(address => bool) public isCircle;

    /// @notice Fixes four nonzero deployed dependencies and two distinct stablecoins.
    constructor(address agentId_, address registry_, address usdc_, address usdt_) {
        _validateAddress(agentId_);
        _validateAddress(registry_);
        _validateAddress(usdc_);
        _validateAddress(usdt_);
        if (usdc_ == usdt_) revert IdenticalTokens();
        // The registry compares contributions in raw base units across both tokens, which is only
        // meaningful when both use the same precision. Reject anything but 18 decimals.
        if (IERC20Metadata(usdc_).decimals() != 18) revert UnsupportedDecimals(usdc_);
        if (IERC20Metadata(usdt_).decimals() != 18) revert UnsupportedDecimals(usdt_);
        agentId = agentId_;
        registry = IReputationRegistry(registry_);
        usdc = usdc_;
        usdt = usdt_;
    }

    /// @notice Returns whether token is one of the two deploy-time stablecoins.
    function allowedToken(address token) public view returns (bool) {
        return token == usdc || token == usdt;
    }

    /// @notice Deploys and registers an open circle; creator has no special powers.
    function createCircle(
        address token,
        uint256 contribution,
        uint8 memberCount,
        uint32 roundDuration,
        uint32 graceDuration
    ) external nonReentrant returns (address circle) {
        return _createCircle(token, contribution, memberCount, roundDuration, graceDuration, bytes32(0));
    }

    /// @notice Deploys and registers an invite circle using a nonzero code hash.
    /// @dev Codes are public once used and are not a private transaction mechanism.
    function createPrivateCircle(
        address token,
        uint256 contribution,
        uint8 memberCount,
        uint32 roundDuration,
        uint32 graceDuration,
        bytes32 inviteHash
    ) external nonReentrant returns (address circle) {
        if (inviteHash == bytes32(0)) revert InvalidInviteHash();
        return _createCircle(token, contribution, memberCount, roundDuration, graceDuration, inviteHash);
    }

    /// @notice Deploys via new (no clone/proxy), registers atomically, and records origin.
    /// @dev Circle validates all economic/timing parameters; this function prevents
    /// narrowing the external uint256 contribution before those checks.
    function _createCircle(
        address token,
        uint256 contribution,
        uint8 memberCount,
        uint32 roundDuration,
        uint32 graceDuration,
        bytes32 inviteHash
    ) private returns (address circle) {
        if (!allowedToken(token)) revert TokenNotAllowed(token);
        if (contribution > type(uint128).max) revert InvalidContribution();
        Circle.Config memory config = Circle.Config({
            agentId: agentId,
            registry: address(registry),
            token: token,
            contribution: uint128(contribution),
            memberCount: memberCount,
            roundDuration: roundDuration,
            graceDuration: graceDuration,
            inviteHash: inviteHash,
            creator: msg.sender
        });
        circle = address(new Circle(config));
        registry.registerCircle(circle);
        isCircle[circle] = true;
        ++circleCount;
        emit CircleCreated(circle, msg.sender, token, contribution, memberCount, roundDuration, graceDuration,
            inviteHash != bytes32(0));
    }

    /// @notice Rejects zero addresses and dependencies without deployed code.
    function _validateAddress(address dependency) private view {
        if (dependency == address(0) || dependency.code.length == 0) revert InvalidAddress(dependency);
    }
}
