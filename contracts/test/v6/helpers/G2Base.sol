// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {V2Base} from "../../v2/helpers/V2Base.sol";
import {G2Util} from "./G2Util.sol";
import {Circle} from "../../../Circle.sol";
import {StackVault} from "../../../StackVault.sol";
import {TontineGenesisII} from "../../../TontineGenesisII.sol";
import {MockRouter} from "../../../mocks/MockRouter.sol";
import {MockStable} from "../../../mocks/MockStable.sol";

/// Real wiring: V2Base (real ReputationRegistry + CircleFactory + Circle, MockAgentId, MockStable) plus the real
/// StackVault behind a MockRouter (the V3Base wiring, re-assembled here because V2Base and V3Base both declare
/// `usdc`/`usdt`/`setUp` and cannot be inherited together). The vault uses V2Base's usdc/usdt.
abstract contract G2Base is V2Base, G2Util {
    uint256 internal constant RATE = 2e15;

    MockStable internal wbnb;
    MockRouter internal router;
    StackVault internal vault;
    TontineGenesisII internal gen;
    uint256 internal agentSeq = 50_000;
    address[] internal wallets;
    address[] internal circles;
    uint256[] internal planIds;

    function setUp() public virtual override {
        super.setUp();
        wbnb = new MockStable();
        router = new MockRouter(address(wbnb), RATE);
        vm.deal(address(router), 1e30);
        vault = new StackVault(address(router), address(wbnb), address(usdc), address(usdt));
        gen = new TontineGenesisII(address(agent), address(factory), address(vault), 0, 0);
    }

    // ---------- wallets ----------

    function _holder(address w) internal {
        agent.mint(w, ++agentSeq);
    }

    function _fund(address w) internal {
        usdc.mint(w, FUNDS);
        usdt.mint(w, FUNDS);
    }

    /// A fresh keccak wallet with an Agent ID and funds.
    function _wallet(string memory label) internal returns (address w) {
        w = _v6(label);
        _holder(w);
        _fund(w);
    }

    function _walletI(uint256 i) internal returns (address w) {
        w = _v6i(i);
        _holder(w);
        _fund(w);
    }

    // ---------- proofs ----------

    /// Joins `c` as `w` with the exact required bond.
    function _joinW(Circle c, address w) internal {
        uint256 bond = c.requiredBond(w);
        vm.startPrank(w);
        _tok(c).approve(address(c), bond);
        c.join();
        vm.stopPrank();
    }

    function _leaveW(Circle c, address w) internal {
        vm.prank(w);
        c.leave();
    }

    /// Creates a plan as `w` (exact approval) and returns its id; no purchase yet.
    function _plan(address w) internal returns (uint256 id) {
        vm.startPrank(w);
        usdc.approve(address(vault), 10e18);
        id = vault.createPlan(address(usdc), 10e18, 1e18, 1 days, 100);
        vm.stopPrank();
    }

    /// Creates a plan AND completes one purchase through the MockRouter.
    function _stackedPlan(address w) internal returns (uint256 id) {
        id = _plan(w);
        vm.prank(w);
        vault.stack(id, 0, 0, block.timestamp + 1 hours);
    }

    // ---------- mint actions ----------

    function _mintC(address w, address circle) internal returns (uint256) {
        vm.prank(w);
        gen.mintWithCircle(circle);
        return gen.mintedId(w);
    }

    function _mintP(address w, uint256 planId) internal returns (uint256) {
        vm.prank(w);
        gen.mintWithPlan(planId);
        return gen.mintedId(w);
    }

    /// Mints ALL 200 pieces with genuine proofs (no mocks, no forced state): wallets 1..120 each join one of ten real
    /// 12-seat circles; wallets 121..200 each own a real plan with a completed purchase. Piece id i belongs to
    /// wallets[i-1]; ids 1..120 are circle mints (earnedBy 1), 121..200 plan mints (earnedBy 2).
    function _fillAll() internal {
        // circles of 12 -> 10 circles for wallets 1..120
        for (uint256 k; k < 10; ++k) {
            Circle ci = _mk(12);
            circles.push(address(ci));
            for (uint256 j; j < 12; ++j) {
                uint256 i = k * 12 + j + 1;
                address w = _walletI(i);
                wallets.push(w);
                _joinW(ci, w);
            }
            assertTrue(ci.started(), "12 of 12 seats -> started");
        }
        for (uint256 i = 121; i <= 200; ++i) {
            address w = _walletI(i);
            wallets.push(w);
            planIds.push(_stackedPlan(w));
        }
        for (uint256 i; i < 120; ++i) {
            assertEq(_mintC(wallets[i], circles[i / 12]), i + 1, "sequential id (circle)");
        }
        for (uint256 i = 120; i < 200; ++i) {
            assertEq(_mintP(wallets[i], planIds[i - 120]), i + 1, "sequential id (plan)");
        }
    }

    function _deployAt(uint64 s, uint64 e) internal returns (TontineGenesisII) {
        return new TontineGenesisII(address(agent), address(factory), address(vault), s, e);
    }

    /// STATE SETUP ONLY (ordering tests / near-cap fuzz): forces totalMinted without minting real tokens.
    function _forceTotalMinted(TontineGenesisII g, uint256 n) internal {
        vm.store(address(g), bytes32(uint256(6)), bytes32(n)); // slot 6 = totalMinted (after the 6 ERC721 slots)
        assertEq(g.totalMinted(), n, "forced totalMinted");
    }

    /// Mocks the Agent ID balance of `w` (affects the Agent ID as seen by the collection AND the circles).
    function _mockBal(address w, uint256 n) internal {
        vm.mockCall(address(agent), abi.encodeWithSignature("balanceOf(address)", w), abi.encode(n));
    }
}

// forge-lint: disable-end(unsafe-typecast, block-timestamp)
