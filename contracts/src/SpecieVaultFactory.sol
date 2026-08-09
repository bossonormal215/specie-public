// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Ownable, Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

import {Chains} from "./Chains.sol";
import {PaymentVault} from "./PaymentVault.sol";

/// @notice Derives per-payment deposit addresses and settles them, on Arc or on
///         any source chain.
/// @dev Deployed at an identical address on every chain through the canonical
///      CREATE2 deployer, with no constructor arguments, so its address — and
///      therefore every vault it derives — is the same everywhere. That parity
///      is what lets one deposit address accept USDC on Arc and on each source
///      chain at once.
///
///      `settle` is permissionless because the merchant, fee and collector are
///      bound into the vault address: any other arguments derive a different,
///      empty address. No caller can redirect a payment.
contract SpecieVaultFactory is Ownable2Step, ReentrancyGuard {
    /// @notice Hard fee ceiling (1%). No setter, no upgrade path.
    uint16 public constant MAX_FEE_BPS = 100;

    event PaymentSettled(
        bytes32 indexed paymentId,
        address indexed merchant,
        address indexed depositAddress,
        uint256 amount
    );
    event Rescued(address indexed depositAddress, address indexed token, address indexed to);

    error ZeroAddress();
    error FeeTooHigh(uint16 feeBps, uint16 maxFeeBps);
    error NothingToSettle(address depositAddress);

    constructor(address initialOwner) Ownable(initialOwner) {}

    /// @notice Deposit address for a payment. Pure arithmetic, identical on
    ///         every chain — nothing is written and a customer may pay before
    ///         this is ever called.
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

    /// @notice Settle a deposit address: forward on Arc, bridge on a source chain.
    /// @dev Arguments must match those the address was derived with, or this
    ///      targets a different, empty address.
    function settle(bytes32 paymentId, address merchant, uint16 feeBps, address feeCollector)
        external
        nonReentrant
        returns (uint256 amount)
    {
        address depositAddress = computeAddress(paymentId, merchant, feeBps, feeCollector);

        amount = _balanceOf(depositAddress);
        if (amount == 0) revert NothingToSettle(depositAddress);

        if (depositAddress.code.length == 0) {
            // The funds already sit at the CREATE2 address; the constructor reads
            // its own balance and forwards or bridges. No value is passed here.
            new PaymentVault{salt: paymentId}(merchant, feeBps, feeCollector);
        } else {
            PaymentVault(payable(depositAddress)).flush();
        }

        emit PaymentSettled(paymentId, merchant, depositAddress, amount);
    }

    function pendingBalance(bytes32 paymentId, address merchant, uint16 feeBps, address feeCollector)
        external
        view
        returns (uint256)
    {
        return _balanceOf(computeAddress(paymentId, merchant, feeBps, feeCollector));
    }

    /// @notice Recover a token or native gas sent to a deposit address by
    ///         mistake. Owner only, and the vault refuses to move the payment
    ///         asset, so this never reaches a real payment.
    /// @dev Deploys the vault first if it has no code, since funds can be sent
    ///      to the address before it is ever settled. Deploying settles any
    ///      real payment sitting there as a side effect, which is correct.
    function rescueToken(
        bytes32 paymentId,
        address merchant,
        uint16 feeBps,
        address feeCollector,
        address token,
        address to
    ) external onlyOwner nonReentrant {
        address depositAddress = computeAddress(paymentId, merchant, feeBps, feeCollector);

        if (depositAddress.code.length == 0) {
            new PaymentVault{salt: paymentId}(merchant, feeBps, feeCollector);
        }
        PaymentVault(payable(depositAddress)).rescue(token, to);

        emit Rescued(depositAddress, token, to);
    }

    /// @dev Native on Arc, USDC on a source chain — the asset the vault settles.
    function _balanceOf(address account) private view returns (uint256) {
        return Chains.isArc() ? account.balance : IERC20(Chains.usdc()).balanceOf(account);
    }

    function _initCode(address merchant, uint16 feeBps, address feeCollector)
        private
        pure
        returns (bytes memory)
    {
        return abi.encodePacked(
            type(PaymentVault).creationCode, abi.encode(merchant, feeBps, feeCollector)
        );
    }

    function _validate(address merchant, uint16 feeBps, address feeCollector) private pure {
        if (merchant == address(0) || feeCollector == address(0)) revert ZeroAddress();
        if (feeBps > MAX_FEE_BPS) revert FeeTooHigh(feeBps, MAX_FEE_BPS);
    }
}
