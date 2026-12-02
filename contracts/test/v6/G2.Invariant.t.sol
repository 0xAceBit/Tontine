// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {G2Base} from "./helpers/G2Base.sol";
import {G2Handler} from "./helpers/G2Handler.sol";
import {Circle} from "../../Circle.sol";
import {TontineGenesisII} from "../../TontineGenesisII.sol";

/// Campaign over 55 wallets (30 circle members in 3 open circles, 20 plan owners with a completed purchase,
/// 5 outsiders), all holding an Agent ID. Invariants: totalMinted <= 200, ids unique and sequential, mintedId /
/// earnedBy / ownerOf consistent, only documented reverts.
contract G2InvariantTest is G2Base {
    G2Handler internal handler;

    function _base() internal pure virtual returns (uint256) {
        return 0;
    }

    function setUp() public virtual override {
        super.setUp();
        if (_base() != 0) _forceTotalMinted(gen, _base()); // near-cap campaign: state setup only
        handler = new G2Handler(gen, agent, _base());
        for (uint256 k; k < 3; ++k) {
            Circle ci = _mk(12); // 10 of 12 seats: stays OPEN so members can leave and rejoin
            handler.addCircle(address(ci));
            for (uint256 j; j < 10; ++j) {
                address w = _walletI(k * 10 + j + 1);
                _joinW(ci, w);
                handler.addActor(w, address(ci), 0);
            }
        }
        for (uint256 i; i < 20; ++i) {
            address w = _walletI(31 + i);
            uint256 pid = _stackedPlan(w);
            handler.addPlan(pid);
            handler.addActor(w, address(0), pid);
        }
        for (uint256 i; i < 5; ++i) {
            handler.addActor(_walletI(51 + i), address(0), 0);
        }
        targetContract(address(handler));
        bytes4[] memory sel = new bytes4[](8);
        sel[0] = G2Handler.mintCircle.selector;
        sel[1] = G2Handler.mintPlan.selector;
        sel[2] = G2Handler.mintGarbage.selector;
        sel[3] = G2Handler.leaveCircle.selector;
        sel[4] = G2Handler.rejoinCircle.selector;
        sel[5] = G2Handler.agentOff.selector;
        sel[6] = G2Handler.agentOn.selector;
        sel[7] = G2Handler.transferPiece.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: sel}));
    }

    /// forge-config: default.invariant.runs = 48
    /// forge-config: default.invariant.depth = 120
    function invariant_TotalMintedNeverAboveCap() public view {
        assertLe(gen.totalMinted(), 200);
    }

    /// forge-config: default.invariant.runs = 48
    /// forge-config: default.invariant.depth = 120
    function invariant_TotalMintedEqualsSuccessfulMints() public view {
        assertEq(gen.totalMinted(), _base() + handler.okMints());
    }

    /// forge-config: default.invariant.runs = 48
    /// forge-config: default.invariant.depth = 120
    function invariant_IdsUniqueSequentialAndConsistent() public view {
        uint256 n = handler.mintersLength();
        for (uint256 i; i < n; ++i) {
            address m = handler.minters(i);
            uint256 id = gen.mintedId(m);
            assertEq(id, _base() + i + 1, "ids are assigned sequentially, never reused");
            assertLe(id, 200);
            assertEq(gen.earnedBy(id), handler.pathOf(i), "earnedBy is the path actually used");
            assertTrue(gen.earnedBy(id) == 1 || gen.earnedBy(id) == 2);
            assertTrue(gen.ownerOf(id) != address(0));
            assertTrue(gen.hasMinted(m));
        }
        assertEq(gen.earnedBy(_base() + n + 1), 0, "next id unminted");
    }

    /// forge-config: default.invariant.runs = 48
    /// forge-config: default.invariant.depth = 120
    function invariant_NonMintersHaveNoRecord_AndBalancesAddUp() public view {
        uint256 pool = handler.poolSize();
        uint256 minted;
        uint256 balances;
        for (uint256 i; i < pool; ++i) {
            address w = handler.actors(i);
            if (gen.mintedId(w) != 0) ++minted;
            balances += gen.balanceOf(w);
        }
        assertEq(minted, handler.okMints(), "records == successful mints");
        assertEq(balances, handler.okMints(), "transfers stay inside the pool: balances sum to mints");
    }

    /// forge-config: default.invariant.runs = 48
    /// forge-config: default.invariant.depth = 120
    function invariant_OnlyDocumentedReverts() public view {
        assertEq(handler.badRevert(), 0);
    }
}

/// Same campaign starting at 170 pieces already minted so the 200 cap is actually reachable.
/// forge-config: default.invariant.runs = 48
/// forge-config: default.invariant.depth = 120
contract G2InvariantNearCapTest is G2InvariantTest {
    function _base() internal pure override returns (uint256) {
        return 170;
    }

    /// The campaign's pool really can fill the remaining 30 pieces, after which SoldOut wins.
    function test_NearCap_PoolCanReachTheCap_ThenSoldOut() public {
        for (uint256 i; i < 30; ++i) {
            address w = handler.actors(i);
            address ci = handler.circleOf(i); // read BEFORE the prank: vm.prank only covers the next external call
            vm.prank(w);
            gen.mintWithCircle(ci);
        }
        assertEq(gen.totalMinted(), 200);
        address late = handler.actors(30);
        uint256 pid = handler.planOf(30);
        vm.prank(late);
        vm.expectRevert(TontineGenesisII.SoldOut.selector);
        gen.mintWithPlan(pid);
        assertEq(gen.mintedId(handler.actors(29)), 200);
    }
}

// forge-lint: disable-end(unsafe-typecast, block-timestamp)
