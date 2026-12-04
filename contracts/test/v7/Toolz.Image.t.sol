// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {Toolz} from "../../Toolz.sol";

/// @notice Stand-ins so the real image file can be stored without the live factory or vault.
contract ToolzImageStub {
    function noop() external pure {}
}

/// @title Checks the real prepared artwork (assets/toolz.webp) stores and reads back exactly.
/// @dev Skipped when the file has not been made yet. Run `bun run toolz:image` first.
contract ToolzRealImageTest is Test {
    function test_RealImageRoundTrips() public {
        if (!vm.exists("assets/toolz.webp")) {
            vm.skip(true);
            return;
        }
        bytes memory image = vm.readFileBinary("assets/toolz.webp");
        assertGt(image.length, 0, "empty image");
        assertLe(image.length, 32000, "image too large");

        address stub = address(new ToolzImageStub());
        Toolz toolz = new Toolz(stub, stub, 0, 0, "image/webp", image);

        assertEq(keccak256(toolz.image()), keccak256(image), "image bytes differ");
        assertEq(toolz.IMAGE_HASH(), keccak256(image), "hash differs");
        assertEq(toolz.IMAGE_BYTES_LENGTH(), image.length, "length differs");
        // A piece that has not been minted still previews, and the preview carries the image.
        assertGt(bytes(toolz.previewURI(1)).length, image.length, "preview too short");
        assertGt(bytes(toolz.contractURI()).length, image.length, "contract metadata too short");
    }
}
