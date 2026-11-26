// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @title TEST ONLY: MockRouter
/// @notice Minimal fixed-rate PancakeSwap-V2-style token-to-native swap fixture.
/// @dev No AMM or WBNB wrapping occurs. The tester funds this contract with native
/// currency. Rate changes are unrestricted and input tokens remain here forever.
/// Unlike StackyCircle's self-only payouts, this router intentionally supports the
/// standard caller-selected swap recipient. Never deploy or use in production.
contract MockRouter is ReentrancyGuard {
    using SafeERC20 for IERC20;

    /// @notice An address argument was zero.
    /// @dev Applies to wrapped native configuration and swap recipients.
    error ZeroAddress();
    /// @notice The swap deadline has passed.
    /// @dev Equality with the current timestamp is accepted.
    error Expired();
    /// @notice The provided path is not a two-token route ending at WETH.
    /// @dev This mock supports exactly [inputToken, wrappedNative].
    error InvalidPath();
    /// @notice Output computed at the fixed rate is below the requested minimum.
    /// @dev All values are base units; output rounds down.
    error InsufficientOutput();
    /// @notice The mock lacks enough prefunded native currency.
    /// @dev The tester must fund it before swapping.
    error InsufficientLiquidity();
    /// @notice Sending native currency to the recipient failed.
    /// @dev The entire swap, including the input pull, reverts atomically.
    error NativeTransferFailed();
    /// @notice An input token pull did not deliver exactly amountIn.
    /// @dev Rejects taxed tokens and balance decreases during a pull.
    error InexactTransfer();

    /// @notice The fixed rate changed.
    /// @dev rate is native base units per 1e18 input token base units.
    event RateSet(uint256 rate);
    /// @notice A caller exchanged input tokens for prefunded native currency.
    /// @dev The output recipient can differ from the input payer, matching the router interface.
    event Swapped(address indexed caller, address indexed token, address indexed to, uint256 amountIn, uint256 amountOut);

    address private immutable _wrappedNative;
    /// @notice Native base units paid per 1e18 input token base units.
    uint256 public rate;

    /// @notice Initializes the router's wrapped-native sentinel and fixed output rate.
    /// @dev wrappedNative need not implement a token; it is used only to validate paths.
    constructor(address wrappedNative, uint256 initialRate) {
        if (wrappedNative == address(0)) revert ZeroAddress();
        _wrappedNative = wrappedNative;
        rate = initialRate;
        emit RateSet(initialRate);
    }

    /// @notice Accepts native currency from the tester to fund mock outputs.
    /// @dev No accounting credits or withdrawal rights are created by funding.
    receive() external payable {}

    /// @notice Returns the wrapped-native address expected at the end of a path.
    /// @dev Named WETH for compatibility even when the sentinel represents WBNB.
    function WETH() external view returns (address) {
        return _wrappedNative;
    }

    /// @notice Configures the mock's deterministic output rate.
    /// @dev Intentionally unrestricted and unsuitable for production pricing.
    function setRate(uint256 newRate) external {
        rate = newRate;
        emit RateSet(newRate);
    }

    /// @notice Quotes the fixed-rate output for a two-token path, as a V2 router would.
    /// @dev Test-only. Returns [amountIn, amountOut] using the configured rate.
    function getAmountsOut(uint256 amountIn, address[] calldata path) external view returns (uint256[] memory amounts) {
        if (path.length != 2 || path[0] == address(0) || path[1] != _wrappedNative) revert InvalidPath();
        amounts = new uint256[](2);
        amounts[0] = amountIn;
        amounts[1] = Math.mulDiv(amountIn, rate, 1e18);
    }

    /// @notice Pulls exactly amountIn from the caller and pays native currency to to.
    /// @dev Returns [amountIn, amountOut]; rate uses a fixed 1e18 denominator, not token decimals.
    function swapExactTokensForETH(
        uint256 amountIn,
        uint256 amountOutMin,
        address[] calldata path,
        address to,
        uint256 deadline
    ) external nonReentrant returns (uint256[] memory amounts) {
        if (block.timestamp > deadline) revert Expired();
        if (to == address(0)) revert ZeroAddress();
        if (path.length != 2 || path[0] == address(0) || path[1] != _wrappedNative) revert InvalidPath();
        uint256 amountOut = Math.mulDiv(amountIn, rate, 1e18);
        if (amountOut < amountOutMin) revert InsufficientOutput();
        if (address(this).balance < amountOut) revert InsufficientLiquidity();
        amounts = new uint256[](2);
        amounts[0] = amountIn;
        amounts[1] = amountOut;
        IERC20 token = IERC20(path[0]);
        uint256 beforeBalance = token.balanceOf(address(this));
        token.safeTransferFrom(msg.sender, address(this), amountIn);
        uint256 afterBalance = token.balanceOf(address(this));
        if (afterBalance < beforeBalance || afterBalance - beforeBalance != amountIn) revert InexactTransfer();
        emit Swapped(msg.sender, path[0], to, amountIn, amountOut);
        (bool sent,) = payable(to).call{value: amountOut}("");
        if (!sent) revert NativeTransferFailed();
    }
}
