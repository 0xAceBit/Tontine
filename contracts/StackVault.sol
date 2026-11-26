// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/*
 * THREAT MODEL
 * - Plan owner: deposits only their own stablecoins, signs each buy, and can
 *   withdraw their remaining budget at any time. Cannot debit another plan,
 *   redirect proceeds, top up, or change an existing plan's configuration.
 * - Other callers: may read plans and quotes or create their own plans; cannot
 *   execute or withdraw another owner's plan. There is no keeper or role.
 * - Refunds: normal BNB receipts credit only the direct msg.sender (including
 *   a forwarding contract or multisig, not its end user). depositToken pulls
 *   only the caller's tokens with exact allowance and credits only that caller.
 *   Callers can refund only their own recorded credits, only to themselves;
 *   they cannot refund another caller's credits, redirect refunds, or use plan
 *   funds as credits. Plan operations never consume or create refund credits.
 * - receive performs only a credit write and event, without an external call
 *   or reentrancy guard; other state-changing external functions are guarded.
 *   Senders must forward enough gas for storage: a 2300-gas transfer reverts,
 *   safely returning the BNB to its sender. A rejected refund reverts atomically.
 * - Router: trusted to be the genuine PancakeSwap V2 router on BSC mainnet (56).
 *   Receives only an exact, transaction-scoped allowance and sends native BNB
 *   directly to the owner. Its WETH() match does not prove router authenticity.
 * - Deployer: selects immutable dependencies, including genuine 18-decimal
 *   USDC/USDT and WBNB; has no power after deployment. No owner, admin, pause,
 *   upgrade, rescue, or fallback exists. Plain-transfer tokens and BNB forced
 *   in via selfdestruct/coinbase create no credit and remain unattributed and
 *   unrecoverable by design: nobody, including the deployer, can touch that
 *   surplus. Forced BNB cannot be prevented by Solidity.
 * - Accounting: for each allowed token, vault balance >= sum of plan remaining
 *   for that token + sum of token credits (equality unless tokens were sent by
 *   plain transfer). Vault BNB balance >= sum of BNB credits. Credits and plan
 *   budgets are separate liabilities; refunds never reduce plan budgets.
 */

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @title IStackVaultRouter
/// @notice Minimal PancakeSwap V2 router ABI used exclusively by StackVault.
interface IStackVaultRouter {
    /// @notice Returns the router's wrapped native token address (WBNB on BSC).
    function WETH() external view returns (address);

    /// @notice Quotes the output amounts for an exact-input route.
    function getAmountsOut(uint256 amountIn, address[] calldata path)
        external view returns (uint256[] memory amounts);

    /// @notice Swaps exact tokens and sends unwrapped native BNB directly to to.
    function swapExactTokensForETH(
        uint256 amountIn,
        uint256 amountOutMin,
        address[] calldata path,
        address to,
        uint256 deadline
    ) external returns (uint256[] memory amounts);
}

