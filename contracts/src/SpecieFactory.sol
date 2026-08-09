// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

import {PaymentForwarder} from "./PaymentForwarder.sol";

/// @notice Derives per-payment deposit addresses and settles them.
/// @dev Lets a customer pay by sending native USDC to an address, with no
///      wallet connection.
///
///      `settle` is permissionless because the merchant, fee and collector are
///      bound into the CREATE2 address: calling with different arguments derives
///      a different address holding no funds. No caller, including the operator,
///      can redirect a payment.
contract SpecieFactory is ReentrancyGuard {
    /// @notice Hard fee ceiling (1%). No setter, no upgrade path.
    uint16 public constant MAX_FEE_BPS = 100;

    /// @dev `amount` is gross, since that is what an invoice quotes.
    event PaymentSettled(
        bytes32 indexed paymentId,
        address indexed merchant,
        address indexed depositAddress,
        uint256 amount,
        uint256 fee
    );

    error ZeroAddress();
    error FeeTooHigh(uint16 feeBps, uint16 maxFeeBps);
    error NothingToSettle(address depositAddress);

    /// @notice Deposit address for a payment. Pure arithmetic — nothing is
    ///         written or reserved, and a customer may pay before this is called.
    function computeAddress(bytes32 paymentId, address merchant, uint16 feeBps, address feeCollector)
        public
        view
        returns (address)
    {
        _validate(merchant, feeBps, feeCollector);

        bytes32 initCodeHash = keccak256(_initCode(merchant, feeBps, feeCollector));
        bytes32 digest = keccak256(abi.encodePacked(bytes1(0xff), address(this), paymentId, initCodeHash));
        return address(uint160(uint256(digest)));
    }

    /// @notice Sweep a deposit address to its merchant and the fee collector.
    /// @dev Arguments must match those used to derive the address the customer
    ///      paid, or this targets a different, empty address.
    function settle(bytes32 paymentId, address merchant, uint16 feeBps, address feeCollector)
        external
        nonReentrant
        returns (uint256 amount, uint256 fee)
    {
        address depositAddress = computeAddress(paymentId, merchant, feeBps, feeCollector);

        amount = depositAddress.balance;
        if (amount == 0) revert NothingToSettle(depositAddress);

        fee = (amount * feeBps) / 10_000;

        if (depositAddress.code.length == 0) {
            new PaymentForwarder{salt: paymentId}(merchant, feeBps, feeCollector);
        } else {
            // Already deployed once; CREATE2 would collide, so sweep instead.
            PaymentForwarder(payable(depositAddress)).sweep();
        }

        emit PaymentSettled(paymentId, merchant, depositAddress, amount, fee);
    }

    function pendingBalance(bytes32 paymentId, address merchant, uint16 feeBps, address feeCollector)
        external
        view
        returns (uint256)
    {
        return computeAddress(paymentId, merchant, feeBps, feeCollector).balance;
    }

    function _initCode(address merchant, uint16 feeBps, address feeCollector)
        private
        pure
        returns (bytes memory)
    {
        return abi.encodePacked(
            type(PaymentForwarder).creationCode, abi.encode(merchant, feeBps, feeCollector)
        );
    }

    function _validate(address merchant, uint16 feeBps, address feeCollector) private pure {
        if (merchant == address(0) || feeCollector == address(0)) revert ZeroAddress();
        if (feeBps > MAX_FEE_BPS) revert FeeTooHigh(feeBps, MAX_FEE_BPS);
    }
}
