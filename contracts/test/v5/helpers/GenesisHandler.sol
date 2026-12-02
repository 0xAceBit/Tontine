// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {TontineGenesis} from "../../../TontineGenesis.sol";
import {MockAgentId} from "../../../mocks/MockAgentId.sol";

/// Invariant driver: a pool of keccak-derived wallets (some with an Agent ID, some without) that mint
/// and trade pieces. Reverts are swallowed so the fuzzer explores state; ghosts track what really happened.
contract GenesisHandler is Test {
    uint256 public constant POOL = 80;

    TontineGenesis public immutable gen;
    MockAgentId public immutable agent;

    uint256 public agentSeq;
    uint256 public okMints;
    uint256 public rejectedMints;
    uint256 public transfers;
    address[] public minters;

    constructor(TontineGenesis g, MockAgentId a) {
        gen = g;
        agent = a;
    }

    function actor(uint256 i) public pure returns (address) {
        return address(uint160(uint256(keccak256(abi.encode("tontine.genesis.v5.handler", i)))));
    }

    function giveAgentId(uint256 seed) external {
        agent.mint(actor(bound(seed, 0, POOL - 1)), ++agentSeq);
    }

    function mintAs(uint256 seed) external {
        address w = actor(bound(seed, 0, POOL - 1));
        vm.prank(w);
        try gen.mint() {
            ++okMints;
            minters.push(w);
        } catch {
            ++rejectedMints;
        }
    }

    function mintAsHolder(uint256 seed) external {
        address w = actor(bound(seed, 0, POOL - 1));
        if (agent.balanceOf(w) == 0) agent.mint(w, ++agentSeq);
        vm.prank(w);
        try gen.mint() {
            ++okMints;
            minters.push(w);
        } catch {
            ++rejectedMints;
        }
    }

    function transferPiece(uint256 idSeed, uint256 toSeed) external {
        uint256 minted = gen.totalMinted();
        if (minted == 0) return;
        uint256 id = bound(idSeed, 1, minted);
        address from = gen.ownerOf(id);
        address to = actor(bound(toSeed, 0, POOL - 1));
        vm.prank(from);
        gen.transferFrom(from, to, id);
        ++transfers;
    }

    function mintersLength() external view returns (uint256) {
        return minters.length;
    }
}