/// @title StackVault
/// @notice Standalone, owner-signed stablecoin-to-BNB installment plans on BSC,
/// with separate, exactly attributable caller-only BNB and token refunds.
/// @dev No relationship to circles or circle funds. Only msg.sender is ever
/// debited. Plan tokens leave only to the plan owner on withdrawal or to the
/// router for exactly the current buy; refunds go only to msg.sender for that
/// caller's recorded credit. No caller or role can act for another owner.
/// Supports only the immutable, standard, non-rebasing 18-decimal USDC/USDT;
/// exact receipt/spend checks reject inexact transfers, and the genuine V2
/// exact-input swap does not support fee-on-transfer inputs. Issuer freezes
/// and dishonest tokens are outside the trust model. Normal BNB receipts credit
/// the direct msg.sender, including a forwarding contract or multisig rather
/// than its end user. Senders must supply gas for a storage write: a 2300-gas
/// transfer reverts and returns the BNB to the sender. No fallback exists.
/// Only depositToken creates token credits. Plain token transfers and forced
/// BNB (selfdestruct/coinbase) are unattributed and unrecoverable by design;
/// nobody, including the deployer, can touch that surplus.
/// For each allowed token, vault balance >= sum of plan remaining for that
/// token + sum of token credits (equality unless tokens arrive by plain
/// transfer); vault BNB balance >= sum of BNB credits. Plan operations never
/// read or change credits, and refunds never touch plan funds. Effects precede
/// external transfers; all state-changing external functions are guarded except
/// receive, which only credits BNB and emits an event without external calls.
/// If an owner's contract rejects BNB, its stack reverts atomically and it can
/// still withdrawRemaining. A rejected BNB refund restores credit by reverting.
/// All amounts are token/native base units.
/// @custom:upgrade-strategy Non-upgradeable.
contract StackVault is ReentrancyGuard {
    using SafeERC20 for IERC20;

    /// @notice Immutable-owner plan with packed timing and budget accounting.
    /// @dev Three storage slots: owner plus timing/cap, token, then two uint128s.
    /// lastStackedAt == 0 denotes no prior stack on the intended live BSC chain.
    struct Plan {
        address owner;
        uint32 minIntervalSeconds;
        uint16 maxSlippageBps;
        uint40 lastStackedAt;
        address token;
        uint128 remaining;
        uint128 perBuyAmount;
    }

    /// @notice A dependency is zero or has no deployed code.
    error InvalidDependency(address dependency);
    /// @notice Both stablecoin addresses must be distinct.
    error DuplicateStablecoins();
    /// @notice The stablecoin does not report exactly 18 decimals.
    error UnsupportedDecimals(address token);
    /// @notice The router's wrapped native token differs from configured WBNB.
    error RouterMismatch();
    /// @notice The token is not one of the two immutable stablecoins.
    error TokenNotAllowed(address token);
    /// @notice Budget, installment, interval, or plan slippage is invalid.
    error InvalidParameters();
    /// @notice No plan exists at the supplied identifier.
    error PlanNotFound();
    /// @notice Only the immutable plan owner may execute or withdraw its plan.
    error NotPlanOwner();
    /// @notice Requested execution slippage exceeds the plan's cap.
    error SlippageTooHigh(uint256 requested, uint256 cap);
    /// @notice The signed execution deadline has passed.
    error DeadlinePassed();
    /// @notice The plan has no remaining budget to swap.
    error NothingToStack();
    /// @notice The interval after the preceding buy has not elapsed.
    error IntervalNotElapsed(uint256 nextAllowedAt);
    /// @notice The effective minimum BNB output is zero.
    error AmountOutZero();
    /// @notice An allowance is not exactly the required amount (including zero).
    error AllowanceNotExact(uint256 required, uint256 actual);
    /// @notice A deposit did not increase the vault balance by exactly its amount.
    error InexactTransfer();
    /// @notice A swap did not decrease the vault balance by exactly amountIn.
    error InexactSpend();
    /// @notice The router returned less output than the enforced minimum.
    error OutputBelowMinimum();
    /// @notice The router did not return exactly two route amounts.
    error InvalidRouterAmounts();
    /// @notice The plan has no remaining budget to withdraw.
    error NothingToWithdraw();
    /// @notice The chain timestamp cannot be represented in the packed plan.
    error TimestampOverflow();
    /// @notice The caller has no recorded credit for the requested refund.
    error NothingToRefund();
    /// @notice The native BNB call to the caller failed; the credit is restored.
    error BnbRefundFailed();

    /// @notice A plan was recorded and its exact budget was deposited atomically.
    event PlanCreated(
        uint256 indexed planId,
        address indexed owner,
        address indexed token,
        uint256 totalBudget,
        uint256 perBuyAmount,
        uint32 minIntervalSeconds,
        uint16 maxSlippageBps
    );
    /// @notice One installment was swapped into BNB sent directly to its owner.
    event Stacked(
        uint256 indexed planId,
        address indexed owner,
        uint256 amountIn,
        uint256 bnbOut,
        uint256 remainingAfter
    );
    /// @notice The owner withdrew the entire unspent budget.
    event Withdrawn(uint256 indexed planId, address indexed owner, uint256 amount);
    /// @notice A normal BNB receipt credited its direct sender.
    /// @param sender Direct msg.sender, not an end user behind a forwarder.
    /// @param amount BNB received and credited, in wei (possibly zero).
    event BnbReceived(address indexed sender, uint256 amount);
    /// @notice The caller's recorded BNB credit was refunded atomically.
    /// @param account Caller whose credit was consumed and who received BNB.
    /// @param amount Entire recorded BNB credit refunded, in wei.
    event BnbRefunded(address indexed account, uint256 amount);
    /// @notice The caller deposited exactly the credited amount of an allowed token.
    /// @param account Caller whose own tokens were pulled and credited.
    /// @param token Allowed stablecoin deposited.
    /// @param amount Exact deposit in token base units.
    event TokenDeposited(address indexed account, address indexed token, uint256 amount);
    /// @notice The caller's recorded token credit was refunded atomically.
    /// @param account Caller whose credit was consumed and who received tokens.
    /// @param token Stablecoin refunded.
    /// @param amount Entire recorded credit for this token, in token base units.
    event TokenRefunded(address indexed account, address indexed token, uint256 amount);

    /// @notice Maximum configurable slippage cap, in basis points (5%).
    uint16 public constant MAX_SLIPPAGE_CAP_BPS = 500;
    /// @notice Immutable, trusted PancakeSwap V2 router.
    address public immutable router;
    /// @notice Immutable wrapped native BNB token.
    address public immutable wbnb;
    /// @notice Immutable 18-decimal USDC token.
    address public immutable usdc;
    /// @notice Immutable 18-decimal USDT token.
    address public immutable usdt;
    /// @notice Number of plans ever created; identifiers start at one.
    uint256 public planCount;
    /// @notice Plan storage without arrays, per-user enumeration, or a directory.
    mapping(uint256 => Plan) private _plans;
    /// @notice Refundable BNB in wei credited only to each direct receive sender.
    /// @dev Forced BNB creates no credit; only the credited caller can refund it.
    mapping(address => uint256) public bnbCredit;
    /// @notice Refundable token base units indexed by depositor and allowed token.
    /// @dev Only depositToken creates credits; these are separate from plan budgets.
    mapping(address => mapping(address => uint256)) public tokenCredit;

    /// @notice Permanently fixes and validates the router and token dependencies.
    /// @dev Checks code, stablecoin decimals, distinct stables, and router WBNB;
    /// authenticity of these addresses remains the deployer's responsibility.
    constructor(address router_, address wbnb_, address usdc_, address usdt_) {
        _requireCode(router_);
        _requireCode(wbnb_);
        _requireCode(usdc_);
        _requireCode(usdt_);
        if (usdc_ == usdt_) revert DuplicateStablecoins();
        if (IERC20Metadata(usdc_).decimals() != 18) revert UnsupportedDecimals(usdc_);
        if (IERC20Metadata(usdt_).decimals() != 18) revert UnsupportedDecimals(usdt_);
        if (IStackVaultRouter(router_).WETH() != wbnb_) revert RouterMismatch();
        router = router_;
        wbnb = wbnb_;
        usdc = usdc_;
        usdt = usdt_;
    }

    /// @notice Credits normal BNB receipts exactly to the direct msg.sender.
    /// @dev A forwarding contract or multisig is credited, not its end user.
    /// Requires enough gas for storage and the event: a 2300-gas transfer reverts,
    /// safely returning BNB to the sender. Zero-value receipts are permitted.
    /// Intentionally unguarded: only adds credit and emits, with no external call.
    /// Forced BNB bypasses receive and creates no refundable credit.
    receive() external payable {
        bnbCredit[msg.sender] += msg.value;
        emit BnbReceived(msg.sender, msg.value);
    }

    /// @notice Refunds the caller's entire recorded BNB credit only to the caller.
    /// @dev Reverts NothingToRefund for zero credit. Clears credit and emits before
    /// the low-level call; BnbRefundFailed rolls back both if the caller rejects
    /// BNB. Never refunds forced surplus or touches plans or token credits.
    function refundBnb() external nonReentrant {
        uint256 amount = bnbCredit[msg.sender];
        if (amount == 0) revert NothingToRefund();
        bnbCredit[msg.sender] = 0;
        emit BnbRefunded(msg.sender, amount);
        (bool success,) = payable(msg.sender).call{value: amount}("");
        if (!success) revert BnbRefundFailed();
    }

    /// @notice Deposits the caller's allowed stablecoin into separate refund credit.
    /// @param token One of the two immutable allowed stablecoins.
    /// @param amount Positive token base units, no greater than uint128 maximum.
    /// @dev Reverts TokenNotAllowed for other tokens and InvalidParameters for an
    /// invalid amount. Approve exactly amount: _pull enforces exact allowance,
    /// exact receipt, and final zero allowance, pulling only from msg.sender.
    /// Credit and event precede the pull; any failure rolls back all effects.
    /// Does not fund or modify a plan; plain token transfers create no credit.
    function depositToken(address token, uint256 amount) external nonReentrant {
        if (!allowedToken(token)) revert TokenNotAllowed(token);
        if (amount == 0 || amount > type(uint128).max) revert InvalidParameters();
        tokenCredit[msg.sender][token] += amount;
        emit TokenDeposited(msg.sender, token, amount);
        _pull(IERC20(token), amount);
    }

    /// @notice Refunds the caller's entire recorded credit for token to the caller.
    /// @param token Token whose caller-owned credit should be refunded.
    /// @dev Reverts NothingToRefund for zero credit (including uncredited tokens).
    /// Clears credit and emits before SafeERC20 transfer; failure restores both.
    /// Never touches plan budgets, BNB credit, or unattributed plain-transfer tokens.
    function refundToken(address token) external nonReentrant {
        uint256 amount = tokenCredit[msg.sender][token];
        if (amount == 0) revert NothingToRefund();
        tokenCredit[msg.sender][token] = 0;
        emit TokenRefunded(msg.sender, token, amount);
        IERC20(token).safeTransfer(msg.sender, amount);
    }

    /// @notice Creates a plan funded exclusively from the caller's own tokens.
    /// @dev Approve exactly totalBudget, not an unlimited or aggregate allowance.
    /// State and event precede the pull; any failure rolls back the whole plan.
    function createPlan(
        address token,
        uint256 totalBudget,
        uint256 perBuyAmount,
        uint32 minIntervalSeconds,
        uint16 maxSlippageBps
    ) external nonReentrant returns (uint256 planId) {
        if (!allowedToken(token)) revert TokenNotAllowed(token);
        if (
            totalBudget == 0 || totalBudget > type(uint128).max
                || perBuyAmount == 0 || perBuyAmount > totalBudget
                || minIntervalSeconds > 365 days
                || maxSlippageBps == 0 || maxSlippageBps > MAX_SLIPPAGE_CAP_BPS
        ) revert InvalidParameters();
        planId = ++planCount;
        _plans[planId] = Plan({
            owner: msg.sender,
            minIntervalSeconds: minIntervalSeconds,
            maxSlippageBps: maxSlippageBps,
            lastStackedAt: 0,
            token: token,
            remaining: uint128(totalBudget),
            perBuyAmount: uint128(perBuyAmount)
        });
        emit PlanCreated(
            planId, msg.sender, token, totalBudget, perBuyAmount, minIntervalSeconds, maxSlippageBps
        );
        _pull(IERC20(token), totalBudget);
    }

    /// @notice Executes one buy signed by the plan owner, sending BNB to that owner.
    /// @param planId Identifier of the caller's plan.
    /// @param slippageBps Quote-floor tolerance; zero is valid, and the plan cap applies.
    /// @param minAmountOut Owner's signed minimum from an independent off-chain quote.
    /// @param deadline Inclusive timestamp beyond which execution must revert.
    /// @dev A quote read in the same transaction cannot stop a sandwich: reserves
    /// may already be manipulated. The owner must sign a meaningful minAmountOut
    /// from an off-chain quote and a suitable deadline. The enforced minimum is
    /// the HIGHER of that caller minimum and the current quote-based floor.
    /// Budget/timestamp effects precede approvals and swap; failure is atomic.
    function stack(uint256 planId, uint16 slippageBps, uint256 minAmountOut, uint256 deadline)
        external nonReentrant
    {
        Plan storage plan = _ownedPlan(planId);
        _checkSlippage(plan, slippageBps);
        if (block.timestamp > deadline) revert DeadlinePassed();
        if (plan.remaining == 0) revert NothingToStack();
        uint256 nextAllowedAt = _nextStackAt(plan);
        if (nextAllowedAt != 0) revert IntervalNotElapsed(nextAllowedAt);
        if (block.timestamp > type(uint40).max) revert TimestampOverflow();
        (uint256 amountIn,, uint256 floorOut) = _preview(plan, slippageBps);
        uint256 amountOutMin = floorOut > minAmountOut ? floorOut : minAmountOut;
        if (amountOutMin == 0) revert AmountOutZero();
        plan.remaining -= uint128(amountIn);
        plan.lastStackedAt = uint40(block.timestamp);
        uint256 bnbOut = _swap(plan, amountIn, amountOutMin, deadline);
        emit Stacked(planId, plan.owner, amountIn, bnbOut, plan.remaining);
    }

    /// @notice Withdraws only the caller's entire remaining budget at any time.
    /// @dev No interval, router interaction, or other execution condition applies.
    function withdrawRemaining(uint256 planId) external nonReentrant {
        Plan storage plan = _ownedPlan(planId);
        uint256 amount = plan.remaining;
        if (amount == 0) revert NothingToWithdraw();
        plan.remaining = 0;
        emit Withdrawn(planId, plan.owner, amount);
        IERC20(plan.token).safeTransfer(msg.sender, amount);
    }

    /// @notice Returns whether token is exactly one of the two allowed stablecoins.
    function allowedToken(address token) public view returns (bool) {
        return token == usdc || token == usdt;
    }

    /// @notice Returns the full plan, rejecting unknown identifiers.
    function getPlan(uint256 planId) external view returns (Plan memory) {
        return _plan(planId);
    }

    /// @notice Returns the next interval boundary, or zero if allowed by time now.
    /// @dev Time-only view: zero does not imply that remaining budget is nonzero.
    function nextStackAt(uint256 planId) external view returns (uint256) {
        return _nextStackAt(_plan(planId));
    }

    /// @notice Quotes the next installment and floor, checking the plan slippage cap.
    /// @dev Reverts NothingToStack for exhausted plans; ignores interval and deadline.
    /// This mutable reserve quote is informational, not sandwich protection.
    function previewStack(uint256 planId, uint16 slippageBps)
        external view returns (uint256 amountIn, uint256 quotedOut, uint256 floorOut)
    {
        Plan storage plan = _plan(planId);
        _checkSlippage(plan, slippageBps);
        if (plan.remaining == 0) revert NothingToStack();
        return _preview(plan, slippageBps);
    }

    /// @notice Rejects zero addresses and addresses without deployed code.
    function _requireCode(address dependency) private view {
        if (dependency == address(0) || dependency.code.length == 0) revert InvalidDependency(dependency);
    }

    /// @notice Loads an existing plan, including an exhausted historical plan.
    function _plan(uint256 planId) private view returns (Plan storage plan) {
        plan = _plans[planId];
        if (plan.owner == address(0)) revert PlanNotFound();
    }

    /// @notice Loads a plan and requires its owner to be the current caller.
    function _ownedPlan(uint256 planId) private view returns (Plan storage plan) {
        plan = _plan(planId);
        if (plan.owner != msg.sender) revert NotPlanOwner();
    }

    /// @notice Enforces the immutable plan cap, which itself never exceeds 500 bps.
    function _checkSlippage(Plan storage plan, uint16 slippageBps) private view {
        if (slippageBps > plan.maxSlippageBps) revert SlippageTooHigh(slippageBps, plan.maxSlippageBps);
    }

    /// @notice Computes the interval gate without truncating timestamp addition.
    function _nextStackAt(Plan storage plan) private view returns (uint256) {
        if (plan.lastStackedAt == 0) return 0;
        uint256 nextAllowedAt = uint256(plan.lastStackedAt) + plan.minIntervalSeconds;
        return block.timestamp >= nextAllowedAt ? 0 : nextAllowedAt;
    }

    /// @notice Builds the only permitted swap route: plan stablecoin to WBNB.
    function _path(address token) private view returns (address[] memory path) {
        path = new address[](2);
        path[0] = token;
        path[1] = wbnb;
    }

    /// @notice Quotes a nonempty plan using validated slippage, rounding the floor down.
    /// @dev Quotient/remainder arithmetic avoids overflow in quotedOut * multiplier.
    function _preview(Plan storage plan, uint16 slippageBps)
        private view returns (uint256 amountIn, uint256 quotedOut, uint256 floorOut)
    {
        amountIn = plan.perBuyAmount < plan.remaining ? plan.perBuyAmount : plan.remaining;
        uint256[] memory amounts = IStackVaultRouter(router).getAmountsOut(amountIn, _path(plan.token));
        if (amounts.length != 2) revert InvalidRouterAmounts();
        quotedOut = amounts[1];
        uint256 multiplier = 10000 - uint256(slippageBps);
        floorOut = (quotedOut / 10000) * multiplier + ((quotedOut % 10000) * multiplier) / 10000;
    }

    /// @notice Pulls only from msg.sender with exact allowance, receipt, and final zero allowance.
    function _pull(IERC20 token, uint256 amount) private {
        uint256 actual = token.allowance(msg.sender, address(this));
        if (actual != amount) revert AllowanceNotExact(amount, actual);
        uint256 beforeBalance = token.balanceOf(address(this));
        token.safeTransferFrom(msg.sender, address(this), amount);
        uint256 afterBalance = token.balanceOf(address(this));
        if (afterBalance < beforeBalance || afterBalance - beforeBalance != amount) revert InexactTransfer();
        actual = token.allowance(msg.sender, address(this));
        if (actual != 0) revert AllowanceNotExact(0, actual);
    }

    /// @notice Grants one exact allowance, swaps directly to the owner, then clears and verifies it.
    /// @dev The genuine router is trusted for BNB delivery; returned output is also checked.
    function _swap(Plan storage plan, uint256 amountIn, uint256 amountOutMin, uint256 deadline)
        private returns (uint256 bnbOut)
    {
        IERC20 token = IERC20(plan.token);
        token.forceApprove(router, amountIn);
        uint256 beforeBalance = token.balanceOf(address(this));
        uint256[] memory amounts = IStackVaultRouter(router).swapExactTokensForETH(
            amountIn, amountOutMin, _path(plan.token), plan.owner, deadline
        );
        token.forceApprove(router, 0);
        uint256 actual = token.allowance(address(this), router);
        if (actual != 0) revert AllowanceNotExact(0, actual);
        uint256 afterBalance = token.balanceOf(address(this));
        if (afterBalance > beforeBalance || beforeBalance - afterBalance != amountIn) revert InexactSpend();
        if (amounts.length != 2) revert InvalidRouterAmounts();
        bnbOut = amounts[1];
        if (bnbOut < amountOutMin) revert OutputBelowMinimum();
    }
}
