// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

/// @notice Per-chain constants for the cross-chain deposit path.
/// @dev Every function is `internal`, so it inlines into the caller. The library
///      has no address of its own, and because the source is identical on every
///      chain the inlined bytecode is identical too — which is what lets a vault
///      keep the same CREATE2 address on Arc and on each source chain.
///
///      MAINNET: this whole table is testnet. Replace every id and address, and
///      the CCTP contracts below, with their mainnet values before going live.
library Chains {
    /// @dev Arc testnet. On Arc a vault settles natively; elsewhere it bridges.
    uint256 internal constant ARC_CHAIN_ID = 5042002;

    /// @dev Arc's CCTP domain, the burn destination from every source chain.
    uint32 internal constant ARC_DOMAIN = 26;

    /// @dev CCTP v2 contracts share one address across every supported chain.
    address internal constant TOKEN_MESSENGER = 0x8FE6B999Dc680CcFDD5Bf7EB0974218be2542DAA;

    /// @dev Arc exposes native USDC as an ERC-20 at this address over the same
    ///      ledger. A rescue must treat it as the payment, not a foreign token.
    address internal constant ARC_USDC_ERC20 = 0x3600000000000000000000000000000000000000;

    error UnsupportedChain(uint256 chainId);

    function isArc() internal view returns (bool) {
        return block.chainid == ARC_CHAIN_ID;
    }

    /// @notice USDC for the current chain. Reverts on a chain with no route,
    ///         so funds can never be burned toward a domain that cannot mint.
    function usdc() internal view returns (address) {
        uint256 id = block.chainid;
        if (id == 84532) return 0x036CbD53842c5426634e7929541eC2318f3dCF7e; // Base Sepolia
        if (id == 11155111) return 0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238; // Ethereum Sepolia
        if (id == 421614) return 0x75faf114eafb1BDbe2F0316DF893fd58CE46AA4d; // Arbitrum Sepolia
        if (id == 43113) return 0x5425890298aed601595a70AB815c96711a31Bc65; // Avalanche Fuji
        if (id == 10143) return 0x534b2f3A21130d7a60830c2Df862319e593943A3; // Monad testnet
        revert UnsupportedChain(id);
    }
}
