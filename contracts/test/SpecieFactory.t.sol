// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";

import {SpecieFactory} from "../src/SpecieFactory.sol";
import {PaymentForwarder} from "../src/PaymentForwarder.sol";
import {AcceptingReceiver, RejectingReceiver} from "./helpers/Receivers.sol";

contract SpecieFactoryTest is Test {
    SpecieFactory internal factory;

    address internal merchant = makeAddr("merchant");
    address internal feeCollector = makeAddr("feeCollector");
    address internal customer = makeAddr("customer");
    address internal randomThirdParty = makeAddr("randomThirdParty");

    uint16 internal constant FEE_BPS = 50; // 0.50%
    uint256 internal constant ONE_USDC = 1e18;

    bytes32 internal constant PAYMENT_ID = keccak256("payment-1");

    event PaymentSettled(
        bytes32 indexed paymentId,
        address indexed merchant,
        address indexed depositAddress,
        uint256 amount,
        uint256 fee
    );

    function setUp() public {
        factory = new SpecieFactory();
    }

    function _deposit(bytes32 paymentId) internal view returns (address) {
        return factory.computeAddress(paymentId, merchant, FEE_BPS, feeCollector);
    }

    function _settle(bytes32 paymentId) internal returns (uint256, uint256) {
        return factory.settle(paymentId, merchant, FEE_BPS, feeCollector);
    }

    function test_computeAddress_isDeterministic() public view {
        assertEq(_deposit(PAYMENT_ID), _deposit(PAYMENT_ID));
    }

    function test_computeAddress_isEmptyBeforePayment() public view {
        address deposit = _deposit(PAYMENT_ID);
        assertEq(deposit.code.length, 0);
        assertEq(deposit.balance, 0);
    }

    /// @dev Every parameter deciding where money goes is part of the address,
    ///      so no caller can redirect a payment.
    function test_computeAddress_changesWithEveryParameter() public {
        address base = _deposit(PAYMENT_ID);

        assertTrue(base != _deposit(keccak256("payment-2")), "paymentId not bound");
        assertTrue(
            base != factory.computeAddress(PAYMENT_ID, makeAddr("other"), FEE_BPS, feeCollector),
            "merchant not bound"
        );
        assertTrue(
            base != factory.computeAddress(PAYMENT_ID, merchant, FEE_BPS + 1, feeCollector),
            "feeBps not bound"
        );
        assertTrue(
            base != factory.computeAddress(PAYMENT_ID, merchant, FEE_BPS, makeAddr("otherFee")),
            "feeCollector not bound"
        );
    }

    function testFuzz_computeAddress_distinctPaymentsGetDistinctAddresses(bytes32 a, bytes32 b)
        public
        view
    {
        vm.assume(a != b);
        assertTrue(_deposit(a) != _deposit(b));
    }

    function test_settle_sweepsToMerchantAndFeeCollector() public {
        address deposit = _deposit(PAYMENT_ID);
        uint256 amount = 25 * ONE_USDC;
        uint256 expectedFee = (amount * FEE_BPS) / 10_000;

        // No contract interaction, no wallet connection, no approval.
        vm.deal(deposit, amount);

        _settle(PAYMENT_ID);

        assertEq(merchant.balance, amount - expectedFee, "merchant net");
        assertEq(feeCollector.balance, expectedFee, "fee");
        assertEq(deposit.balance, 0, "deposit address must be swept clean");
    }

    function test_settle_emitsGrossAmount() public {
        address deposit = _deposit(PAYMENT_ID);
        uint256 amount = 25 * ONE_USDC;
        vm.deal(deposit, amount);

        vm.expectEmit(true, true, true, true);
        emit PaymentSettled(PAYMENT_ID, merchant, deposit, amount, (amount * FEE_BPS) / 10_000);

        _settle(PAYMENT_ID);
    }

    function test_settle_returnsAmountAndFee() public {
        address deposit = _deposit(PAYMENT_ID);
        vm.deal(deposit, 10 * ONE_USDC);

        (uint256 amount, uint256 fee) = _settle(PAYMENT_ID);

        assertEq(amount, 10 * ONE_USDC);
        assertEq(fee, (10 * ONE_USDC * FEE_BPS) / 10_000);
    }

    /// @dev If the relayer vanished, anyone could still collect.
    function test_settle_isPermissionless() public {
        address deposit = _deposit(PAYMENT_ID);
        vm.deal(deposit, ONE_USDC);

        vm.prank(randomThirdParty);
        _settle(PAYMENT_ID);

        assertEq(merchant.balance, ONE_USDC - (ONE_USDC * FEE_BPS) / 10_000);
    }

    /// @dev A caller supplying their own merchant derives a different, empty
    ///      address, so bad arguments cannot steal funds.
    function test_settle_cannotRedirectFundsWithWrongMerchant() public {
        address deposit = _deposit(PAYMENT_ID);
        vm.deal(deposit, 100 * ONE_USDC);

        address thief = makeAddr("thief");
        address wrongDeposit = factory.computeAddress(PAYMENT_ID, thief, FEE_BPS, feeCollector);

        vm.prank(thief);
        vm.expectRevert(
            abi.encodeWithSelector(SpecieFactory.NothingToSettle.selector, wrongDeposit)
        );
        factory.settle(PAYMENT_ID, thief, FEE_BPS, feeCollector);

        // The real payment is untouched.
        assertEq(deposit.balance, 100 * ONE_USDC);
        assertEq(thief.balance, 0);
    }

    function test_settle_cannotDivertFeeToAnotherCollector() public {
        address deposit = _deposit(PAYMENT_ID);
        vm.deal(deposit, 100 * ONE_USDC);

        address thief = makeAddr("thief");
        vm.prank(thief);
        vm.expectRevert();
        factory.settle(PAYMENT_ID, merchant, FEE_BPS, thief);

        assertEq(deposit.balance, 100 * ONE_USDC, "funds moved");
    }

    function test_settle_revertsWhenNothingReceived() public {
        vm.expectRevert(
            abi.encodeWithSelector(SpecieFactory.NothingToSettle.selector, _deposit(PAYMENT_ID))
        );
        _settle(PAYMENT_ID);
    }

    /// @dev CREATE2 cannot redeploy there (non-zero nonce collides forever), so
    ///      settlement sweeps instead. Otherwise late payments would be stranded.
    function test_settle_addressKeepsWorkingAfterFirstSettlement() public {
        address deposit = _deposit(PAYMENT_ID);

        vm.deal(deposit, ONE_USDC);
        _settle(PAYMENT_ID);
        assertGt(deposit.code.length, 0, "forwarder should persist to accept later payments");

        // A late second payment to the same address.
        vm.deal(deposit, 2 * ONE_USDC);
        _settle(PAYMENT_ID);

        assertEq(merchant.balance + feeCollector.balance, 3 * ONE_USDC, "late payment lost");
        assertEq(deposit.balance, 0);
    }

    /// @dev And it must keep working indefinitely, not just for a second payment.
    function test_settle_handlesRepeatedLatePayments() public {
        address deposit = _deposit(PAYMENT_ID);

        for (uint256 i = 0; i < 5; i++) {
            vm.deal(deposit, ONE_USDC);
            _settle(PAYMENT_ID);
            assertEq(deposit.balance, 0);
        }

        assertEq(merchant.balance + feeCollector.balance, 5 * ONE_USDC);
    }

    /// @dev The sweep path must not become a way to redirect funds.
    function test_settle_lateSweepStillCannotBeRedirected() public {
        address deposit = _deposit(PAYMENT_ID);
        vm.deal(deposit, ONE_USDC);
        _settle(PAYMENT_ID);

        // Deployed forwarder now exists. A thief settling with their own
        // merchant argument derives a different, empty address.
        address thief = makeAddr("thief");
        vm.deal(deposit, ONE_USDC);
        vm.prank(thief);
        vm.expectRevert();
        factory.settle(PAYMENT_ID, thief, FEE_BPS, feeCollector);

        assertEq(thief.balance, 0);
        assertEq(deposit.balance, ONE_USDC, "funds moved");
    }

    /// @dev Bypassing the factory must be safe too; sweep() is public.
    function test_forwarder_directSweepIsSafeAndPermissionless() public {
        address deposit = _deposit(PAYMENT_ID);
        vm.deal(deposit, ONE_USDC);
        _settle(PAYMENT_ID);

        uint256 merchantBefore = merchant.balance;
        vm.deal(deposit, 4 * ONE_USDC);

        vm.prank(randomThirdParty);
        PaymentForwarder(payable(deposit)).sweep();

        assertEq(deposit.balance, 0);
        assertEq(merchant.balance - merchantBefore, 4 * ONE_USDC - (4 * ONE_USDC * FEE_BPS) / 10_000);
        assertEq(randomThirdParty.balance, 0, "caller must not profit");
    }

    /// @dev A no-op, not a revert: the relayer may race a concurrent sweep.
    function test_forwarder_sweepOnEmptyBalanceIsNoop() public {
        address deposit = _deposit(PAYMENT_ID);
        vm.deal(deposit, ONE_USDC);
        _settle(PAYMENT_ID);

        (uint256 amount, uint256 fee) = PaymentForwarder(payable(deposit)).sweep();
        assertEq(amount, 0);
        assertEq(fee, 0);
    }

    /// @dev Fails closed, leaving funds recoverable rather than half-paid.
    function test_forwarder_revertsWhenFeeCollectorRejects() public {
        RejectingReceiver badCollector = new RejectingReceiver();
        bytes32 paymentId = keccak256("bad-collector");
        address deposit =
            factory.computeAddress(paymentId, merchant, FEE_BPS, address(badCollector));
        vm.deal(deposit, 10 * ONE_USDC);

        vm.expectRevert();
        factory.settle(paymentId, merchant, FEE_BPS, address(badCollector));

        assertEq(deposit.balance, 10 * ONE_USDC, "funds must survive");
        assertEq(merchant.balance, 0, "merchant paid despite failed fee leg");
    }

    function test_forwarder_exposesImmutableDestinations() public {
        address deposit = _deposit(PAYMENT_ID);
        vm.deal(deposit, ONE_USDC);
        _settle(PAYMENT_ID);

        PaymentForwarder forwarder = PaymentForwarder(payable(deposit));
        assertEq(forwarder.MERCHANT(), merchant);
        assertEq(forwarder.FEE_BPS(), FEE_BPS);
        assertEq(forwarder.FEE_COLLECTOR(), feeCollector);
    }

    function test_settle_handlesUnderpayment() public {
        // The contract settles whatever arrived. Deciding that 5 USDC does not
        // satisfy a 25 USDC invoice is the watcher's job, off-chain — enforcing
        // it here would need a merchant transaction per payment.
        address deposit = _deposit(PAYMENT_ID);
        vm.deal(deposit, 5 * ONE_USDC);

        (uint256 amount,) = _settle(PAYMENT_ID);
        assertEq(amount, 5 * ONE_USDC);
    }

    /// @dev A blocklisted merchant: funds stay put and can be retried later.
    function test_settle_revertsAndPreservesFundsWhenMerchantRejects() public {
        RejectingReceiver blocked = new RejectingReceiver();
        bytes32 paymentId = keccak256("blocked");
        address deposit =
            factory.computeAddress(paymentId, address(blocked), FEE_BPS, feeCollector);
        vm.deal(deposit, 10 * ONE_USDC);

        vm.expectRevert();
        factory.settle(paymentId, address(blocked), FEE_BPS, feeCollector);

        assertEq(deposit.balance, 10 * ONE_USDC, "funds must survive a failed settlement");
        assertEq(deposit.code.length, 0, "must remain settleable later");
    }

    function test_settle_worksWhenMerchantIsAContract() public {
        AcceptingReceiver contractMerchant = new AcceptingReceiver();
        bytes32 paymentId = keccak256("contract-merchant");
        address deposit =
            factory.computeAddress(paymentId, address(contractMerchant), FEE_BPS, feeCollector);
        vm.deal(deposit, ONE_USDC);

        factory.settle(paymentId, address(contractMerchant), FEE_BPS, feeCollector);

        assertEq(address(contractMerchant).balance, ONE_USDC - (ONE_USDC * FEE_BPS) / 10_000);
    }

    function testFuzz_settle_conservesValueExactly(uint256 amount, uint16 feeBps) public {
        amount = bound(amount, 1, 1_000_000 * ONE_USDC);
        feeBps = uint16(bound(feeBps, 0, factory.MAX_FEE_BPS()));

        address deposit = factory.computeAddress(PAYMENT_ID, merchant, feeBps, feeCollector);
        vm.deal(deposit, amount);

        factory.settle(PAYMENT_ID, merchant, feeBps, feeCollector);

        assertEq(merchant.balance + feeCollector.balance, amount, "value not conserved");
        assertEq(deposit.balance, 0, "dust stranded at deposit address");
    }

    function test_computeAddress_revertsAboveFeeCeiling() public {
        vm.expectRevert(abi.encodeWithSelector(SpecieFactory.FeeTooHigh.selector, 101, 100));
        factory.computeAddress(PAYMENT_ID, merchant, 101, feeCollector);
    }

    function test_computeAddress_revertsOnZeroMerchant() public {
        vm.expectRevert(SpecieFactory.ZeroAddress.selector);
        factory.computeAddress(PAYMENT_ID, address(0), FEE_BPS, feeCollector);
    }

    function test_computeAddress_revertsOnZeroFeeCollector() public {
        vm.expectRevert(SpecieFactory.ZeroAddress.selector);
        factory.computeAddress(PAYMENT_ID, merchant, FEE_BPS, address(0));
    }

    function test_pendingBalance_reflectsDeposits() public {
        assertEq(factory.pendingBalance(PAYMENT_ID, merchant, FEE_BPS, feeCollector), 0);

        vm.deal(_deposit(PAYMENT_ID), 7 * ONE_USDC);
        assertEq(
            factory.pendingBalance(PAYMENT_ID, merchant, FEE_BPS, feeCollector), 7 * ONE_USDC
        );
    }

    /// @dev The factory is a pure router: it must never accumulate a balance.
    function test_factory_neverHoldsFunds() public {
        address deposit = _deposit(PAYMENT_ID);
        vm.deal(deposit, 100 * ONE_USDC);

        _settle(PAYMENT_ID);

        assertEq(address(factory).balance, 0);
    }

    function test_factory_rejectsDirectValue() public {
        // No receive/fallback: value sent to the factory itself bounces rather
        // than being silently absorbed with no way to recover it.
        vm.deal(customer, ONE_USDC);
        vm.prank(customer);
        (bool ok,) = address(factory).call{value: ONE_USDC}("");
        assertFalse(ok, "factory should not accept bare value");
    }
}
