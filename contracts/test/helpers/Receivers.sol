// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {SpecieRouter} from "../../src/SpecieRouter.sol";

/// @notice A well-behaved merchant that happens to be a contract.
contract AcceptingReceiver {
    receive() external payable {}
}

/// @notice Rejects incoming value. Local stand-in for a blocklisted merchant.
contract RejectingReceiver {
    error Nope();

    receive() external payable {
        revert Nope();
    }
}

/// @notice A merchant that re-enters the router while being paid.
contract ReentrantMerchant {
    SpecieRouter private immutable ROUTER;
    bytes32 private immutable PAYMENT_ID;
    bool public attempted;

    constructor(SpecieRouter router, bytes32 paymentId) {
        ROUTER = router;
        PAYMENT_ID = paymentId;
    }

    receive() external payable {
        if (attempted) return;
        attempted = true;
        ROUTER.pay{value: msg.value}(PAYMENT_ID, address(this));
    }
}
