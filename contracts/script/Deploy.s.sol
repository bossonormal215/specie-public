// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Script} from "forge-std/Script.sol";
import {console} from "forge-std/console.sol";

import {SpecieFactory} from "../src/SpecieFactory.sol";
import {SpecieRouter} from "../src/SpecieRouter.sol";

/// @notice Deploys the checkout contracts.
/// @dev forge script script/Deploy.s.sol:Deploy --rpc-url $ARC_RPC_URL --broadcast
///
///      Before mainnet, OWNER_ADDRESS must be a multisig and
///      FEE_COLLECTOR_ADDRESS must not be the deployer.
contract Deploy is Script {
    function run() external returns (SpecieRouter router, SpecieFactory factory) {
        uint256 deployerKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerKey);

        address owner = vm.envOr("OWNER_ADDRESS", deployer);
        address feeCollector = vm.envOr("FEE_COLLECTOR_ADDRESS", deployer);
        uint16 feeBps = uint16(vm.envOr("FEE_BPS", uint256(50)));

        vm.startBroadcast(deployerKey);

        router = new SpecieRouter(owner, feeCollector, feeBps);
        factory = new SpecieFactory();

        vm.stopBroadcast();

        console.log("SpecieRouter ", address(router));
        console.log("SpecieFactory", address(factory));
    }
}
