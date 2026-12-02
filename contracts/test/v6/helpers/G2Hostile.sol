// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Circle} from "../../../Circle.sol";
import {StackVault} from "../../../StackVault.sol";
import {TontineGenesisII} from "../../../TontineGenesisII.sol";

/// A hand-made "circle": reports isMember = true for everybody. It is NOT registered with the factory.
contract G2FakeCircle {
    struct MemberStatus {
        bool isMember;
        uint8 slot;
        uint128 bond;
        uint8 nextRound;
        bool defaulted;
        bool bondWithdrawn;
        bool payoutClaimed;
        uint128 owed;
        bool shortfallOpen;
        uint8 pendingNotices;
    }

    function memberStatus(address) external pure returns (MemberStatus memory r) {
        r.isMember = true;
    }

    /// A hostile contract may also claim to be a factory.
    function isCircle(address) external pure returns (bool) {
        return true;
    }
}

/// Contract wallet with NO ERC721 receiver hook. It can join a circle, create + stack a plan and mint.
contract G2Wallet {
    receive() external payable {}

    function join(Circle c) external {
        IERC20 t = IERC20(address(c.token()));
        t.approve(address(c), c.requiredBond(address(this)));
        c.join();
    }

    function mintCircle(TontineGenesisII g, address circle) external {
        g.mintWithCircle(circle);
    }

    function mintPlan(TontineGenesisII g, uint256 planId) external {
        g.mintWithPlan(planId);
    }

    function plan(StackVault v, IERC20 t, uint256 total, uint256 per) external returns (uint256 id) {
        t.approve(address(v), total);
        id = v.createPlan(address(t), total, per, 1 days, 100);
    }

    function stack(StackVault v, uint256 id) external {
        v.stack(id, 0, 0, block.timestamp + 1 hours);
    }

    function move(TontineGenesisII g, address to, uint256 id) external {
        g.transferFrom(address(this), to, id);
    }
}

/// Receiver whose hook always reverts: minting must still work because _mint never calls the hook.
contract G2RevertingReceiver {
    uint256 public hookCalls;

    function join(Circle c) external {
        IERC20 t = IERC20(address(c.token()));
        t.approve(address(c), c.requiredBond(address(this)));
        c.join();
    }

    function mintCircle(TontineGenesisII g, address circle) external {
        g.mintWithCircle(circle);
    }

    function onERC721Received(address, address, uint256, bytes calldata) external returns (bytes4) {
        ++hookCalls;
        revert("hook must not be called");
    }
}
