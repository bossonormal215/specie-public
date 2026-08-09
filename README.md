# Specie

**A non-custodial USDC payment gateway on Arc.** A Stripe-style checkout where a
merchant is settled directly in USDC — customers can pay from any chain to a
single address, with no one holding the funds in between.

- **Live app** — https://specie.site
- **Overview / deck** — https://specie.site/deck
- **Docs** — https://specie.site/docs

> Stage: **live on Arc testnet**, with cross-chain settlement proven end to end.
> Preparing for Arc mainnet.

---

## What's in this repository

This is the public part of Specie — the pieces meant to be read, verified, and
integrated against:

| Package | What it is |
|---|---|
| [`contracts/`](contracts) | The Solidity settlement contracts on Arc, their tests, and deploy scripts |
| [`sdk/`](sdk) | The server-side TypeScript SDK — create payments, verify webhooks |
| [`widget/`](widget) | The embeddable checkout widget |

The hosted application and the settlement service live in a separate private
repository.

## How a payment moves

```
                        ┌────────────────────────┐
Customer ──USDC───────▶ │  Payment address       │ ──settle──▶ Merchant (USDC)
                        │  (same on every chain)  │
                        └────────────────────────┘
   from Arc directly, or from Base · Ethereum · Arbitrum · Avalanche · Monad,
   burned and re-minted to the same address on Arc over Circle's CCTP.
```

A merchant creates a payment. The customer pays — from a wallet on Arc in one
transaction, or by simply sending USDC to the payment's address from any
supported chain (no wallet connection, even straight from an exchange). Funds
forward to the merchant in the same transaction and a signed webhook fires.

## The non-custodial guarantee

Settlement is enforced by contracts, not by policy:

- The **router** forwards to the merchant in the same transaction, so its balance
  is always zero.
- On the address path, the **merchant, fee, and fee-collector are baked into the
  address derivation** (CREATE2). Any other set of parameters derives a different
  address holding nothing — so a payment cannot be redirected by anyone,
  including us.
- The fee is capped at **1%** in the contract.

The `NoCustody` invariant test in [`contracts/test/invariant`](contracts/test/invariant)
asserts this property holds under fuzzing.

## Cross-chain: one address on six chains

The vault factory is deployed at the **same address on every chain** via the
canonical CREATE2 deployer, so a payment's deposit address is identical
everywhere. USDC arriving on another chain is bridged to Arc with Circle's CCTP
and settled like a direct transfer.

| Chain | Chain ID | CCTP domain | `SpecieVaultFactory` |
|---|---|---|---|
| Arc testnet | 5042002 | 26 | `0xfa7956b98525cde9d3BDfA441551663800f08b24` |
| Base Sepolia | 84532 | 6 | `0xfa7956b98525cde9d3BDfA441551663800f08b24` |
| Ethereum Sepolia | 11155111 | 0 | `0xfa7956b98525cde9d3BDfA441551663800f08b24` |
| Arbitrum Sepolia | 421614 | 3 | `0xfa7956b98525cde9d3BDfA441551663800f08b24` |
| Avalanche Fuji | 43113 | 1 | `0xfa7956b98525cde9d3BDfA441551663800f08b24` |
| Monad testnet | 10143 | 15 | `0xfa7956b98525cde9d3BDfA441551663800f08b24` |

Full deployment notes in [`contracts/deployments.md`](contracts/deployments.md).

## Contracts

Foundry project. Build and test:

```bash
cd contracts
forge install foundry-rs/forge-std OpenZeppelin/openzeppelin-contracts
forge build
forge test
```

Source:

- `SpecieVaultFactory.sol` — derives per-payment vaults deterministically across
  chains; mints CCTP arrivals to the vault; settles.
- `SpecieRouter.sol` / `PaymentForwarder.sol` — the direct Arc pay path.
- `PaymentVault.sol` — a single payment's vault.
- `Chains.sol` — CCTP domains and USDC addresses per chain.

## SDK

Create a payment on your server and redirect the customer to the checkout:

```ts
import { Specie } from "@speciehq/sdk";

const specie = new Specie({ apiKey: process.env.SPECIE_API_KEY! });

const payment = await specie.payments.create({
  amount: "10.00",
  description: "Pro plan",
  successUrl: "https://yourstore.com/thanks",
});

// Send the customer to the hosted checkout.
redirect(payment.pay_url);
```

Verify webhooks. Each delivery carries an `X-Specie-Signature` header in the
format `t=<unix_seconds>,v1=<hmac_sha256>`, where the signed string is
`<timestamp>.<raw body>` (HMAC-SHA256, keyed by the endpoint secret). Pass the
**raw** request body — re-serialising the JSON changes the bytes and the
signature will not match. Timestamps outside a 300s tolerance are rejected.

```ts
import { constructEvent } from "@speciehq/sdk";

// rawBody must be the unparsed request body (string or Buffer).
const event = constructEvent({
  payload: rawBody,
  signature: req.headers["x-specie-signature"],
  secret: process.env.SPECIE_WEBHOOK_SECRET!,
  // toleranceSeconds defaults to 300
});

// event -> { event, created, data: { id, status, amount, tx_hash, ... } }
```

## Widget

Drop the checkout into any React app:

```tsx
import { SpecieCheckout } from "@speciehq/widget";

<SpecieCheckout paymentId={paymentId} onSuccess={(p) => console.log("paid", p)} />;
```

The `paymentId` comes from `payments.create` on your server — the widget never
sees your API key.

## Built for Arc, powered by Circle

USDC is Arc's native settlement and gas asset, so a payment is a single transfer
with no wrapped tokens or approvals. Cross-chain pay-ins use Circle's CCTP. The
roadmap adds EURC, Circle Mint (fiat off-ramp), and Paymaster.

## License

MIT — see [LICENSE](LICENSE).
