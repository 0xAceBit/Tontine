// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {TontineGenesisII} from "../../../TontineGenesisII.sol";
import {Circle} from "../../../Circle.sol";
import {MockAgentId} from "../../../mocks/MockAgentId.sol";

/// Invariant handler: a pool of wallets (members of real open circles, owners of real stacked plans, and
/// outsiders) that attempt mints with right and wrong proofs, leave/rejoin circles, flip their Agent ID balance
/// and move pieces. Every revert must be one of the contract's documented errors (anything else sets badRevert).
contract G2Handler is Test {
    TontineGenesisII public immutable gen;
    MockAgentId public immutable agent;
    uint256 public immutable base;

    address[] public actors;
    address[] public circleOf; // zero for plan owners / outsiders
    uint256[] public planOf; // zero for circle members / outsiders
    address[] public circles;
    uint256[] public planIds;

    address[] public minters;
    uint8[] public pathOf;
    uint256 public okMints;
    uint256 public badRevert;

    constructor(TontineGenesisII g, MockAgentId a, uint256 base_) {
        gen = g;
        agent = a;
        base = base_;
    }

    function addActor(address w, address circle, uint256 plan) external {
        actors.push(w);
        circleOf.push(circle);
        planOf.push(plan);
    }

    function addCircle(address c) external {
        circles.push(c);
    }

    function addPlan(uint256 p) external {
        planIds.push(p);
    }

    function poolSize() external view returns (uint256) {
        return actors.length;
    }

    function mintersLength() external view returns (uint256) {
        return minters.length;
    }

    function _known(bytes4 s) internal pure returns (bool) {
        return s == TontineGenesisII.AlreadyMinted.selector || s == TontineGenesisII.NotCircleMember.selector
            || s == TontineGenesisII.NotPlanOwner.selector || s == TontineGenesisII.NoPurchaseYet.selector
            || s == TontineGenesisII.SoldOut.selector || s == TontineGenesisII.NoAgentId.selector
            || s == TontineGenesisII.CircleNotFromFactory.selector;
    }

    function _record(uint256 i, uint8 path) internal {
        minters.push(actors[i]);
        pathOf.push(path);
        ++okMints;
    }

    function _fail(bytes memory err) internal {
        if (err.length < 4 || !_known(bytes4(err))) ++badRevert;
    }

    function mintCircle(uint256 a, uint256 c) external {
        uint256 i = a % actors.length;
        address circle = (c % 3 != 0 && circleOf[i] != address(0)) ? circleOf[i] : circles[c % circles.length];
        vm.prank(actors[i]);
        try gen.mintWithCircle(circle) {
            _record(i, 1);
        } catch (bytes memory err) {
            _fail(err);
        }
    }

    function mintPlan(uint256 a, uint256 p) external {
        uint256 i = a % actors.length;
        uint256 id = (p % 3 != 0 && planOf[i] != 0) ? planOf[i] : planIds[p % planIds.length];
        vm.prank(actors[i]);
        try gen.mintWithPlan(id) {
            _record(i, 2);
        } catch (bytes memory err) {
            _fail(err);
        }
    }

    function mintGarbage(uint256 a, address fake) external {
        uint256 i = a % actors.length;
        vm.prank(actors[i]);
        try gen.mintWithCircle(fake) {
            _record(i, 1); // can only succeed if `fake` happens to be a real circle seating the actor
        } catch (bytes memory err) {
            _fail(err);
        }
    }

    function leaveCircle(uint256 a) external {
        uint256 i = a % actors.length;
        if (circleOf[i] == address(0)) return;
        vm.prank(actors[i]);
        try Circle(circleOf[i]).leave() {} catch {}
    }

    function rejoinCircle(uint256 a) external {
        uint256 i = a % actors.length;
        if (circleOf[i] == address(0)) return;
        Circle ci = Circle(circleOf[i]);
        address w = actors[i];
        vm.startPrank(w);
        try IERC20(address(ci.token())).approve(address(ci), ci.requiredBond(w)) {} catch {}
        try ci.join() {} catch {}
        vm.stopPrank();
    }

    function agentOff(uint256 a) external {
        address w = actors[a % actors.length];
        vm.mockCall(address(agent), abi.encodeWithSignature("balanceOf(address)", w), abi.encode(uint256(0)));
    }

    function agentOn() external {
        vm.clearMockedCalls();
    }

    function transferPiece(uint256 from, uint256 to) external {
        address f = actors[from % actors.length];
        uint256 id = gen.mintedId(f);
        if (id == 0) return;
        try gen.ownerOf(id) returns (address o) {
            if (o != f) return;
        } catch {
            return;
        }
        vm.prank(f);
        gen.transferFrom(f, actors[to % actors.length], id);
    }
}
