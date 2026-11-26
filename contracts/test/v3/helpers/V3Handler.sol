// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {StackVault} from "../../../StackVault.sol";
import {MockRouter} from "../../../mocks/MockRouter.sol";
import {MockStable} from "../../../mocks/MockStable.sol";

/// Invariant handler: random creates / stacks / withdrawals / time / rate moves by three owners.
contract V3Handler is Test {
    StackVault public vault;
    MockRouter public router;
    MockStable public usdc;
    MockStable public usdt;
    address[3] public actors;
    uint256[] public ids;

    uint256 public ghostDeposited;
    uint256 public ghostSwapped;
    uint256 public ghostWithdrawn;
    uint256 public ghostStacks;
    uint256 public ghostBnbOut;

    constructor(StackVault v, MockRouter r, MockStable c, MockStable t, address[3] memory a) {
        vault = v;
        router = r;
        usdc = c;
        usdt = t;
        actors = a;
    }

    function idsLength() external view returns (uint256) {
        return ids.length;
    }

    function create(uint256 who, uint256 tokenSeed, uint256 total, uint256 per, uint256 interval, uint256 bps) external {
        address a = actors[who % 3];
        MockStable tok = tokenSeed % 2 == 0 ? usdc : usdt;
        total = bound(total, 1e6, 1e24);
        per = bound(per, 1, total);
        interval = bound(interval, 0, 3 days);
        bps = bound(bps, 1, 500);
        vm.startPrank(a);
        tok.approve(address(vault), total);
        uint256 id = vault.createPlan(address(tok), total, per, uint32(interval), uint16(bps));
        vm.stopPrank();
        ids.push(id);
        ghostDeposited += total;
    }

    function stack(uint256 idSeed, uint256 bps, uint256 minOut, uint256 dt) external {
        if (ids.length == 0) return;
        uint256 id = ids[idSeed % ids.length];
        StackVault.Plan memory p = vault.getPlan(id);
        vm.warp(block.timestamp + bound(dt, 0, 2 days));
        bps = bound(bps, 0, p.maxSlippageBps);
        // mostly 0 (floor only); sometimes a modest caller minimum; occasionally an absurd one
        minOut = minOut % 8 == 0 ? bound(minOut, 0, 1e24) : minOut % 4 == 0 ? bound(minOut, 0, 1e9) : 0;
        uint256 before = IERC20(p.token).balanceOf(address(vault));
        uint256 bnb = p.owner.balance;
        vm.prank(p.owner);
        try vault.stack(id, uint16(bps), minOut, block.timestamp + 1) {
            ghostSwapped += before - IERC20(p.token).balanceOf(address(vault));
            ghostBnbOut += p.owner.balance - bnb;
            ghostStacks++;
        } catch {}
    }

    function withdraw(uint256 idSeed) external {
        if (ids.length == 0 || idSeed % 8 != 0) return; // withdraw is rarer so stacks accumulate
        uint256 id = ids[idSeed % ids.length];
        StackVault.Plan memory p = vault.getPlan(id);
        vm.prank(p.owner);
        try vault.withdrawRemaining(id) {
            ghostWithdrawn += p.remaining;
        } catch {}
    }

    function wrongCaller(uint256 idSeed, uint256 who, bool doStack) external {
        if (ids.length == 0) return;
        uint256 id = ids[idSeed % ids.length];
        address owner_ = vault.getPlan(id).owner;
        address c = actors[who % 3];
        if (c == owner_) return;
        vm.prank(c);
        if (doStack) {
            (bool ok,) = address(vault).call(abi.encodeCall(StackVault.stack, (id, 0, 0, block.timestamp + 1)));
            assertFalse(ok, "non-owner stacked");
        } else {
            (bool ok,) = address(vault).call(abi.encodeCall(StackVault.withdrawRemaining, (id)));
            assertFalse(ok, "non-owner withdrew");
        }
    }

    function moveRate(uint256 r) external {
        router.setRate(bound(r, 1e12, 1e19));
    }

    function sumRemaining(address token) external view returns (uint256 s) {
        for (uint256 i; i < ids.length; ++i) {
            StackVault.Plan memory p = vault.getPlan(ids[i]);
            if (p.token == token) s += p.remaining;
        }
    }

    function sumRemainingAll() external view returns (uint256 s) {
        for (uint256 i; i < ids.length; ++i) {
            s += vault.getPlan(ids[i]).remaining;
        }
    }
}

// forge-lint: disable-end(unsafe-typecast, block-timestamp)
