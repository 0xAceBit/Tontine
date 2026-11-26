// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {StackVault} from "../../../StackVault.sol";

/// TEST ONLY: contract account that credits / refunds against the vault with configurable
/// behaviour when it receives BNB (including from the vault's own refund call).
contract CreditActor {
    enum Rx {
        Accept,
        Revert,
        ReenterRefundBnb,
        ReenterRefundToken,
        ReenterDeposit,
        ReenterCreate,
        ReenterStack,
        ReenterWithdraw,
        ResendToVault
    }

    StackVault public immutable vault;
    Rx public rx;
    address public token; // token used by reentrant attempts
    uint256 public planId;
    uint256 public received;
    bool public reentered;
    bool public reenterSucceeded;
    bool public resendOk;
    bytes4 public lastErr;

    constructor(StackVault v) {
        vault = v;
    }

    function setRx(Rx r) external {
        rx = r;
    }

    function setToken(address t) external {
        token = t;
    }

    // ---- BNB sends of different flavours ----

    function sendCall(uint256 amt) external returns (bool ok) {
        (ok,) = address(vault).call{value: amt}("");
    }

    /// Forwarder: credits THIS contract with whatever the end user sent.
    function forward() external payable {
        (bool ok,) = address(vault).call{value: msg.value}("");
        require(ok, "forward failed");
    }

    /// 2300-gas stipend send; reverts if the vault's receive runs out of gas.
    function sendTransfer(uint256 amt) external {
        payable(address(vault)).transfer(amt);
    }

    /// 2300-gas stipend send; returns false instead of reverting.
    function sendSend(uint256 amt) external returns (bool) {
        return payable(address(vault)).send(amt);
    }

    // ---- vault interactions ----

    function doRefundBnb() external {
        vault.refundBnb();
    }

    function doRefundToken(address t) external {
        vault.refundToken(t);
    }

    function doDeposit(address t, uint256 amount) external {
        IERC20(t).approve(address(vault), amount);
        vault.depositToken(t, amount);
    }

    function doCreate(address t, uint256 total, uint256 per) external returns (uint256) {
        IERC20(t).approve(address(vault), total);
        planId = vault.createPlan(t, total, per, 0, 100);
        return planId;
    }

    function doStack(uint256 id) external {
        vault.stack(id, 0, 0, block.timestamp + 1 hours);
    }

    receive() external payable {
        if (rx == Rx.Revert) revert("no BNB");
        received += msg.value;
        if (rx == Rx.Accept) return;
        reentered = true;
        if (rx == Rx.ReenterRefundBnb) {
            try vault.refundBnb() {
                reenterSucceeded = true;
            } catch (bytes memory e) {
                lastErr = bytes4(e);
            }
        } else if (rx == Rx.ReenterRefundToken) {
            try vault.refundToken(token) {
                reenterSucceeded = true;
            } catch (bytes memory e) {
                lastErr = bytes4(e);
            }
        } else if (rx == Rx.ReenterDeposit) {
            try vault.depositToken(token, 1) {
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
        } else if (rx == Rx.ReenterStack) {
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
        } else if (rx == Rx.ResendToVault) {
            // receive() is intentionally unguarded: re-sending just re-credits this contract.
            (resendOk,) = address(vault).call{value: msg.value}("");
        }
    }
}

/// TEST ONLY: pushes BNB into any address by selfdestruct, bypassing receive().
contract ForceSender {
    constructor() payable {}

    function boom(address payable to) external {
        selfdestruct(to);
    }
}
