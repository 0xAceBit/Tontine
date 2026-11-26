// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// TEST ONLY fee-on-transfer token for vm.etch. Storage lives in keccak-namespaced slots only, so it can be
/// etched OVER the real USDT address (whose own low-slot storage stays untouched) and later swapped back.
/// Fee (bps) is taken from every transfer/transferFrom; default 0 so setup flows work before the fee is armed.
contract FeeTokenImpl {
    bytes32 private constant BAL = keccak256("v4.fee.bal");
    bytes32 private constant ALW = keccak256("v4.fee.alw");
    bytes32 private constant FEE = keccak256("v4.fee.bps");

    function decimals() external pure returns (uint8) {
        return 18;
    }

    function _get(bytes32 s) private view returns (uint256 v) {
        assembly {
            v := sload(s)
        }
    }

    function _set(bytes32 s, uint256 v) private {
        assembly {
            sstore(s, v)
        }
    }

    function setFee(uint256 bps) external {
        _set(FEE, bps);
    }

    function balanceOf(address a) public view returns (uint256) {
        return _get(keccak256(abi.encode(BAL, a)));
    }

    function allowance(address o, address s) public view returns (uint256) {
        return _get(keccak256(abi.encode(ALW, o, s)));
    }

    function mint(address to, uint256 v) external {
        _set(keccak256(abi.encode(BAL, to)), balanceOf(to) + v);
    }

    function approve(address s, uint256 v) external returns (bool) {
        _set(keccak256(abi.encode(ALW, msg.sender, s)), v);
        return true;
    }

    function transfer(address to, uint256 v) external returns (bool) {
        _move(msg.sender, to, v);
        return true;
    }

    function transferFrom(address f, address to, uint256 v) external returns (bool) {
        uint256 a = allowance(f, msg.sender);
        require(a >= v, "allowance");
        _set(keccak256(abi.encode(ALW, f, msg.sender)), a - v);
        _move(f, to, v);
        return true;
    }

    function _move(address f, address t, uint256 v) private {
        uint256 bal = balanceOf(f);
        require(bal >= v, "balance");
        uint256 fee = (v * _get(FEE)) / 10000;
        _set(keccak256(abi.encode(BAL, f)), bal - v);
        _set(keccak256(abi.encode(BAL, t)), balanceOf(t) + v - fee);
    }
}

interface IHookReceiver {
    function tokensToSend() external;
    function tokensReceived() external;
}

/// ERC-777-style token: calls tokensToSend() on a contract sender BEFORE moving funds and tokensReceived() on a
/// contract recipient AFTER. Hook failures are ignored by the token (the member records what happened).
contract HookToken is ERC20 {
    constructor() ERC20("Hook", "HOOK") {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    function _update(address from, address to, uint256 value) internal override {
        if (from != address(0) && from.code.length != 0) {
            (bool a,) = from.call(abi.encodeCall(IHookReceiver.tokensToSend, ()));
            a;
        }
        super._update(from, to, value);
        if (to != address(0) && to.code.length != 0) {
            (bool b,) = to.call(abi.encodeCall(IHookReceiver.tokensReceived, ()));
            b;
        }
    }
}

/// A contract wallet used as a circle member. It can call anything (`exec`) and, when armed, re-enters a target
/// from the token hooks (on = 1 when its tokens are being sent, 2 when it receives tokens, 3 both).
contract ReenterMember is IHookReceiver {
    address public target;
    bytes public payload;
    uint8 public on;
    uint256 public maxAttempts;
    uint256 public attempts;
    bool public lastOk;
    bytes4 public lastSel;

    function exec(address t, bytes calldata d) external returns (bytes memory) {
        (bool ok, bytes memory ret) = t.call(d);
        if (!ok) {
            assembly {
                revert(add(ret, 32), mload(ret))
            }
        }
        return ret;
    }

    function arm(address t, bytes calldata d, uint8 on_, uint256 max_) external {
        target = t;
        payload = d;
        on = on_;
        maxAttempts = max_;
        attempts = 0;
    }

    function tokensToSend() external {
        _react(1);
    }

    function tokensReceived() external {
        _react(2);
    }

    function _react(uint8 kind) private {
        if ((on & kind) == 0 || attempts >= maxAttempts) return;
        ++attempts;
        (bool ok, bytes memory ret) = target.call(payload);
        lastOk = ok;
        lastSel = ret.length >= 4 ? bytes4(ret) : bytes4(0);
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
