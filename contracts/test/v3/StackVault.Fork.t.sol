// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {Test} from "forge-std/Test.sol";
import {console} from "forge-std/console.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {StackVault} from "../../StackVault.sol";

interface IPancakeRouterFull {
    function WETH() external view returns (address);
    function factory() external view returns (address);
    function getAmountsOut(uint256 amountIn, address[] calldata path) external view returns (uint256[] memory);
    function swapExactTokensForTokens(uint256 amountIn, uint256 amountOutMin, address[] calldata path, address to, uint256 deadline)
        external
        returns (uint256[] memory);
}

interface IPancakeFactoryLike {
    function getPair(address a, address b) external view returns (address);
}

interface IPancakePairLike {
    function token0() external view returns (address);
    function getReserves() external view returns (uint112, uint112, uint32);
}

/// Sandwich attacker: front-runs by selling the user's input token into the same pool, back-runs by buying it back.
contract SandwichAttacker {
    using SafeERC20 for IERC20;

    IPancakeRouterFull internal immutable r;
    address internal immutable wbnb;

    constructor(address router_, address wbnb_) {
        r = IPancakeRouterFull(router_);
        wbnb = wbnb_;
    }

    function frontRun(address token, uint256 amount) external {
        address[] memory p = new address[](2);
        p[0] = token;
        p[1] = wbnb;
        IERC20(token).forceApprove(address(r), amount);
        r.swapExactTokensForTokens(amount, 0, p, address(this), block.timestamp + 1);
    }

    function backRun(address token) external returns (uint256 tokenOut) {
        address[] memory p = new address[](2);
        p[0] = wbnb;
        p[1] = token;
        uint256 w = IERC20(wbnb).balanceOf(address(this));
        IERC20(wbnb).forceApprove(address(r), w);
        r.swapExactTokensForTokens(w, 0, p, address(this), block.timestamp + 1);
        tokenOut = IERC20(token).balanceOf(address(this));
    }
}

