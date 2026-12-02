// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {console} from "forge-std/Test.sol";
import {GenesisBase} from "./helpers/GenesisBase.sol";

/// Prints the full previewURI strings so the art can be rendered:
///   forge test --match-path 'contracts/test/v5/Genesis.Preview.t.sol' -vv | tee /tmp/genesis-preview.log
contract GenesisPreviewTest is GenesisBase {
    function test_PrintPreviewURIs() public view {
        uint8[5] memory ids = [1, 2, 25, 26, 50];
        for (uint256 i; i < ids.length; ++i) {
            console.log("PREVIEW_ID", ids[i]);
            console.log(gen.previewURI(ids[i]));
        }
        console.log("PREVIEW_CONTRACT_URI");
        console.log(gen.contractURI());
    }
}
