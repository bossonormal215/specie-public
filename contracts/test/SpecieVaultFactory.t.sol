// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {SpecieVaultFactory} from "../src/SpecieVaultFactory.sol";
import {PaymentVault} from "../src/PaymentVault.sol";
import {Chains} from "../src/Chains.sol";
import {AcceptingReceiver, RejectingReceiver} from "./helpers/Receivers.sol";
import {MockUSDC, MockTokenMessenger} from "./helpers/Cctp.sol";

contract SpecieVaultFactoryTest is Test {
    SpecieVaultFactory internal factory;

    address internal merchant = makeAddr("merchant");
    address internal feeCollector = makeAddr("feeCollector");
    address internal randomThirdParty = makeAddr("randomThirdParty");

    uint16 internal constant FEE_BPS = 50; // 0.50%
    uint256 internal constant ONE_USDC_NATIVE = 1e18; // Arc native, 18dp
    uint256 internal constant ONE_USDC = 1e6; // source-chain ERC-20, 6dp

    uint256 internal constant ARC = 5042002;
    uint256 internal constant BASE_SEPOLIA = 84532;

    bytes32 internal constant PAYMENT_ID = keccak256("payment-1");

    address internal constant TOKEN_MESSENGER = 0x8FE6B999Dc680CcFDD5Bf7EB0974218be2542DAA;
    address internal constant BASE_USDC = 0x036CbD53842c5426634e7929541eC2318f3dCF7e;

    function setUp() public {
        // The test contract is the owner, so it can call rescueToken directly.
        factory = new SpecieVaultFactory(address(this));
    }

    function _deposit(bytes32 paymentId) internal view returns (address) {
        return factory.computeAddress(paymentId, merchant, FEE_BPS, feeCollector);
    }

    // --- Address parity: the whole premise ---

    /// @dev The deposit address must not depend on the chain. Computed on Arc
    ///      and on Base with the same factory, it has to match, or the mint
    ///      recipient would not equal the address a payer funded elsewhere.
    function test_computeAddress_isIdenticalAcrossChains() public {
        vm.chainId(ARC);
        address onArc = _deposit(PAYMENT_ID);
        vm.chainId(BASE_SEPOLIA);
        address onBase = _deposit(PAYMENT_ID);
        assertEq(onArc, onBase, "deposit address diverges across chains");
    }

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

    // --- Arc: native forward, matching PaymentForwarder ---

    function test_arc_settle_forwardsToMerchantAndFeeCollector() public {
        vm.chainId(ARC);
        address deposit = _deposit(PAYMENT_ID);
        vm.deal(deposit, ONE_USDC_NATIVE);

        factory.settle(PAYMENT_ID, merchant, FEE_BPS, feeCollector);

        uint256 fee = (ONE_USDC_NATIVE * FEE_BPS) / 10_000;
        assertEq(merchant.balance, ONE_USDC_NATIVE - fee, "merchant leg");
        assertEq(feeCollector.balance, fee, "fee leg");
        assertEq(deposit.balance, 0, "deposit drained");
    }

    function test_arc_settle_isPermissionless() public {
        vm.chainId(ARC);
        address deposit = _deposit(PAYMENT_ID);
        vm.deal(deposit, ONE_USDC_NATIVE);

        vm.prank(randomThirdParty);
        factory.settle(PAYMENT_ID, merchant, FEE_BPS, feeCollector);
        assertEq(merchant.balance, ONE_USDC_NATIVE - (ONE_USDC_NATIVE * FEE_BPS) / 10_000);
    }

    /// @dev Settling with the wrong merchant targets a different, empty address.
    function test_arc_cannotRedirectWithWrongMerchant() public {
        vm.chainId(ARC);
        address deposit = _deposit(PAYMENT_ID);
        vm.deal(deposit, ONE_USDC_NATIVE);

        address attacker = makeAddr("attacker");
        vm.expectRevert();
        factory.settle(PAYMENT_ID, attacker, FEE_BPS, feeCollector);
        assertEq(deposit.balance, ONE_USDC_NATIVE, "funds untouched");
    }

    function test_arc_lateArrivalSweptNotRedeployed() public {
        vm.chainId(ARC);
        address deposit = _deposit(PAYMENT_ID);
        vm.deal(deposit, ONE_USDC_NATIVE);
        factory.settle(PAYMENT_ID, merchant, FEE_BPS, feeCollector);

        vm.deal(deposit, ONE_USDC_NATIVE); // a second payment to the same address
        factory.settle(PAYMENT_ID, merchant, FEE_BPS, feeCollector);

        uint256 fee = (ONE_USDC_NATIVE * FEE_BPS) / 10_000;
        assertEq(merchant.balance, 2 * (ONE_USDC_NATIVE - fee), "both payments forwarded");
    }

    function testFuzz_arc_conservesValueExactly(uint256 amount, uint16 feeBps) public {
        vm.chainId(ARC);
        feeBps = uint16(bound(feeBps, 0, factory.MAX_FEE_BPS()));
        amount = bound(amount, 1, 1e30);

        address deposit = factory.computeAddress(PAYMENT_ID, merchant, feeBps, feeCollector);
        vm.deal(deposit, amount);
        factory.settle(PAYMENT_ID, merchant, feeBps, feeCollector);

        assertEq(merchant.balance + feeCollector.balance, amount, "value conserved");
    }

    // --- Source chain: bridge via CCTP ---

    function _installCctp() internal {
        vm.chainId(BASE_SEPOLIA);
        deployCodeTo("Cctp.sol:MockUSDC", BASE_USDC);
        deployCodeTo("Cctp.sol:MockTokenMessenger", TOKEN_MESSENGER);
    }

    function test_source_settle_burnsToArcRecipientSelf() public {
        _installCctp();
        address deposit = _deposit(PAYMENT_ID);
        MockUSDC(BASE_USDC).mint(deposit, 100 * ONE_USDC);

        factory.settle(PAYMENT_ID, merchant, FEE_BPS, feeCollector);

        MockTokenMessenger m = MockTokenMessenger(TOKEN_MESSENGER);
        (
            uint256 amount,
            uint32 destinationDomain,
            bytes32 mintRecipient,
            address burnToken,
            bytes32 destinationCaller,
            uint256 maxFee,
            uint32 minFinalityThreshold
        ) = m.lastBurn();

        assertEq(amount, 100 * ONE_USDC, "burns full balance");
        assertEq(destinationDomain, Chains.ARC_DOMAIN, "to Arc");
        assertEq(mintRecipient, bytes32(uint256(uint160(deposit))), "recipient is the vault itself");
        assertEq(burnToken, BASE_USDC, "burns USDC");
        assertEq(destinationCaller, bytes32(0), "open redeemer");
        assertEq(minFinalityThreshold, 1000, "fast finality");
        assertLe(maxFee, (100 * ONE_USDC * 30) / 10_000, "maxFee within ceiling");
        assertGt(maxFee, 0, "maxFee non-zero so fast is not declined");
        assertEq(IERC20(BASE_USDC).balanceOf(deposit), 0, "deposit drained");
    }

    /// @dev The recipient is address(this), never a caller argument, so a hostile
    ///      caller settling still bridges to the payment's own address.
    function test_source_cannotRedirectBridge() public {
        _installCctp();
        address deposit = _deposit(PAYMENT_ID);
        MockUSDC(BASE_USDC).mint(deposit, 100 * ONE_USDC);

        vm.prank(randomThirdParty);
        factory.settle(PAYMENT_ID, merchant, FEE_BPS, feeCollector);

        (,, bytes32 mintRecipient,,,,) = MockTokenMessenger(TOKEN_MESSENGER).lastBurn();
        assertEq(mintRecipient, bytes32(uint256(uint160(deposit))), "still the vault");
    }

    function test_source_lateArrivalBridgedNotRedeployed() public {
        _installCctp();
        address deposit = _deposit(PAYMENT_ID);
        MockUSDC(BASE_USDC).mint(deposit, 100 * ONE_USDC);
        factory.settle(PAYMENT_ID, merchant, FEE_BPS, feeCollector);

        MockUSDC(BASE_USDC).mint(deposit, 50 * ONE_USDC);
        factory.settle(PAYMENT_ID, merchant, FEE_BPS, feeCollector);

        assertEq(MockTokenMessenger(TOKEN_MESSENGER).burnCount(), 2, "second arrival bridged");
        (uint256 amount,,,,,,) = MockTokenMessenger(TOKEN_MESSENGER).lastBurn();
        assertEq(amount, 50 * ONE_USDC, "second burn is the new balance");
    }

    function test_source_nothingToSettleReverts() public {
        _installCctp();
        vm.expectRevert();
        factory.settle(PAYMENT_ID, merchant, FEE_BPS, feeCollector);
    }

    function test_pendingBalance_readsRightAssetPerChain() public {
        // Arc: native.
        vm.chainId(ARC);
        address deposit = _deposit(PAYMENT_ID);
        vm.deal(deposit, ONE_USDC_NATIVE);
        assertEq(factory.pendingBalance(PAYMENT_ID, merchant, FEE_BPS, feeCollector), ONE_USDC_NATIVE);

        // Source: USDC ERC-20.
        _installCctp();
        MockUSDC(BASE_USDC).mint(deposit, 7 * ONE_USDC);
        assertEq(factory.pendingBalance(PAYMENT_ID, merchant, FEE_BPS, feeCollector), 7 * ONE_USDC);
    }

    // --- Guards shared with v1 ---

    function test_settle_rejectsFeeAboveCeiling() public {
        vm.chainId(ARC);
        uint16 tooHigh = factory.MAX_FEE_BPS() + 1;
        vm.expectRevert();
        factory.settle(PAYMENT_ID, merchant, tooHigh, feeCollector);
    }

    function test_settle_rejectsZeroMerchant() public {
        vm.chainId(ARC);
        vm.expectRevert();
        factory.settle(PAYMENT_ID, address(0), FEE_BPS, feeCollector);
    }

    /// @dev A blocklisted merchant reverts the whole settlement, leaving funds
    ///      recoverable rather than stuck mid-transfer.
    function test_arc_rejectingMerchantRevertsSettlement() public {
        vm.chainId(ARC);
        address bad = address(new RejectingReceiver());
        address deposit = factory.computeAddress(PAYMENT_ID, bad, FEE_BPS, feeCollector);
        vm.deal(deposit, ONE_USDC_NATIVE);

        vm.expectRevert();
        factory.settle(PAYMENT_ID, bad, FEE_BPS, feeCollector);
        assertEq(deposit.balance, ONE_USDC_NATIVE, "funds still recoverable");
    }

    function test_factory_neverHoldsFunds() public {
        vm.chainId(ARC);
        address deposit = _deposit(PAYMENT_ID);
        vm.deal(deposit, ONE_USDC_NATIVE);
        factory.settle(PAYMENT_ID, merchant, FEE_BPS, feeCollector);
        assertEq(address(factory).balance, 0);
    }

    // --- Rescue: recover mistakes without ever touching a payment ---

    function _rescue(address token, address to) internal {
        factory.rescueToken(PAYMENT_ID, merchant, FEE_BPS, feeCollector, token, to);
    }

    function test_rescue_foreignTokenOnSourceChain() public {
        _installCctp();
        address deposit = _deposit(PAYMENT_ID);
        MockUSDC wrong = new MockUSDC(); // a stand-in for any non-USDC token
        wrong.mint(deposit, 42 * ONE_USDC);

        address recover = makeAddr("recover");
        _rescue(address(wrong), recover);

        assertEq(wrong.balanceOf(recover), 42 * ONE_USDC, "wrong token returned");
        assertEq(wrong.balanceOf(deposit), 0, "deposit cleared");
    }

    function test_rescue_nativeGasOnSourceChain() public {
        _installCctp();
        address deposit = _deposit(PAYMENT_ID);
        vm.deal(deposit, 1 ether); // ETH sent to a source-chain address by mistake

        address recover = makeAddr("recover");
        _rescue(address(0), recover);

        assertEq(recover.balance, 1 ether, "native gas returned");
    }

    /// @dev The line that must never move: the canonical USDC on a source chain
    ///      is the payment and rescue has to refuse it.
    function test_rescue_cannotTakeSourceUsdc() public {
        _installCctp();
        address deposit = _deposit(PAYMENT_ID);
        MockUSDC(BASE_USDC).mint(deposit, 100 * ONE_USDC);

        vm.expectRevert();
        _rescue(BASE_USDC, makeAddr("attacker"));
    }

    /// @dev On Arc the payment is native; rescue must refuse both native and the
    ///      0x3600 ERC-20 view over the same balance.
    function test_rescue_cannotTakeArcNative() public {
        vm.chainId(ARC);
        address deposit = _deposit(PAYMENT_ID);
        vm.deal(deposit, ONE_USDC_NATIVE);

        vm.expectRevert();
        _rescue(address(0), makeAddr("attacker"));

        vm.expectRevert();
        _rescue(0x3600000000000000000000000000000000000000, makeAddr("attacker"));
    }

    function test_rescue_foreignTokenOnArc() public {
        vm.chainId(ARC);
        address deposit = _deposit(PAYMENT_ID);
        MockUSDC wrong = new MockUSDC();
        wrong.mint(deposit, 5 * ONE_USDC);

        address recover = makeAddr("recover");
        _rescue(address(wrong), recover);
        assertEq(wrong.balanceOf(recover), 5 * ONE_USDC, "foreign token recovered on Arc");
    }

    function test_rescue_onlyOwner() public {
        _installCctp();
        MockUSDC wrong = new MockUSDC();
        wrong.mint(_deposit(PAYMENT_ID), ONE_USDC);

        vm.prank(randomThirdParty);
        vm.expectRevert();
        _rescue(address(wrong), randomThirdParty);
    }

    /// @dev A late mistake to an already-settled address is still recoverable.
    function test_rescue_afterVaultDeployed() public {
        _installCctp();
        address deposit = _deposit(PAYMENT_ID);
        MockUSDC(BASE_USDC).mint(deposit, 100 * ONE_USDC);
        factory.settle(PAYMENT_ID, merchant, FEE_BPS, feeCollector); // vault now has code

        MockUSDC wrong = new MockUSDC();
        wrong.mint(deposit, ONE_USDC);
        address recover = makeAddr("recover");
        _rescue(address(wrong), recover);
        assertEq(wrong.balanceOf(recover), ONE_USDC, "recovered after deploy");
    }

    /// @dev The vault trusts only the factory to call rescue.
    function test_vault_rescueRejectsNonFactory() public {
        _installCctp();
        address deposit = _deposit(PAYMENT_ID);
        MockUSDC(BASE_USDC).mint(deposit, 100 * ONE_USDC);
        factory.settle(PAYMENT_ID, merchant, FEE_BPS, feeCollector);

        vm.prank(randomThirdParty);
        vm.expectRevert();
        PaymentVault(payable(deposit)).rescue(address(0), randomThirdParty);
    }
}