/// BSC mainnet fork tests against the real PancakeSwap V2 router and real USDT / USDC.
/// Skips cleanly (instead of failing) when the RPC is unreachable.
contract StackVaultForkTest is Test {
    address internal constant ROUTER = 0x10ED43C718714eb63d5aA57B78B54704E256024E;
    address internal constant WBNB = 0xbb4CdB9CBd36B01bD1cBaEBF2De08d9173bc095c;
    address internal constant USDT = 0x55d398326f99059fF775485246999027B3197955;
    address internal constant USDC = 0x8AC76a51cc950d9822D68b83fE1Ad97B32Cd580d;

    /// Hard-coded recent BSC block (latest at authoring time minus ~50 so a public node still serves its
    /// state). Public non-archive nodes prune old state: if this block ages out, re-pin it to
    /// `cast block-number --rpc-url https://bsc-rpc.publicnode.com` minus ~50. Foundry's fork cache then
    /// serves later runs without the network.
    uint256 internal constant PINNED_BLOCK = 135_455_230;

    uint256 internal constant TOTAL = 10_000e18;
    uint256 internal constant PER = 1_000e18;

    StackVault internal vault;
    // NOTE: not makeAddr(): forge-std makeAddr keys are public, and on live BSC the makeAddr("alice") address
    // carries an EIP-7702 delegation to a sweeper that forwards any BNB it receives, which would hide the
    // owner's BNB balance change. These addresses have no known key and must have no code (asserted in setUp).
    address internal alice = address(uint160(uint256(keccak256("StackVault.v3.fork.alice"))));
    address internal bob = address(uint160(uint256(keccak256("StackVault.v3.fork.bob"))));
    address internal mallory = address(uint160(uint256(keccak256("StackVault.v3.fork.mallory"))));

    function setUp() public {
        string memory url = vm.envOr("BSC_RPC_URL", string("https://bsc-rpc.publicnode.com"));
        try vm.createSelectFork(url, vm.envOr("BSC_FORK_BLOCK", PINNED_BLOCK)) returns (uint256) {}
        catch {
            vm.skip(true);
            return;
        }
        vault = new StackVault(ROUTER, WBNB, USDC, USDT);
        assertEq(alice.code.length, 0, "alice must be a plain EOA");
        assertEq(alice.balance, 0, "alice starts with no BNB");
        deal(USDT, alice, 5_000_000e18);
        deal(USDC, alice, 5_000_000e18);
        deal(USDT, bob, 1_000_000e18);
    }

    // ---------- helpers ----------

    function _create(address who, address token, uint256 total, uint256 per, uint32 interval, uint16 bps)
        internal
        returns (uint256 id)
    {
        vm.startPrank(who);
        IERC20(token).approve(address(vault), total);
        id = vault.createPlan(token, total, per, interval, bps);
        vm.stopPrank();
    }

    function _path(address token) internal pure returns (address[] memory p) {
        p = new address[](2);
        p[0] = token;
        p[1] = WBNB;
    }

    function _quote(address token, uint256 amountIn) internal view returns (uint256) {
        return IPancakeRouterFull(ROUTER).getAmountsOut(amountIn, _path(token))[1];
    }

    function _assertVaultClean(address token) internal view {
        assertEq(address(vault).balance, 0, "vault holds BNB");
        assertEq(IERC20(token).allowance(address(vault), ROUTER), 0, "router allowance");
    }

    // ---------- (a) deploy against the real router, stack with USDT and USDC ----------

    function test_Fork_DeployAgainstRealRouter() public view {
        assertEq(IPancakeRouterFull(ROUTER).WETH(), WBNB);
        assertEq(vault.router(), ROUTER);
        assertEq(vault.wbnb(), WBNB);
        assertEq(vault.usdc(), USDC);
        assertEq(vault.usdt(), USDT);
    }

    function _stackAndCheck(address token) internal {
        uint256 id = _create(alice, token, TOTAL, PER, 1 days, 100);
        (uint256 amountIn, uint256 quoted, uint256 floorOut) = vault.previewStack(id, 50);
        assertEq(amountIn, PER);
        assertGt(quoted, 0);
        uint256 bnbBefore = alice.balance;
        uint256 minOut = floorOut; // enforced minimum (caller minimum 0 -> floor)

        vm.prank(alice);
        vault.stack(id, 50, 0, block.timestamp + 1 hours);

        uint256 got = alice.balance - bnbBefore;
        assertGe(got, minOut, "owner BNB >= enforced minimum");
        assertEq(got, quoted, "same block, same reserves: output equals the quote");
        assertEq(vault.getPlan(id).remaining, TOTAL - amountIn, "remaining fell by exactly amountIn");
        assertEq(IERC20(token).balanceOf(address(vault)), TOTAL - amountIn);
        _assertVaultClean(token);
        console.log("stacked 1000 token -> wei BNB:", got);
    }

    function test_Fork_StackUsdt() public {
        _stackAndCheck(USDT);
    }

    function test_Fork_StackUsdc() public {
        _stackAndCheck(USDC);
    }

    // ---------- (b) consecutive stacks + interval ----------

    function test_Fork_TwoConsecutiveStacksWithInterval() public {
        uint256 id = _create(alice, USDT, TOTAL, PER, 1 days, 100);
        uint256 t0 = block.timestamp;
        vm.prank(alice);
        vault.stack(id, 100, 0, block.timestamp + 1 hours);
        uint256 bnb1 = alice.balance;
        assertGt(bnb1, 0);

        vm.expectRevert(abi.encodeWithSelector(StackVault.IntervalNotElapsed.selector, t0 + 1 days));
        vm.prank(alice);
        vault.stack(id, 100, 0, block.timestamp + 1 hours);

        vm.warp(t0 + 1 days - 1);
        vm.expectRevert(abi.encodeWithSelector(StackVault.IntervalNotElapsed.selector, t0 + 1 days));
        vm.prank(alice);
        vault.stack(id, 100, 0, block.timestamp + 1 hours);

        vm.warp(t0 + 1 days); // exact boundary
        vm.prank(alice);
        vault.stack(id, 100, 0, block.timestamp + 1 hours);
        assertGt(alice.balance, bnb1, "second stack paid more BNB");
        assertEq(vault.getPlan(id).remaining, TOTAL - 2 * PER);
        assertEq(vault.getPlan(id).lastStackedAt, t0 + 1 days);
        _assertVaultClean(USDT);
    }

    // ---------- (c) slippage ----------

    function test_Fork_CallerMinimumAboveAchievableRollsBack() public {
        uint256 id = _create(alice, USDT, TOTAL, PER, 1 days, 100);
        uint256 quoted = _quote(USDT, PER);
        StackVault.Plan memory before_ = vault.getPlan(id);
        vm.expectRevert(bytes("PancakeRouter: INSUFFICIENT_OUTPUT_AMOUNT"));
        vm.prank(alice);
        vault.stack(id, 100, quoted + 1, block.timestamp + 1 hours);
        StackVault.Plan memory after_ = vault.getPlan(id);
        assertEq(after_.remaining, before_.remaining, "remaining unchanged");
        assertEq(after_.lastStackedAt, before_.lastStackedAt, "lastStackedAt unchanged");
        assertEq(IERC20(USDT).balanceOf(address(vault)), TOTAL);
        assertEq(alice.balance, 0);
        _assertVaultClean(USDT);
        // and the owner can retry immediately with a fair minimum (nothing was consumed)
        vm.prank(alice);
        vault.stack(id, 100, quoted, block.timestamp + 1 hours);
        assertEq(alice.balance, quoted);
    }

    function test_Fork_SlippageAbovePlanCapReverts() public {
        uint256 id = _create(alice, USDT, TOTAL, PER, 1 days, 100);
        vm.expectRevert(abi.encodeWithSelector(StackVault.SlippageTooHigh.selector, 101, 100));
        vm.prank(alice);
        vault.stack(id, 101, 0, block.timestamp + 1 hours);
        vm.expectRevert(abi.encodeWithSelector(StackVault.SlippageTooHigh.selector, 101, 100));
        vault.previewStack(id, 101);
        assertEq(vault.getPlan(id).remaining, TOTAL);
    }

    // ---------- (d) sandwich demonstration ----------

    uint256 internal constant SAND_TOTAL = 100_000e18;

    /// Creates the victim plan (500 bps cap) and returns the off-chain quote taken BEFORE any manipulation.
    function _sandwichSetup() internal returns (uint256 id, uint256 offchainQuote, SandwichAttacker atk, uint256 frontAmt) {
        id = _create(alice, USDT, SAND_TOTAL, SAND_TOTAL, 0, 500);
        offchainQuote = _quote(USDT, SAND_TOTAL);
        atk = new SandwichAttacker(ROUTER, WBNB);
        address pair = IPancakeFactoryLike(IPancakeRouterFull(ROUTER).factory()).getPair(USDT, WBNB);
        (uint112 r0, uint112 r1,) = IPancakePairLike(pair).getReserves();
        uint256 usdtReserve = IPancakePairLike(pair).token0() == USDT ? r0 : r1;
        frontAmt = usdtReserve / 5; // push 20% of the pool's USDT in the user's direction
        console.log("pool USDT reserve (1e18):", usdtReserve / 1e18);
        console.log("attacker front-run (USDT):", frontAmt / 1e18);
        deal(USDT, address(atk), frontAmt);
    }

    function test_Fork_Sandwich_ZeroCallerMinimumLetsManipulatedTradeExecute() public {
        (uint256 id, uint256 offchainQuote, SandwichAttacker atk, uint256 frontAmt) = _sandwichSetup();
        atk.frontRun(USDT, frontAmt); // price moves against the user

        (, uint256 quotedNow, uint256 floorNow) = vault.previewStack(id, 500);
        assertLt(quotedNow, offchainQuote, "price was manipulated");

        // minAmountOut = 0: only the quote-floor (relative to the MANIPULATED quote) protects the trade.
        vm.prank(alice);
        vault.stack(id, 500, 0, block.timestamp + 1 hours);
        uint256 got = alice.balance;
        assertGe(got, floorNow, "floor is satisfied: the trade is allowed");
        uint256 lossBps = ((offchainQuote - got) * 10000) / offchainQuote;
        console.log("honest (pre-manipulation) quote, wei BNB:", offchainQuote);
        console.log("received at manipulated price, wei BNB :", got);
        console.log("USER LOSS vs honest quote, bps         :", lossBps);
        assertGt(lossBps, 500, "loss exceeds the 5% cap: the on-chain floor alone does not stop a sandwich");

        // back-run: attacker buys USDT back with the WBNB it holds
        uint256 usdtBack = atk.backRun(USDT);
        console.log("attacker USDT in  (1e18):", frontAmt / 1e18);
        console.log("attacker USDT out (1e18):", usdtBack / 1e18);
        if (usdtBack > frontAmt) console.log("attacker net profit (1e18):", (usdtBack - frontAmt) / 1e18);
        else console.log("attacker net LOSS (1e18):", (frontAmt - usdtBack) / 1e18);
    }

    function test_Fork_Sandwich_OffchainMinimumStopsIt() public {
        (uint256 id, uint256 offchainQuote, SandwichAttacker atk, uint256 frontAmt) = _sandwichSetup();
        uint256 honestMin = (offchainQuote * 9950) / 10000; // owner signs 0.5% tolerance vs the pre-manipulation quote
        atk.frontRun(USDT, frontAmt);

        vm.expectRevert(bytes("PancakeRouter: INSUFFICIENT_OUTPUT_AMOUNT"));
        vm.prank(alice);
        vault.stack(id, 500, honestMin, block.timestamp + 1 hours);

        StackVault.Plan memory p = vault.getPlan(id);
        assertEq(p.remaining, SAND_TOTAL, "whole stack rolled back");
        assertEq(p.lastStackedAt, 0);
        assertEq(alice.balance, 0);
        _assertVaultClean(USDT);
        console.log("sandwich blocked by the caller minimum; owner funds untouched");
    }

    // ---------- (e) interval / access on the fork ----------

    function test_Fork_NonOwnerCannotStackOrWithdraw() public {
        uint256 id = _create(alice, USDT, TOTAL, PER, 1 days, 100);
        address[3] memory callers = [bob, mallory, address(this)];
        for (uint256 i; i < callers.length; ++i) {
            vm.startPrank(callers[i]);
            vm.expectRevert(StackVault.NotPlanOwner.selector);
            vault.stack(id, 0, 0, block.timestamp + 1 hours);
            vm.expectRevert(StackVault.NotPlanOwner.selector);
            vault.withdrawRemaining(id);
            vm.stopPrank();
        }
        vm.expectRevert(StackVault.PlanNotFound.selector);
        vm.prank(alice);
        vault.stack(99, 0, 0, block.timestamp + 1 hours);
        assertEq(vault.getPlan(id).remaining, TOTAL);
    }

    // ---------- (f) withdrawal ----------

    function test_Fork_WithdrawRemainingReturnsUnspentExactly() public {
        uint256 id = _create(alice, USDC, TOTAL, PER, 1 days, 100);
        vm.prank(alice);
        vault.stack(id, 100, 0, block.timestamp + 1 hours);
        uint256 before_ = IERC20(USDC).balanceOf(alice);
        vm.expectEmit(true, true, false, true, address(vault));
        emit StackVault.Withdrawn(id, alice, TOTAL - PER);
        vm.prank(alice);
        vault.withdrawRemaining(id);
        assertEq(IERC20(USDC).balanceOf(alice) - before_, TOTAL - PER, "unspent returned exactly");
        assertEq(IERC20(USDC).balanceOf(address(vault)), 0);
        assertEq(vault.getPlan(id).remaining, 0);
        vm.expectRevert(StackVault.NothingToWithdraw.selector);
        vm.prank(alice);
        vault.withdrawRemaining(id);
        _assertVaultClean(USDC);
    }

    // ---------- (g) preview matches the router ----------

    function test_Fork_PreviewMatchesRouterQuote() public {
        address[2] memory toks = [USDT, USDC];
        for (uint256 i; i < toks.length; ++i) {
            uint256 id = _create(alice, toks[i], 2_500e18, 1_000e18, 0, 500);
            (uint256 amountIn, uint256 quoted, uint256 floorOut) = vault.previewStack(id, 300);
            uint256[] memory amounts = IPancakeRouterFull(ROUTER).getAmountsOut(amountIn, _path(toks[i]));
            assertEq(amountIn, 1_000e18);
            assertEq(quoted, amounts[1]);
            assertEq(floorOut, (amounts[1] * 9700) / 10000);
            // last partial installment previews the remainder
            vm.prank(alice);
            vault.stack(id, 300, 0, block.timestamp + 1 hours);
            vm.prank(alice);
            vault.stack(id, 300, 0, block.timestamp + 1 hours);
            (uint256 lastIn, uint256 lastQuoted,) = vault.previewStack(id, 300);
            assertEq(lastIn, 500e18);
            assertEq(lastQuoted, _quote(toks[i], 500e18));
        }
    }
}

// forge-lint: disable-end(unsafe-typecast, block-timestamp)
