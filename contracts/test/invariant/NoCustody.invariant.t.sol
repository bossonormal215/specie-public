// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";

import {SpecieFactory} from "../../src/SpecieFactory.sol";
import {SpecieRouter} from "../../src/SpecieRouter.sol";

/// @notice Drives both payment paths with arbitrary sequences of actions.
contract CheckoutHandler is Test {
    SpecieRouter public immutable ROUTER;
    SpecieFactory public immutable FACTORY;

    address public immutable OWNER;
    address public immutable FEE_COLLECTOR;

    uint256 public totalPaid;

    address[] internal merchants;
    uint256 internal nonce;

    constructor(
        SpecieRouter router,
        SpecieFactory factory,
        address owner,
        address feeCollector
    ) {
        ROUTER = router;
        FACTORY = factory;
        OWNER = owner;
        FEE_COLLECTOR = feeCollector;

        merchants.push(makeAddr("merchantA"));
        merchants.push(makeAddr("merchantB"));
        merchants.push(makeAddr("merchantC"));
    }

    function _merchant(uint256 seed) internal view returns (address) {
        return merchants[seed % merchants.length];
    }

    function payViaRouter(uint256 amount, uint256 merchantSeed) external {
        amount = bound(amount, 1, 10_000 ether);
        bytes32 paymentId = keccak256(abi.encode("router", nonce++));
        vm.deal(address(this), amount);

        ROUTER.pay{value: amount}(paymentId, _merchant(merchantSeed));
        totalPaid += amount;
    }

    function payViaAddress(uint256 amount, uint256 merchantSeed, uint16 feeBps) external {
        amount = bound(amount, 1, 10_000 ether);
        feeBps = uint16(bound(feeBps, 0, FACTORY.MAX_FEE_BPS()));
        address merchant = _merchant(merchantSeed);

        bytes32 paymentId = keccak256(abi.encode("address", nonce++));
        address deposit = FACTORY.computeAddress(paymentId, merchant, feeBps, FEE_COLLECTOR);

        vm.deal(deposit, amount);
        FACTORY.settle(paymentId, merchant, feeBps, FEE_COLLECTOR);
        totalPaid += amount;
    }

    function payLateToSettledAddress(uint256 amount, uint256 merchantSeed) external {
        amount = bound(amount, 1, 10_000 ether);
        address merchant = _merchant(merchantSeed);

        bytes32 paymentId = keccak256(abi.encode("late", nonce++));
        address deposit = FACTORY.computeAddress(paymentId, merchant, 50, FEE_COLLECTOR);

        vm.deal(deposit, amount);
        FACTORY.settle(paymentId, merchant, 50, FEE_COLLECTOR);

        // Again, now that the forwarder exists.
        vm.deal(deposit, amount);
        FACTORY.settle(paymentId, merchant, 50, FEE_COLLECTOR);

        totalPaid += 2 * amount;
    }

    function changeFee(uint16 newFeeBps) external {
        newFeeBps = uint16(bound(newFeeBps, 0, ROUTER.MAX_FEE_BPS()));
        vm.prank(OWNER);
        ROUTER.setFeeBps(newFeeBps);
    }

    function merchantBalances() external view returns (uint256 total) {
        for (uint256 i = 0; i < merchants.length; i++) {
            total += merchants[i].balance;
        }
    }

    receive() external payable {}
}

contract NoCustodyInvariantTest is Test {
    SpecieRouter internal router;
    SpecieFactory internal factory;
    CheckoutHandler internal handler;

    address internal owner = makeAddr("owner");
    address internal feeCollector = makeAddr("feeCollector");

    function setUp() public {
        router = new SpecieRouter(owner, feeCollector, 50);
        factory = new SpecieFactory();
        handler = new CheckoutHandler(router, factory, owner, feeCollector);

        targetContract(address(handler));
    }

    function invariant_routerNeverHoldsFunds() public view {
        assertEq(address(router).balance, 0, "router holds funds");
    }

    function invariant_factoryNeverHoldsFunds() public view {
        assertEq(address(factory).balance, 0, "factory holds funds");
    }

    /// @dev Every wei paid in must land on a merchant or the fee collector.
    function invariant_valueIsConserved() public view {
        assertEq(
            handler.merchantBalances() + feeCollector.balance,
            handler.totalPaid(),
            "value leaked"
        );
    }

    function invariant_feeNeverExceedsCeiling() public view {
        assertLe(router.feeBps(), router.MAX_FEE_BPS(), "fee above ceiling");
    }
}
