// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {Test} from "forge-std/Test.sol";

/// Shared pure helpers: keccak-derived wallets (never makeAddr: on BSC forks those can carry EIP-7702 code),
/// string search and a small base64 decoder + data-URI helpers.
abstract contract GenesisUtil is Test {
    string internal constant JSON_PREFIX = "data:application/json;base64,";
    string internal constant SVG_PREFIX = "data:image/svg+xml;base64,";

    function _w(string memory label) internal pure returns (address) {
        return address(uint160(uint256(keccak256(abi.encode("tontine.genesis.v5", label)))));
    }

    function _wi(uint256 i) internal pure returns (address) {
        return address(uint160(uint256(keccak256(abi.encode("tontine.genesis.v5.idx", i)))));
    }

    // ---------- strings ----------

    function _contains(string memory hay, string memory needle) internal pure returns (bool) {
        return _count(hay, needle) != 0;
    }

    function _count(string memory hay, string memory needle) internal pure returns (uint256 n) {
        bytes memory a = bytes(hay);
        bytes memory b = bytes(needle);
        if (b.length == 0 || a.length < b.length) return 0;
        for (uint256 i; i <= a.length - b.length; ++i) {
            bool ok = true;
            for (uint256 j; j < b.length; ++j) {
                if (a[i + j] != b[j]) {
                    ok = false;
                    break;
                }
            }
            if (ok) ++n;
        }
    }

    /// Case-insensitive count; `needleLower` must already be lowercase. No allocation.
    function _countCI(string memory hay, string memory needleLower) internal pure returns (uint256 n) {
        bytes memory a = bytes(hay);
        bytes memory b = bytes(needleLower);
        if (b.length == 0 || a.length < b.length) return 0;
        for (uint256 i; i <= a.length - b.length; ++i) {
            bool ok = true;
            for (uint256 j; j < b.length; ++j) {
                uint8 c = uint8(a[i + j]);
                if (c >= 65 && c <= 90) c += 32;
                if (c != uint8(b[j])) {
                    ok = false;
                    break;
                }
            }
            if (ok) n++;
        }
    }

    function _countChar(string memory s, bytes1 c) internal pure returns (uint256 n) {
        bytes memory a = bytes(s);
        for (uint256 i; i < a.length; ++i) {
            if (a[i] == c) ++n;
        }
    }

    function _lower(string memory s) internal pure returns (string memory) {
        bytes memory a = bytes(s);
        bytes memory o = new bytes(a.length);
        for (uint256 i; i < a.length; ++i) {
            uint8 c = uint8(a[i]);
            o[i] = (c >= 65 && c <= 90) ? bytes1(c + 32) : a[i];
        }
        return string(o);
    }

    function _startsWith(string memory s, string memory p) internal pure returns (bool) {
        bytes memory a = bytes(s);
        bytes memory b = bytes(p);
        if (a.length < b.length) return false;
        for (uint256 i; i < b.length; ++i) {
            if (a[i] != b[i]) return false;
        }
        return true;
    }

    function _endsWith(string memory s, string memory p) internal pure returns (bool) {
        bytes memory a = bytes(s);
        bytes memory b = bytes(p);
        if (a.length < b.length) return false;
        for (uint256 i; i < b.length; ++i) {
            if (a[a.length - b.length + i] != b[i]) return false;
        }
        return true;
    }

    function _from(string memory s, uint256 start) internal pure returns (string memory) {
        bytes memory a = bytes(s);
        bytes memory o = new bytes(a.length - start);
        for (uint256 i; i < o.length; ++i) {
            o[i] = a[start + i];
        }
        return string(o);
    }

    // ---------- base64 ----------

    function _b64v(bytes1 c) private pure returns (uint256) {
        uint8 x = uint8(c);
        if (x >= 65 && x <= 90) return x - 65;
        if (x >= 97 && x <= 122) return x - 71;
        if (x >= 48 && x <= 57) return uint256(x) + 4;
        if (x == 43) return 62;
        if (x == 47) return 63;
        revert("bad base64 char");
    }

    function _b64decode(string memory s) internal pure returns (bytes memory out) {
        bytes memory d = bytes(s);
        require(d.length % 4 == 0, "bad base64 length");
        uint256 pad;
        if (d.length > 0 && d[d.length - 1] == "=") ++pad;
        if (d.length > 1 && d[d.length - 2] == "=") ++pad;
        out = new bytes(d.length / 4 * 3 - pad);
        uint256 o;
        for (uint256 i; i < d.length; i += 4) {
            uint256 n = (_b64v(d[i]) << 18) | (_b64v(d[i + 1]) << 12)
                | ((d[i + 2] == "=" ? 0 : _b64v(d[i + 2])) << 6) | (d[i + 3] == "=" ? 0 : _b64v(d[i + 3]));
            if (o < out.length) out[o++] = bytes1(uint8(n >> 16));
            if (o < out.length) out[o++] = bytes1(uint8(n >> 8));
            if (o < out.length) out[o++] = bytes1(uint8(n));
        }
    }

    /// Decodes a `data:application/json;base64,...` URI into its JSON text.
    function _json(string memory uri) internal pure returns (string memory) {
        require(_startsWith(uri, JSON_PREFIX), "not a json data uri");
        return string(_b64decode(_from(uri, bytes(JSON_PREFIX).length)));
    }

    /// Decodes the SVG embedded in the `.image` field of a decoded metadata JSON.
    function _svgOf(string memory json) internal pure returns (string memory) {
        string memory img = vm.parseJsonString(json, ".image");
        require(_startsWith(img, SVG_PREFIX), "not an svg data uri");
        return string(_b64decode(_from(img, bytes(SVG_PREFIX).length)));
    }
}
