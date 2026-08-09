// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

import {Chains} from "./Chains.sol";

interface ITokenMessenger {
    function depositForBurn(
        uint256 amount,
        uint32 destinationDomain,
        bytes32 mintRecipient,
        address burnToken,
        bytes32 destinationCaller,
        uint256 maxFee,
        uint32 minFinalityThreshold
    ) external;
}

/// @notice One deposit address for a payment that works on Arc and on every
///         source chain, because its CREATE2 address is identical everywhere.
/// @dev On Arc it forwards native USDC to the merchant and fee collector, the
///      same as PaymentForwarder. On a source chain it burns its USDC through
///      CCTP to that same address on Arc, where it lands as native balance and
///      settles through the Arc path.
///
///      The mint recipient is `address(this)` — the vault's own address, which
///      is the same on Arc. It is not a caller-supplied argument, so no caller
///      can redirect a bridged payment, exactly as the destinations on Arc are
///      bound into the address derivation.
///
///      Runtime code is deployed rather than none, so a repeat CREATE2 collides
///      forever and a later payment is flushed rather than redeployed.
contract PaymentVault is ReentrancyGuard {
    using SafeERC20 for IERC20;

    address public immutable MERCHANT;
    uint16 public immutable FEE_BPS;
    address public immutable FEE_COLLECTOR;

    /// @dev The factory that deployed this vault, captured as the deployer. It
    ///      gates rescue(); nothing else can call it. Set from msg.sender, so it
    ///      is not part of the address derivation.
    address public immutable FACTORY;

    /// @dev Ceiling on the CCTP fee we will pay, as a fraction of the amount.
    ///      CCTP charges its own (lower) fee up to this and reports feeExecuted;
    ///      the ceiling exists only so a route whose fee spiked could not burn
    ///      an unbounded slice. Set above observed rates (~14 bps) with headroom,
    ///      because a maxFee equal to the real fee gets the fast transfer
    ///      declined and silently downgraded to the slow path.
    uint256 internal constant MAX_BRIDGE_FEE_BPS = 30;

    /// @dev Fast finality — attested in seconds rather than minutes.
    uint32 internal constant FAST_FINALITY = 1000;

    event Swept(uint256 amount, uint256 fee);
    event Bridged(uint256 amount, uint256 maxFee);
    event Rescued(address indexed token, address indexed to, uint256 amount);

    error TransferFailed(address recipient);
    error NotFactory();
    error CannotRescuePayment();
    error ZeroAddress();

    constructor(address merchant, uint16 feeBps, address feeCollector) payable {
        MERCHANT = merchant;
        FEE_BPS = feeBps;
        FEE_COLLECTOR = feeCollector;
        FACTORY = msg.sender;

        // No runtime code exists yet, so an external call here cannot re-enter.
        _flush();
    }

    /// @notice Accept native arrivals after the first settlement (Arc only).
    receive() external payable {}

    /// @notice Settle whatever the vault holds, the right way for this chain.
    /// @dev Permissionless: destinations and the bridge recipient are fixed, so
    ///      the caller cannot influence where anything goes.
    function flush() external nonReentrant {
        _flush();
    }

    /// @notice What is waiting to be settled: native on Arc, USDC elsewhere.
    function pending() public view returns (uint256) {
        return Chains.isArc() ? address(this).balance : IERC20(Chains.usdc()).balanceOf(address(this));
    }

    /// @notice Recover something sent here by mistake — a wrong token, native
    ///         gas on a source chain, a wrapped-USDC variant.
    /// @dev Gated to the factory, which is owner-gated in turn. It can never
    ///      move the payment asset: not native on Arc, not the 0x3600 USDC view
    ///      on Arc, not the canonical USDC on a source chain. So the guarantee
    ///      that a payment cannot be redirected is untouched — this only reaches
    ///      funds that were never a payment.
    ///
    ///      `token == address(0)` rescues native gas, which only exists as a
    ///      mistake on a source chain (on Arc it is the payment, and forbidden).
    function rescue(address token, address to) external nonReentrant {
        if (msg.sender != FACTORY) revert NotFactory();
        if (to == address(0)) revert ZeroAddress();

        if (Chains.isArc()) {
            if (token == address(0) || token == Chains.ARC_USDC_ERC20) revert CannotRescuePayment();
        } else if (token != address(0)) {
            if (token == Chains.usdc()) revert CannotRescuePayment();
        }

        uint256 amount;
        if (token == address(0)) {
            amount = address(this).balance;
            if (amount > 0) {
                (bool ok,) = to.call{value: amount}("");
                if (!ok) revert TransferFailed(to);
            }
        } else {
            amount = IERC20(token).balanceOf(address(this));
            if (amount > 0) IERC20(token).safeTransfer(to, amount);
        }

        emit Rescued(token, to, amount);
    }

    function _flush() private {
        if (Chains.isArc()) {
            _sweepNative();
        } else {
            _bridge();
        }
    }

    function _sweepNative() private {
        uint256 amount = address(this).balance;
        if (amount == 0) return;

        // Subtraction rather than a second multiply, so the legs sum to exactly
        // the balance and no dust is stranded.
        uint256 fee = (amount * FEE_BPS) / 10_000;
        uint256 merchantAmount = amount - fee;

        if (merchantAmount > 0) {
            (bool ok,) = MERCHANT.call{value: merchantAmount}("");
            if (!ok) revert TransferFailed(MERCHANT);
        }
        if (fee > 0) {
            (bool ok,) = FEE_COLLECTOR.call{value: fee}("");
            if (!ok) revert TransferFailed(FEE_COLLECTOR);
        }

        emit Swept(amount, fee);
    }

    function _bridge() private {
        address token = Chains.usdc();
        uint256 amount = IERC20(token).balanceOf(address(this));
        if (amount == 0) return;

        uint256 maxFee = (amount * MAX_BRIDGE_FEE_BPS) / 10_000;

        IERC20(token).forceApprove(Chains.TOKEN_MESSENGER, amount);
        ITokenMessenger(Chains.TOKEN_MESSENGER).depositForBurn(
            amount,
            Chains.ARC_DOMAIN,
            bytes32(uint256(uint160(address(this)))),
            token,
            bytes32(0), // any caller may redeem on Arc; our relayer does
            maxFee,
            FAST_FINALITY
        );

        emit Bridged(amount, maxFee);
    }
}
