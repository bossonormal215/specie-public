// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @notice Sweeps its balance to a fixed merchant and fee collector.
/// @dev Deployed via CREATE2 at a per-payment address. The destinations are
///      constructor arguments, so they are part of the address derivation and
///      cannot be changed by anyone.
///
///      Runtime code is deployed rather than none: creating a contract sets the
///      account nonce to 1, so CREATE2 collides at that address forever after.
///      A later payment therefore has to be swept, not redeployed.
contract PaymentForwarder is ReentrancyGuard {
    address public immutable MERCHANT;
    uint16 public immutable FEE_BPS;
    address public immutable FEE_COLLECTOR;

    event Swept(uint256 amount, uint256 fee);

    error TransferFailed(address recipient);

    constructor(address merchant, uint16 feeBps, address feeCollector) payable {
        MERCHANT = merchant;
        FEE_BPS = feeBps;
        FEE_COLLECTOR = feeCollector;

        // Unguarded is safe here: no runtime code exists yet, so a merchant
        // receiving value cannot re-enter sweep().
        _sweep();
    }

    /// @notice Accept payments arriving after the first settlement.
    receive() external payable {}

    /// @notice Forward the balance to the merchant and fee collector.
    /// @dev Permissionless: both destinations are immutable, so the caller
    ///      cannot influence where funds go.
    function sweep() external nonReentrant returns (uint256 amount, uint256 fee) {
        return _sweep();
    }

    function _sweep() private returns (uint256 amount, uint256 fee) {
        amount = address(this).balance;
        if (amount == 0) return (0, 0);

        // Subtraction rather than a second multiply, so the legs sum to exactly
        // the balance and no dust is left behind.
        fee = (amount * FEE_BPS) / 10_000;
        uint256 merchantAmount = amount - fee;

        if (merchantAmount > 0) {
            (bool ok,) = MERCHANT.call{value: merchantAmount}("");
            // Reverting in the constructor unwinds the deployment, leaving the
            // funds recoverable. This is the blocklisted-merchant case.
            if (!ok) revert TransferFailed(MERCHANT);
        }

        if (fee > 0) {
            (bool ok,) = FEE_COLLECTOR.call{value: fee}("");
            if (!ok) revert TransferFailed(FEE_COLLECTOR);
        }

        emit Swept(amount, fee);
    }
}
