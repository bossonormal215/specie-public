// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

import {SpecieRouter} from "../src/SpecieRouter.sol";
import {AcceptingReceiver, ReentrantMerchant, RejectingReceiver} from "./helpers/Receivers.sol";

contract SpecieRouterTest is Test {
    SpecieRouter internal router;

    address internal owner = makeAddr("owner");
    address internal feeCollector = makeAddr("feeCollector");
    address internal merchant = makeAddr("merchant");
    address internal customer = makeAddr("customer");

    uint16 internal constant FEE_BPS = 50; // 0.50%

    /// @dev Native representation is 18dp; the ERC-20 view of it is 6dp.
    uint256 internal constant ONE_USDC = 1e18;

    event PaymentReceived(
        bytes32 indexed paymentId,
        address indexed merchant,
        address indexed payer,
        uint256 amount,
        uint256 fee
    );

    function setUp() public {
        router = new SpecieRouter(owner, feeCollector, FEE_BPS);
        vm.deal(customer, 1000 * ONE_USDC);
    }

    function test_pay_splitsBetweenMerchantAndFeeCollector() public {
        uint256 amount = 25 * ONE_USDC;
        uint256 expectedFee = (amount * FEE_BPS) / 10_000;

        vm.prank(customer);
        router.pay{value: amount}(bytes32(uint256(1)), merchant);

        assertEq(merchant.balance, amount - expectedFee, "merchant net");
        assertEq(feeCollector.balance, expectedFee, "fee");
        assertEq(address(router).balance, 0, "router must never hold funds");
    }

    function test_pay_emitsGrossAmountNotNet() public {
        uint256 amount = 25 * ONE_USDC;
        uint256 expectedFee = (amount * FEE_BPS) / 10_000;

        // Reconciliation compares against what was invoiced, so this must be gross.
        vm.expectEmit(true, true, true, true);
        emit PaymentReceived(bytes32(uint256(1)), merchant, customer, amount, expectedFee);

        vm.prank(customer);
        router.pay{value: amount}(bytes32(uint256(1)), merchant);
    }

    function test_pay_worksWithZeroFee() public {
        vm.prank(owner);
        router.setFeeBps(0);

        vm.prank(customer);
        router.pay{value: ONE_USDC}(bytes32(uint256(1)), merchant);

        assertEq(merchant.balance, ONE_USDC);
        assertEq(feeCollector.balance, 0);
        assertEq(address(router).balance, 0);
    }

    function test_pay_worksWhenMerchantIsAContract() public {
        AcceptingReceiver contractMerchant = new AcceptingReceiver();

        vm.prank(customer);
        router.pay{value: ONE_USDC}(bytes32(uint256(1)), address(contractMerchant));

        assertEq(address(contractMerchant).balance, ONE_USDC - (ONE_USDC * FEE_BPS) / 10_000);
    }

    /// @dev The two legs must account for every wei.
    function testFuzz_pay_conservesValueExactly(uint256 amount, uint16 feeBps) public {
        amount = bound(amount, 1, 1_000_000 * ONE_USDC);
        feeBps = uint16(bound(feeBps, 0, router.MAX_FEE_BPS()));

        vm.prank(owner);
        router.setFeeBps(feeBps);
        vm.deal(customer, amount);

        vm.prank(customer);
        router.pay{value: amount}(bytes32(uint256(1)), merchant);

        assertEq(merchant.balance + feeCollector.balance, amount, "value must be conserved");
        assertEq(address(router).balance, 0, "no dust may remain");
    }

    /// @dev Rounding must favour the merchant, never the operator.
    function testFuzz_pay_feeRoundsDown(uint256 amount) public {
        amount = bound(amount, 1, 1_000_000 * ONE_USDC);
        vm.deal(customer, amount);

        vm.prank(customer);
        router.pay{value: amount}(bytes32(uint256(1)), merchant);

        assertLe(feeCollector.balance * 10_000, amount * FEE_BPS, "fee rounded up");
    }

    function test_pay_dustAmountYieldsNoFee() public {
        // 1 wei at 0.5% rounds to a zero fee; the merchant takes it all.
        vm.prank(customer);
        router.pay{value: 1}(bytes32(uint256(1)), merchant);

        assertEq(merchant.balance, 1);
        assertEq(feeCollector.balance, 0);
    }

    function test_pay_revertsOnReusedPaymentId() public {
        bytes32 paymentId = bytes32(uint256(1));

        vm.prank(customer);
        router.pay{value: ONE_USDC}(paymentId, merchant);

        vm.prank(customer);
        vm.expectRevert(
            abi.encodeWithSelector(SpecieRouter.PaymentAlreadySettled.selector, paymentId)
        );
        router.pay{value: ONE_USDC}(paymentId, merchant);
    }

    function test_pay_reusedIdBlockedEvenForDifferentMerchant() public {
        bytes32 paymentId = bytes32(uint256(1));

        vm.prank(customer);
        router.pay{value: ONE_USDC}(paymentId, merchant);

        vm.prank(customer);
        vm.expectRevert(
            abi.encodeWithSelector(SpecieRouter.PaymentAlreadySettled.selector, paymentId)
        );
        router.pay{value: ONE_USDC}(paymentId, makeAddr("otherMerchant"));
    }

    /// @dev The guard reverts the inner call, which unwinds the whole payment.
    function test_pay_revertsWhenMerchantReenters() public {
        bytes32 paymentId = bytes32(uint256(1));
        ReentrantMerchant attacker = new ReentrantMerchant(router, paymentId);

        vm.prank(customer);
        vm.expectRevert(
            abi.encodeWithSelector(SpecieRouter.TransferFailed.selector, address(attacker))
        );
        router.pay{value: ONE_USDC}(paymentId, address(attacker));

        assertEq(address(attacker).balance, 0, "attacker kept funds");
        assertEq(address(router).balance, 0, "router retained funds");
        assertFalse(router.paid(paymentId), "id marked settled despite revert");
    }

    function test_pay_revertsOnZeroMerchant() public {
        vm.prank(customer);
        vm.expectRevert(SpecieRouter.ZeroAddress.selector);
        router.pay{value: ONE_USDC}(bytes32(uint256(1)), address(0));
    }

    function test_pay_revertsOnZeroValue() public {
        vm.prank(customer);
        vm.expectRevert(SpecieRouter.ZeroAmount.selector);
        router.pay{value: 0}(bytes32(uint256(1)), merchant);
    }

    /// @dev Stands in for a blocklisted merchant.
    function test_pay_revertsWhenMerchantRejectsValue() public {
        RejectingReceiver blocked = new RejectingReceiver();

        vm.prank(customer);
        vm.expectRevert(
            abi.encodeWithSelector(SpecieRouter.TransferFailed.selector, address(blocked))
        );
        router.pay{value: ONE_USDC}(bytes32(uint256(1)), address(blocked));

        assertEq(customer.balance, 1000 * ONE_USDC, "customer should be made whole");
    }

    /// @dev Fails closed rather than paying the merchant and losing the fee.
    function test_pay_revertsWhenFeeCollectorRejectsValue() public {
        RejectingReceiver badCollector = new RejectingReceiver();

        vm.prank(owner);
        router.setFeeCollector(address(badCollector));

        vm.prank(customer);
        vm.expectRevert(
            abi.encodeWithSelector(SpecieRouter.TransferFailed.selector, address(badCollector))
        );
        router.pay{value: ONE_USDC}(bytes32(uint256(1)), merchant);

        assertEq(merchant.balance, 0, "merchant paid despite failed fee transfer");
        assertEq(customer.balance, 1000 * ONE_USDC, "customer not made whole");
    }

    function test_maxFeeIsOnePercent() public view {
        assertEq(router.MAX_FEE_BPS(), 100);
    }

    function test_setFeeBps_revertsAboveCeiling() public {
        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(SpecieRouter.FeeTooHigh.selector, 101, 100));
        router.setFeeBps(101);
    }

    /// @dev Even a compromised owner key cannot exceed 1%.
    function testFuzz_setFeeBps_neverExceedsCeiling(uint16 attemptedFee) public {
        // Read the ceiling before pranking — an external call here would
        // consume the prank and the setFeeBps below would come from the test.
        uint16 ceiling = router.MAX_FEE_BPS();

        if (attemptedFee > ceiling) {
            vm.prank(owner);
            vm.expectRevert();
            router.setFeeBps(attemptedFee);
        } else {
            vm.prank(owner);
            router.setFeeBps(attemptedFee);
        }
        assertLe(router.feeBps(), ceiling);
    }

    function test_constructor_revertsAboveCeiling() public {
        vm.expectRevert(abi.encodeWithSelector(SpecieRouter.FeeTooHigh.selector, 500, 100));
        new SpecieRouter(owner, feeCollector, 500);
    }

    function test_constructor_revertsOnZeroFeeCollector() public {
        vm.expectRevert(SpecieRouter.ZeroAddress.selector);
        new SpecieRouter(owner, address(0), FEE_BPS);
    }

    function test_setFeeBps_onlyOwner() public {
        vm.prank(customer);
        vm.expectRevert(
            abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, customer)
        );
        router.setFeeBps(10);
    }

    function test_setFeeCollector_onlyOwner() public {
        vm.prank(customer);
        vm.expectRevert(
            abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, customer)
        );
        router.setFeeCollector(customer);
    }

    function test_setFeeCollector_revertsOnZero() public {
        vm.prank(owner);
        vm.expectRevert(SpecieRouter.ZeroAddress.selector);
        router.setFeeCollector(address(0));
    }

    /// @dev A mistyped address cannot orphan the contract.
    function test_ownershipTransferRequiresAcceptance() public {
        address newOwner = makeAddr("newOwner");

        vm.prank(owner);
        router.transferOwnership(newOwner);
        assertEq(router.owner(), owner, "ownership moved before acceptance");

        vm.prank(newOwner);
        router.acceptOwnership();
        assertEq(router.owner(), newOwner);
    }

    function test_pendingOwnerCannotSetFeeBeforeAccepting() public {
        address newOwner = makeAddr("newOwner");

        vm.prank(owner);
        router.transferOwnership(newOwner);

        vm.prank(newOwner);
        vm.expectRevert(
            abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, newOwner)
        );
        router.setFeeBps(10);
    }
}
