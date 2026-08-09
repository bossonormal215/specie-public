// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Script} from "forge-std/Script.sol";
import {console} from "forge-std/console.sol";

import {SpecieVaultFactory} from "../src/SpecieVaultFactory.sol";

/// @notice Deploys the cross-chain vault factory at the same address everywhere.
/// @dev Run once per chain, same salt each time:
///        forge script script/DeployVaultFactory.s.sol:DeployVaultFactory \
///          --rpc-url $RPC --broadcast
///
///      The `{salt}` create makes Forge route the deployment through the
///      canonical CREATE2 deployer (0x4e59b448…), so as long as the factory
///      init code is identical — which bytecode_hash="none" guarantees — the
///      address is identical on Arc and every source chain. That parity is the
///      whole point: a vault's address on Base is its address on Arc.
///
///      Idempotent: CREATE2 at an occupied address reverts, so a second run on
///      a chain already deployed simply fails rather than moving anything.
contract DeployVaultFactory is Script {
    bytes32 internal constant SALT = keccak256("specie.vault.factory.v1");

    function run() external returns (SpecieVaultFactory factory) {
        uint256 deployerKey = vm.envUint("PRIVATE_KEY");

        // Must be identical on every chain, or the factory address — and every
        // vault it derives — diverges. Pass the same OWNER_ADDRESS each run;
        // never fall back to a per-chain deployer.
        address owner = vm.envAddress("OWNER_ADDRESS");

        bytes memory initCode =
            abi.encodePacked(type(SpecieVaultFactory).creationCode, abi.encode(owner));
        address predicted = vm.computeCreate2Address(SALT, keccak256(initCode));
        console.log("chainid   ", block.chainid);
        console.log("owner     ", owner);
        console.log("predicted ", predicted);

        vm.startBroadcast(deployerKey);
        factory = new SpecieVaultFactory{salt: SALT}(owner);
        vm.stopBroadcast();

        console.log("deployed  ", address(factory));
        require(address(factory) == predicted, "address mismatch");
    }
}
