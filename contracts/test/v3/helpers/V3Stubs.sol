// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {StackVault} from "../../../StackVault.sol";

/// TEST ONLY: 6-decimal token for the constructor decimals check.
contract Mock6 is ERC20 {
    constructor() ERC20("Mock6", "M6") {}

    function decimals() public pure override returns (uint8) {
        return 6;
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

/// TEST ONLY: 18-decimal token with toggleable anomalies.
/// - receiveFeeBps: transferFrom burns a fee from the RECEIVER (fee-on-transfer)
/// - extraDebit: transferFrom burns an extra amount from the SENDER
/// - freeAllowance: transferFrom does not consume allowance
contract QuirkToken is ERC20 {
    uint256 public receiveFeeBps;
    uint256 public extraDebit;
    bool public freeAllowance;

    constructor() ERC20("Quirk", "QRK") {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    function setReceiveFeeBps(uint256 v) external {
        receiveFeeBps = v;
    }

    function setExtraDebit(uint256 v) external {
        extraDebit = v;
    }

    function setFreeAllowance(bool v) external {
        freeAllowance = v;
    }

    function transferFrom(address from, address to, uint256 amount) public override returns (bool) {
        if (!freeAllowance) _spendAllowance(from, msg.sender, amount);
        _transfer(from, to, amount);
        if (receiveFeeBps > 0) _burn(to, (amount * receiveFeeBps) / 10000);
        if (extraDebit > 0) _burn(from, extraDebit);
        return true;
    }
}

/// TEST ONLY: configurable misbehaving router stub (1:1 default rate scaled by `rate`/1e18).
contract StubRouter {
    enum Mode {
        Normal,
        LieOutput, // pays correctly but reports 0 output
        BadLenSwap, // returns a 3-element amounts array from the swap
        PullLess // pulls amountIn - 1
    }

    address public immutable WETH;
    Mode public mode;
    uint256 public rate = 1e18;
    uint256 public fixedQuote; // when nonzero, getAmountsOut returns it
    bool public badQuoteLen;

    constructor(address weth) {
        WETH = weth;
    }

    receive() external payable {}

    function setMode(Mode m) external {
        mode = m;
    }

    function setRate(uint256 r) external {
        rate = r;
    }

    function setFixedQuote(uint256 q) external {
        fixedQuote = q;
    }

    function setBadQuoteLen(bool b) external {
        badQuoteLen = b;
    }

    function getAmountsOut(uint256 amountIn, address[] calldata) external view returns (uint256[] memory r) {
        if (badQuoteLen) return new uint256[](3);
        r = new uint256[](2);
        r[0] = amountIn;
        r[1] = fixedQuote != 0 ? fixedQuote : (amountIn * rate) / 1e18;
    }

    function swapExactTokensForETH(uint256 amountIn, uint256, address[] calldata path, address to, uint256)
        external
        returns (uint256[] memory r)
    {
        uint256 pulled = mode == Mode.PullLess ? amountIn - 1 : amountIn;
        IERC20(path[0]).transferFrom(msg.sender, address(this), pulled);
        uint256 out = (amountIn * rate) / 1e18;
        (bool ok,) = to.call{value: out}("");
        require(ok, "stub: pay failed");
        r = new uint256[](mode == Mode.BadLenSwap ? 3 : 2);
        r[0] = amountIn;
        r[1] = mode == Mode.LieOutput ? 0 : out;
    }
}

/// TEST ONLY: a plan-owner contract with configurable BNB receive behaviour.
contract PlanOwnerActor {
    enum Rx {
        Accept,
        Revert,
        ReenterStack,
        ReenterWithdraw,
        ReenterCreate
    }

    Rx public rx;
    StackVault public vault;
    address public token;
    uint256 public planId;
    bool public reentered;
    bool public reenterSucceeded;
    bytes4 public lastErr;
    uint256 public received;

    constructor(StackVault v) {
        vault = v;
    }

    function setRx(Rx r) external {
        rx = r;
    }

    function create(address token_, uint256 total, uint256 per, uint32 interval, uint16 bps) external returns (uint256) {
        token = token_;
        IERC20(token_).approve(address(vault), total);
        planId = vault.createPlan(token_, total, per, interval, bps);
        return planId;
    }

    function doStack(uint256 id, uint16 bps, uint256 minOut, uint256 deadline) external {
        vault.stack(id, bps, minOut, deadline);
    }

    function doWithdraw(uint256 id) external {
        vault.withdrawRemaining(id);
    }

    receive() external payable {
        if (rx == Rx.Revert) revert("no BNB");
        received += msg.value;
        if (rx == Rx.Accept) return;
        reentered = true;
        if (rx == Rx.ReenterStack) {
            try vault.stack(planId, 0, 0, block.timestamp + 1) {
                reenterSucceeded = true;
            } catch (bytes memory e) {
                lastErr = bytes4(e);
            }
        } else if (rx == Rx.ReenterWithdraw) {
            try vault.withdrawRemaining(planId) {
                reenterSucceeded = true;
            } catch (bytes memory e) {
                lastErr = bytes4(e);
            }
        } else if (rx == Rx.ReenterCreate) {
            try vault.createPlan(token, 1, 1, 0, 1) returns (uint256) {
                reenterSucceeded = true;
            } catch (bytes memory e) {
                lastErr = bytes4(e);
            }
        }
    }
}

// forge-lint: disable-end(unsafe-typecast, block-timestamp)
