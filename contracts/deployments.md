# Deployed contracts

## v1 — Arc-only checkout (testnet)

| Contract | Address |
|---|---|
| SpecieRouter | `0xA6A088d68dcc7492D3C19Dcbfa5A4089b4f8979E` |
| SpecieFactory | `0xedeC7FA6a0aE13597af5D907fb4F185f1b344D85` |

Still live; existing payments keep settling here.

## v2 — Cross-chain vault (testnet)

`SpecieVaultFactory` at one address on every chain, via the canonical CREATE2
deployer (`0x4e59b44847b379578588920cA78FbF26c0B4956C`) with salt
`keccak256("specie.vault.factory.v1")` and owner
`0xED42844Cd35d734fec3B65dF486158C443896b41`.

| Chain | Chain ID | CCTP domain | Address |
|---|---|---|---|
| Arc testnet | 5042002 | 26 | `0xfa7956b98525cde9d3BDfA441551663800f08b24` |
| Base Sepolia | 84532 | 6 | `0xfa7956b98525cde9d3BDfA441551663800f08b24` |
| Ethereum Sepolia | 11155111 | 0 | `0xfa7956b98525cde9d3BDfA441551663800f08b24` |
| Arbitrum Sepolia | 421614 | 3 | `0xfa7956b98525cde9d3BDfA441551663800f08b24` |
| Avalanche Fuji | 43113 | 1 | `0xfa7956b98525cde9d3BDfA441551663800f08b24` |
| Monad testnet | 10143 | 15 | `0xfa7956b98525cde9d3BDfA441551663800f08b24` |

Redeploy: `forge script script/DeployVaultFactory.s.sol:DeployVaultFactory
--rpc-url $RPC --broadcast`, same `OWNER_ADDRESS` on every chain or the address
diverges.

MAINNET: a fresh factory, a multisig owner, and the mainnet chain/USDC table in
`src/Chains.sol`. A different owner or table changes the address, so plan the
one deploy.

## Proven end-to-end (Monad → Arc)

Sent 1 USDC to a computed vault on Monad, settled it there (bridged via CCTP),
minted on Arc, forwarded to the merchant. `feeExecuted` 0, deposit drained to 0.

- Monad settle/burn `0x4c9af94b949aefbe9ec5b630d12a8def15462e71964c7f043f68b78539e3ae55`
- Arc mint `0x250f3d10c715979e829769088be96aed044296fc027070a2090d5dc0e3538c56`
