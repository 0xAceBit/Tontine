// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {GenesisUtil} from "../../v5/helpers/GenesisUtil.sol";

/// Shared pure helpers for the Genesis II suite: keccak-derived wallets (never makeAddr: on BSC forks those
/// addresses can carry EIP-7702 code) plus a few string utilities on top of the Genesis I helpers.
abstract contract G2Util is GenesisUtil {
    /// The exact required collection sentence, spelled out independently of the contract constant.
    string internal constant SENTENCE =
        "Tontine Genesis II is a collection of 200 NFTs for Agent ID wallets that have used Tontine. A wallet qualifies when it has completed at least one Stack BNB purchase from a plan it owns, or is currently a member of at least one Tontine circle (opening a circle qualifies by also joining it). One NFT per wallet. Free to mint apart from network gas. It is a collectible with no promised use, price or outcome.";

    function _v6(string memory label) internal pure returns (address) {
        return address(uint160(uint256(keccak256(abi.encode("tontine.genesis2.v6", label)))));
    }

    function _v6i(uint256 i) internal pure returns (address) {
        return address(uint160(uint256(keccak256(abi.encode("tontine.genesis2.v6.idx", i)))));
    }

    // ---------- fast string helpers (cheatcode backed: the pure-Solidity scans in GenesisUtil are too slow for
    // the ~6 KB SVGs of 200 pieces) ----------

    /// Number of non-overlapping occurrences of `needle`.
    function _cnt(string memory hay, string memory needle) internal pure returns (uint256) {
        return vm.split(hay, needle).length - 1;
    }

    /// Case-insensitive count; `needleLower` must already be lowercase.
    function _cntCI(string memory hay, string memory needleLower) internal pure returns (uint256) {
        return _cnt(vm.toLowercase(hay), needleLower);
    }

    function _has(string memory hay, string memory needle) internal pure returns (bool) {
        return vm.contains(hay, needle);
    }

    /// Text strictly between the first `a` and the next `b` after it (`a` must be unique in `s`).
    function _between(string memory s, string memory a, string memory b) internal pure returns (string memory) {
        string[] memory parts = vm.split(s, a);
        require(parts.length == 2, "left marker not unique");
        string[] memory rest = vm.split(parts[1], b);
        require(rest.length >= 2, "right marker missing");
        return rest[0];
    }

    /// `marker` plus everything after it (`marker` must be unique in `s`).
    function _tailFrom(string memory s, string memory marker) internal pure returns (string memory) {
        string[] memory parts = vm.split(s, marker);
        require(parts.length == 2, "marker not unique");
        return string.concat(marker, parts[1]);
    }

    function _replaceOnce(string memory s, string memory a, string memory b) internal pure returns (string memory) {
        require(_cnt(s, a) == 1, "pattern not unique");
        return vm.replace(s, a, b);
    }

    function _strip(string memory s, string memory needle) internal pure returns (string memory) {
        return vm.replace(s, needle, "");
    }

    // ---------- fast base64 decode ----------

    /// Decodes the base64 text of `s` starting at byte offset `skip` (the data-URI prefix length). Unpadded
    /// or invalid input is not validated here: the OZ encoder is the trusted producer and round trips are
    /// checked separately.
    function _b64fast(string memory s, uint256 skip) internal pure returns (bytes memory out) {
        bytes memory d = bytes(s);
        require(d.length >= skip && (d.length - skip) % 4 == 0, "bad base64 length");
        uint256 n = d.length - skip;
        uint256 pad;
        if (n > 0 && d[d.length - 1] == "=") ++pad;
        if (n > 1 && d[d.length - 2] == "=") ++pad;
        uint256 len = n / 4 * 3 - pad;
        bytes memory tbl = new bytes(128);
        bytes memory alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
        for (uint256 i; i < 64; ++i) {
            tbl[uint8(alphabet[i])] = bytes1(uint8(i));
        }
        out = new bytes(len + 32);
        assembly ("memory-safe") {
            mstore(out, len)
            let dp := add(add(d, 32), skip)
            let end := add(dp, n)
            let op := add(out, 32)
            let t := add(tbl, 32)
            for {} lt(dp, end) { dp := add(dp, 4) } {
                let w := shr(224, mload(dp))
                let v := or(
                    or(shl(18, byte(0, mload(add(t, and(shr(24, w), 0x7f))))), shl(12, byte(0, mload(add(t, and(shr(16, w), 0x7f)))))),
                    or(shl(6, byte(0, mload(add(t, and(shr(8, w), 0x7f))))), byte(0, mload(add(t, and(w, 0x7f)))))
                )
                mstore(op, shl(232, v))
                op := add(op, 3)
            }
        }
    }

    /// Decodes a `data:application/json;base64,...` URI to its JSON text.
    function _j(string memory uri) internal pure returns (string memory) {
        require(_startsWith(uri, JSON_PREFIX), "not a json data uri");
        return string(_b64fast(uri, bytes(JSON_PREFIX).length));
    }

    /// Decodes the SVG in the `.image` field of decoded metadata JSON.
    function _s(string memory json) internal pure returns (string memory) {
        string memory img = vm.parseJsonString(json, ".image");
        require(_startsWith(img, SVG_PREFIX), "not an svg data uri");
        return string(_b64fast(img, bytes(SVG_PREFIX).length));
    }

    function _eq(string memory a, string memory b) internal pure returns (bool) {
        return keccak256(bytes(a)) == keccak256(bytes(b));
    }
}

// forge-lint: disable-end(unsafe-typecast, block-timestamp)
