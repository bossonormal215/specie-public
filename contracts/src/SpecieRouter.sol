// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Ownable, Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @notice Single-transaction USDC checkout for customers paying from a wallet.
/// @dev USDC is native on Arc, so a payment is one payable call with no
///      approve/transferFrom round trip.
///
///      The contract exists for reconciliation: carrying `paymentId` through the
///      call makes payments distinguishable, which direct transfers are not. It
///      forwards both legs inline and never holds a balance.
contract SpecieRouter is Ownable2Step, ReentrancyGuard {
    /// @notice Hard fee ceiling (1%). Constant, so no owner can raise it.
    uint16 public constant MAX_FEE_BPS = 100;

    uint16 public feeBps;
    address public feeCollector;

    /// @dev Replay guard. This makes an unused id burnable by anyone who knows
    ///      it, so ids must be 256-bit CSPRNG values.
    mapping(bytes32 paymentId => bool) public paid;

    /// @dev `amount` is gross, since that is what the customer was quoted.
    event PaymentReceived(
        bytes32 indexed paymentId,
        address indexed merchant,
        address indexed payer,
        uint256 amount,
        uint256 fee
    );

    event FeeChanged(uint16 previousFeeBps, uint16 newFeeBps);
    event FeeCollectorChanged(address indexed previousCollector, address indexed newCollector);

    error ZeroAddress();
    error ZeroAmount();
    error PaymentAlreadySettled(bytes32 paymentId);
    error FeeTooHigh(uint16 feeBps, uint16 maxFeeBps);
    error TransferFailed(address recipient);

    constructor(address initialOwner, address initialFeeCollector, uint16 initialFeeBps)
        Ownable(initialOwner)
    {
        if (initialFeeCollector == address(0)) revert ZeroAddress();
        if (initialFeeBps > MAX_FEE_BPS) revert FeeTooHigh(initialFeeBps, MAX_FEE_BPS);
        feeCollector = initialFeeCollector;
        feeBps = initialFeeBps;
    }

    /// @notice Pay a merchant, tagged with an off-chain payment id.
    /// @dev The expected amount is validated off-chain against the emitted
    ///      event, so a paymentId alone is not proof of payment. Enforcing it
    ///      here would need a merchant transaction per payment.
    function pay(bytes32 paymentId, address merchant) external payable nonReentrant {
        if (merchant == address(0)) revert ZeroAddress();
        if (msg.value == 0) revert ZeroAmount();
        if (paid[paymentId]) revert PaymentAlreadySettled(paymentId);

        paid[paymentId] = true;

        // Subtraction rather than a second multiply, so the legs sum to exactly
        // msg.value and no dust is left behind.
        uint256 fee = (msg.value * feeBps) / 10_000;
        uint256 merchantAmount = msg.value - fee;

        _send(merchant, merchantAmount);
        if (fee > 0) _send(feeCollector, fee);

        emit PaymentReceived(paymentId, merchant, msg.sender, msg.value, fee);
    }

    /// @dev Applies to later payments only; the event records what was actually
    ///      charged.
    function setFeeBps(uint16 newFeeBps) external onlyOwner {
        if (newFeeBps > MAX_FEE_BPS) revert FeeTooHigh(newFeeBps, MAX_FEE_BPS);
        emit FeeChanged(feeBps, newFeeBps);
        feeBps = newFeeBps;
    }

    function setFeeCollector(address newFeeCollector) external onlyOwner {
        if (newFeeCollector == address(0)) revert ZeroAddress();
        emit FeeCollectorChanged(feeCollector, newFeeCollector);
        feeCollector = newFeeCollector;
    }

    /// @dev Native sends revert for zero address, precompiles and blocklisted
    ///      accounts; bubbling that up fails the payment atomically.
    function _send(address recipient, uint256 amount) private {
        (bool ok,) = recipient.call{value: amount}("");
        if (!ok) revert TransferFailed(recipient);
    }
}
