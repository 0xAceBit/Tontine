// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {Test} from "forge-std/Test.sol";
import {Circle} from "../../Circle.sol";
import {MockAgentId} from "../../mocks/MockAgentId.sol";
import {MockStable} from "../../mocks/MockStable.sol";
import {StubRegistry} from "./helpers/StubRegistry.sol";

/// The shared fixtures themselves: the Agent ID mock is a non-transferable identity (what the circle's gate needs)
/// and an ID minted the way the real contract does (token id == keccak256(handle)) satisfies the same gate.
contract MocksTest is Test {
    MockAgentId internal agent;
    MockStable internal tok;
    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");

    function setUp() public {
        agent = new MockAgentId();
        tok = new MockStable();
    }

    function test_AgentId_MintAndHandleBalances() public {
        agent.mint(alice, 7);
        assertEq(agent.balanceOf(alice), 1);
        assertEq(agent.ownerOf(7), alice);
        agent.mintHandle(alice, "alice.arc");
        assertEq(agent.balanceOf(alice), 2);
        assertEq(agent.ownerOf(uint256(keccak256(bytes("alice.arc")))), alice);
        assertEq(agent.handleOf(alice), "alice.arc");
        assertEq(agent.balanceOf(bob), 0);
    }

    function test_AgentId_RejectsDuplicatesAndZeroAddress() public {
        agent.mint(alice, 7);
        vm.expectRevert(abi.encodeWithSelector(MockAgentId.AlreadyMinted.selector, 7));
        agent.mint(bob, 7);
        agent.mintHandle(alice, "x");
        vm.expectRevert(abi.encodeWithSelector(MockAgentId.AlreadyMinted.selector, uint256(keccak256(bytes("x")))));
        agent.mintHandle(bob, "x");
        vm.expectRevert(MockAgentId.ZeroAddress.selector);
        agent.mint(address(0), 8);
        vm.expectRevert(MockAgentId.ZeroAddress.selector);
        agent.balanceOf(address(0));
        vm.expectRevert(abi.encodeWithSelector(MockAgentId.NonexistentToken.selector, 99));
        agent.ownerOf(99);
    }

    function test_AgentId_HasNoTransferSurface() public {
        // soulbound: none of the ERC-721 movement selectors exist on the mock
        bytes4[5] memory sels = [
            bytes4(keccak256("transferFrom(address,address,uint256)")),
            bytes4(keccak256("safeTransferFrom(address,address,uint256)")),
            bytes4(keccak256("safeTransferFrom(address,address,uint256,bytes)")),
            bytes4(keccak256("approve(address,uint256)")),
            bytes4(keccak256("setApprovalForAll(address,bool)"))
        ];
        for (uint256 i; i < sels.length; ++i) {
            (bool ok,) = address(agent).call(abi.encodePacked(sels[i], bytes32(0), bytes32(0), bytes32(0)));
            assertFalse(ok);
        }
        agent.mint(alice, 1);
        assertEq(agent.ownerOf(1), alice);
    }

    function test_Circle_AcceptsHandleMintedIdentity() public {
        StubRegistry stub = new StubRegistry();
        Circle c = new Circle(
            Circle.Config(
                address(agent), address(stub), address(tok), uint128(100e18), 3, 7 days, 2 days, bytes32(0), address(this)
            )
        );
        agent.mintHandle(alice, "alice.arc");
        tok.mint(alice, 1_000e18);
        uint256 bond = c.requiredBond(alice);
        vm.startPrank(alice);
        tok.approve(address(c), bond);
        c.join();
        vm.stopPrank();
        assertTrue(c.memberStatus(alice).isMember);
        // bob has no ID at all
        tok.mint(bob, 1_000e18);
        vm.startPrank(bob);
        tok.approve(address(c), bond);
        vm.expectRevert(Circle.NoAgentId.selector);
        c.join();
        vm.stopPrank();
    }

    function test_Stable_Is18DecimalsAndMintable() public {
        assertEq(tok.decimals(), 18);
        tok.mint(alice, 5);
        assertEq(tok.balanceOf(alice), 5);
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
