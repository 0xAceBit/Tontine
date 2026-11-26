// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {Test} from "forge-std/Test.sol";
import {stdStorage, StdStorage} from "forge-std/StdStorage.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {Circle, IAgentId} from "../../../Circle.sol";
import {CircleFactory} from "../../../CircleFactory.sol";
import {ReputationRegistry} from "../../../ReputationRegistry.sol";
import {IReputationRegistry} from "../../../interfaces/IReputationRegistry.sol";

/// BSC mainnet fork fixture: REAL USDT/USDC (18 decimals), REAL Agent ID, real registry + factory.
/// Skips cleanly (vm.skip) when the RPC is unreachable.
/// Wallets are keccak-derived (NOT makeAddr: those addresses can carry EIP-7702 code on BSC).
abstract contract V4Base is Test {
    using stdStorage for StdStorage;

    address internal constant AGENT = 0x60B9262456dE011F7d15a54CdD8c48bAaa8B022F;
    address internal constant ROUTER = 0x10ED43C718714eb63d5aA57B78B54704E256024E;
    address internal constant WBNB = 0xbb4CdB9CBd36B01bD1cBaEBF2De08d9173bc095c;
    address internal constant USDT = 0x55d398326f99059fF775485246999027B3197955;
    address internal constant USDC = 0x8AC76a51cc950d9822D68b83fE1Ad97B32Cd580d;

    /// Hard-coded recent BSC block = latest at (re-)pin time (135_445_211) minus ~50, so a public (non-archive)
    /// node still serves its state. To re-pin when the node prunes it:
    ///   cast block-number --rpc-url https://bsc-rpc.publicnode.com   # then subtract ~50
    /// Foundry's on-disk fork cache serves later runs without the network.
    uint256 internal constant PINNED_BLOCK = 135_455_230;

    uint256 internal constant C = 100e18;
    uint32 internal constant D = 7 days;
    uint32 internal constant G = 2 days;
    uint256 internal constant NUSERS = 12;
    uint256 internal constant FUNDS = 1_000_000e18;

    ReputationRegistry internal registry;
    CircleFactory internal factory;
    address[] internal u;
    address internal stranger = _w("stranger"); // no Agent ID, no seat

    function _w(string memory label) internal pure returns (address) {
        return address(uint160(uint256(keccak256(abi.encode("circle.v4.fork", label)))));
    }

    /// Gas tests override this to write the REAL Agent ID balance slot instead of mocking the read.
    function _mockAgent() internal pure virtual returns (bool) {
        return true;
    }

    function setUp() public virtual {
        string memory url = vm.envOr("BSC_RPC_URL", string("https://bsc-rpc.publicnode.com"));
        try vm.createSelectFork(url, vm.envOr("BSC_FORK_BLOCK", PINNED_BLOCK)) returns (uint256) {}
        catch {
            vm.skip(true);
            return;
        }
        assertEq(IERC20Metadata(USDT).decimals(), 18, "USDT 18 decimals on the fork");
        assertEq(IERC20Metadata(USDC).decimals(), 18, "USDC 18 decimals on the fork");
        address factoryAddr = vm.computeCreateAddress(address(this), vm.getNonce(address(this)) + 1);
        registry = new ReputationRegistry(factoryAddr, _tiers(), 4);
        factory = new CircleFactory(AGENT, address(registry), USDC, USDT);
        assertEq(address(factory), factoryAddr, "factory address precomputed");
        for (uint256 i; i < NUSERS; ++i) {
            address a = _w(string.concat("user", vm.toString(i)));
            assertEq(a.code.length, 0, "wallet must be a plain EOA");
            u.push(a);
            _fund(a);
            if (_mockAgent()) _mockHolder(a, 1);
            else _realHolder(a);
        }
        assertEq(stranger.code.length, 0, "stranger must be a plain EOA");
        _fund(stranger);
    }

    function _tiers() internal pure returns (uint16[] memory t) {
        t = new uint16[](5);
        t[0] = 10000;
        t[1] = 7500;
        t[2] = 5000;
        t[3] = 3000;
        t[4] = 1500;
    }

    function _fund(address a) internal {
        deal(USDT, a, FUNDS);
        deal(USDC, a, FUNDS);
    }

    function _mockHolder(address a, uint256 n) internal {
        vm.mockCall(AGENT, abi.encodeWithSelector(IAgentId.balanceOf.selector, a), abi.encode(n));
    }

    function _realHolder(address a) internal {
        stdstore.target(AGENT).sig("balanceOf(address)").with_key(a).checked_write(uint256(1));
    }

    // ---------- creation ----------

    function _make(address token, uint256 c, uint8 n, uint32 d, uint32 g, address creator) internal returns (Circle) {
        vm.prank(creator);
        return Circle(factory.createCircle(token, c, n, d, g));
    }

    function _mk(address token, uint8 n) internal returns (Circle) {
        return _make(token, C, n, D, G, u[0]);
    }

    // ---------- actions (exact allowance, as the contract demands) ----------

    function _tok(Circle c) internal view returns (IERC20) {
        return IERC20(address(c.token()));
    }

    function _join(Circle c, uint256 i) internal {
        uint256 bond = c.requiredBond(u[i]);
        vm.startPrank(u[i]);
        _tok(c).approve(address(c), bond);
        c.join();
        vm.stopPrank();
    }

    function _joinAll(Circle c, uint256 n) internal {
        for (uint256 i; i < n; ++i) _join(c, i);
    }

    function _pay(Circle c, uint256 i) internal {
        vm.startPrank(u[i]);
        _tok(c).approve(address(c), c.contribution());
        c.contribute();
        vm.stopPrank();
    }

    function _claim(Circle c, uint256 i) internal {
        vm.prank(u[i]);
        c.claimPayout();
    }

    function _cover(Circle c, uint256 i) internal {
        vm.prank(stranger);
        c.coverDefault(u[i]);
    }

    function _repay(Circle c, uint256 i) internal {
        uint128 owed = c.memberStatus(u[i]).owed;
        vm.startPrank(u[i]);
        _tok(c).approve(address(c), owed);
        c.repayShortfall();
        vm.stopPrank();
    }

    function _withdraw(Circle c, uint256 i) internal {
        vm.prank(u[i]);
        c.withdrawBond();
    }

    // ---------- schedule ----------

    function _open(Circle c, uint256 r) internal view returns (uint256) {
        return uint256(c.startTime()) + r * c.roundDuration();
    }

    /// Scheduled round end (on-time cutoff).
    function _end(Circle c, uint256 r) internal view returns (uint256) {
        return uint256(c.startTime()) + (r + 1) * c.roundDuration();
    }

    /// Last second a payment is accepted (end + grace).
    function _dl(Circle c, uint256 r) internal view returns (uint256) {
        return _end(c, r) + c.graceDuration();
    }

    function _warpTo(uint256 t) internal {
        if (t > block.timestamp) vm.warp(t);
    }

    // ---------- whole-circle drivers (members are u[from .. from+n-1]) ----------

    function _playClean(Circle c, uint256 n) internal {
        for (uint256 r; r < n; ++r) {
            _warpTo(_open(c, r));
            for (uint256 i; i < n; ++i) _pay(c, i);
            _claim(c, r);
        }
    }

    function _withdrawAll(Circle c, uint256 n) internal {
        for (uint256 i; i < n; ++i) _withdraw(c, i);
    }

    /// Creates, fills, plays and settles a fully clean circle (users 0..n-1).
    function _cleanCircle(address token, uint256 c, uint8 n) internal returns (Circle ci) {
        ci = _make(token, c, n, D, G, u[0]);
        _joinAll(ci, n);
        _playClean(ci, n);
        _withdrawAll(ci, n);
    }

    /// Everyone skips everything: wait past the last deadline, then a third party covers every miss.
    function _skipAllAndCover(Circle ci, uint256 n) internal {
        _warpTo(_dl(ci, n - 1) + 1);
        for (uint256 i; i < n; ++i) {
            for (uint256 r; r < n; ++r) _cover(ci, i);
        }
    }

    function _bal(address token, address a) internal view returns (uint256) {
        return IERC20(token).balanceOf(a);
    }

    function _ceilBond(uint256 c, uint256 n, uint256 factorBps) internal pure returns (uint256) {
        return (c * (n - 1) * factorBps + 9999) / 10000;
    }

    /// Everything a circle owes: remaining bonds + unclaimed pots + unpaid top-ups.
    function _liabilities(Circle c, address[] memory ms) internal view returns (uint256 s) {
        for (uint256 i; i < ms.length; ++i) s += c.memberStatus(ms[i]).bond;
        for (uint256 r; r < c.memberCount(); ++r) {
            Circle.RoundInfo memory ri = c.roundInfo(r);
            if (!ri.claimed) s += ri.pot;
            s += ri.topUpFunded - ri.topUpPaid;
        }
    }

    function _assertSolvent(Circle c, address[] memory ms, string memory why) internal view {
        assertEq(IERC20(address(c.token())).balanceOf(address(c)), _liabilities(c, ms), why);
    }

    function _stats(address who) internal view returns (IReputationRegistry.Stats memory) {
        return registry.stats(who);
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
