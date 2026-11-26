// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Circle} from "../../../Circle.sol";
import {CircleFactory} from "../../../CircleFactory.sol";
import {ReputationRegistry} from "../../../ReputationRegistry.sol";
import {IReputationRegistry} from "../../../interfaces/IReputationRegistry.sol";
import {MockStable} from "../../../mocks/MockStable.sol";
import {MockAgentId} from "../../../mocks/MockAgentId.sol";

/// Shared fixture: mock identity + two 18-decimal stables + real registry + real factory, 24 funded users.
/// Every user holds exactly one Agent ID (the real one is soulbound, so wallet == person).
abstract contract V2Base is Test {
    uint256 internal constant C = 100e18;
    uint32 internal constant D = 7 days;
    uint32 internal constant G = 2 days;
    uint256 internal constant NUSERS = 24;
    uint256 internal constant FUNDS = 1_000_000e18;

    MockAgentId internal agent;
    MockStable internal usdc;
    MockStable internal usdt;
    ReputationRegistry internal registry;
    CircleFactory internal factory;
    address[] internal u;
    address internal stranger = makeAddr("stranger"); // no Agent ID, no seat

    function setUp() public virtual {
        vm.warp(1_700_000_000);
        agent = new MockAgentId();
        usdc = new MockStable();
        usdt = new MockStable();
        address factoryAddr = vm.computeCreateAddress(address(this), vm.getNonce(address(this)) + 1);
        registry = new ReputationRegistry(factoryAddr, _tiers(), 5);
        factory = new CircleFactory(address(agent), address(registry), address(usdc), address(usdt));
        assertEq(address(factory), factoryAddr, "factory address precomputed");
        for (uint256 i; i < NUSERS; ++i) {
            address a = makeAddr(string.concat("user", vm.toString(i)));
            u.push(a);
            agent.mint(a, 1000 + i);
            usdc.mint(a, FUNDS);
            usdt.mint(a, FUNDS);
        }
        usdc.mint(stranger, FUNDS);
    }

    function _tiers() internal pure returns (uint16[] memory t) {
        t = new uint16[](5);
        t[0] = 10000;
        t[1] = 7500;
        t[2] = 5000;
        t[3] = 3000;
        t[4] = 1500;
    }

    // ---------- creation ----------

    function _make(address token, uint256 c, uint8 n, uint32 d, uint32 g, address creator) internal returns (Circle) {
        vm.prank(creator);
        return Circle(factory.createCircle(token, c, n, d, g));
    }

    function _mk(uint8 n) internal returns (Circle) {
        return _make(address(usdc), C, n, D, G, u[0]);
    }

    function _mkc(uint8 n, uint256 c) internal returns (Circle) {
        return _make(address(usdc), c, n, D, G, u[0]);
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

    // ---------- whole-circle drivers ----------

    /// Everyone pays every round on time; slot r claims round r.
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

    /// Creates, fills, plays and settles a fully clean circle (users 0..n-1) with the given contribution.
    function _cleanCircle(address token, uint256 c, uint8 n) internal returns (Circle ci) {
        ci = _make(token, c, n, D, G, u[0]);
        _joinAll(ci, n);
        _playClean(ci, n);
        _withdrawAll(ci, n);
    }

    function _bal(Circle c, address a) internal view returns (uint256) {
        return _tok(c).balanceOf(a);
    }

    /// Low-level probe: true when `target` dispatches this exact signature. Calls with the selector plus three
    /// zero words (so any argument list decodes). A present function either succeeds or reverts with a custom
    /// error (non-empty returndata); an absent selector on a contract with no fallback reverts with empty data.
    function _present(address target, string memory sig) internal returns (bool present) {
        (bool ok, bytes memory ret) =
            target.call(abi.encodePacked(bytes4(keccak256(bytes(sig))), bytes32(0), bytes32(0), bytes32(0)));
        present = ok || ret.length != 0;
    }

    /// Reads the registry's raw activeDefaults counter (bits 96..111 of the packed record at slot 1).
    function _activeDefaults(address who) internal view returns (uint256) {
        bytes32 slot = keccak256(abi.encode(who, uint256(1)));
        return (uint256(vm.load(address(registry), slot)) >> 96) & 0xFFFF;
    }

    function _stats(address who) internal view returns (IReputationRegistry.Stats memory) {
        return registry.stats(who);
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
