export interface Payment {
  id: string;
  status:
    | "pending"
    | "settling"
    | "confirmed"
    | "underpaid"
    | "overpaid"
    | "expired"
    | "failed";
  amount: string;
  amount_received: string | null;
  currency: string;
  description: string | null;
  reference: string | null;
  success_url: string | null;
  line_items: Array<LineItem & { total: string }> | null;
  metadata: Record<string, unknown> | null;
  pay_url: string;
  deposit_address: string;
  merchant_address: string;
  fee_bps: number;
  path: "router" | "address" | null;
  tx_hash: string | null;
  payer_address: string | null;
  expires_at: string | null;
  settled_at: string | null;
  created_at: string;
}

export interface LineItem {
  description: string;
  /** Decimal USDC string for one unit, e.g. "9.99". */
  unit_amount: string;
  quantity: number;
}

export interface CreatePaymentParams {
  /** Decimal USDC string, e.g. "25.00". Optional when lineItems are given. */
  amount?: string;
  /** Shown at checkout. Totals to the amount, which is derived when amount is omitted. */
  lineItems?: LineItem[];
  description?: string;
  /** Your own order id. Shown at checkout, unlike idempotencyKey. */
  reference?: string;
  /** Where the payer returns after paying. Must be https. */
  successUrl?: string;
  customerEmail?: string;
  customerName?: string;
  metadata?: Record<string, unknown>;
  /** Retrying with the same key returns the original payment. */
  idempotencyKey?: string;
}

export interface SourceChain {
  key: string;
  name: string;
  /** CCTP domain id. */
  domain: number;
  chain_id: number;
  usdc: string;
  token_messenger: string;
}

/**
 * A priced cross-chain route. Everything needed to build the burn yourself if
 * you are not using the hosted checkout or the widget.
 */
export interface CrossChainQuote {
  chain: string;
  chain_id: number;
  domain: number;
  usdc: string;
  token_messenger: string;
  destination_domain: number;
  /** Pass as the CCTP mintRecipient: the payment's deposit address on Arc. */
  mint_recipient: string;
  burn_amount: string;
  burn_amount_minor: string;
  bridge_fee: string;
  /** Use as maxFee. It carries headroom — quoting the exact fee gets the fast transfer declined. */
  bridge_fee_minor: string;
  receives: string;
  fee_bps: number;
  /** 1000 is fast, 2000 standard. */
  finality_threshold: number;
}

export class SpecieError extends Error {
  readonly status: number;

  constructor(message: string, status: number) {
    super(message);
    this.name = "SpecieError";
    this.status = status;
  }
}

export interface SpecieOptions {
  apiKey: string;
  /** Defaults to the hosted API. */
  baseUrl?: string;
  timeoutMs?: number;
}

/**
 * Server-side client.
 *
 * The API key authorises creating payments, so this must only ever run on a
 * server. Shipping it to a browser would let anyone issue payments against the
 * account.
 */
export class Specie {
  readonly #apiKey: string;
  readonly #baseUrl: string;
  readonly #timeoutMs: number;

  constructor(options: SpecieOptions) {
    if (!options.apiKey) throw new Error("apiKey is required");
    this.#apiKey = options.apiKey;
    this.#baseUrl = (options.baseUrl ?? "https://specie.site").replace(/\/+$/, "");
    this.#timeoutMs = options.timeoutMs ?? 15_000;
  }

  readonly payments = {
    create: (params: CreatePaymentParams): Promise<Payment> =>
      this.#request<Payment>("POST", "/api/v1/payments", {
        body: {
          ...(params.amount === undefined ? {} : { amount: params.amount }),
          ...(params.lineItems === undefined ? {} : { line_items: params.lineItems }),
          ...(params.description === undefined ? {} : { description: params.description }),
          ...(params.reference === undefined ? {} : { reference: params.reference }),
          ...(params.successUrl === undefined ? {} : { success_url: params.successUrl }),
          ...(params.customerEmail === undefined ? {} : { customer_email: params.customerEmail }),
          ...(params.customerName === undefined ? {} : { customer_name: params.customerName }),
          ...(params.metadata === undefined ? {} : { metadata: params.metadata }),
        },
        ...(params.idempotencyKey === undefined
          ? {}
          : { idempotencyKey: params.idempotencyKey }),
      }),

    retrieve: (paymentId: string): Promise<Payment> =>
      this.#request<Payment>("GET", `/api/v1/payments/${paymentId}`),

    /** Chains a payer can pay this payment from. */
    crossChainOptions: (paymentId: string): Promise<{ chains: SourceChain[] }> =>
      this.#request("GET", `/api/public/payments/${paymentId}/cross-chain`),

    /**
     * What the payer must send from a given chain.
     *
     * The burn is above the invoice because the payer covers the bridge fee —
     * sending the invoiced amount would arrive short and register as underpaid.
     */
    crossChainQuote: (paymentId: string, chain: string): Promise<CrossChainQuote> =>
      this.#request(
        "GET",
        `/api/public/payments/${paymentId}/cross-chain?chain=${encodeURIComponent(chain)}`,
      ),

    /**
     * Hand over the payer's burn so it gets redeemed on Arc.
     *
     * Only needed if you build your own checkout — the hosted page and the
     * widget do this for you. Nothing is credited here: the payment settles
     * when the bridged funds actually arrive.
     */
    recordCrossChainBurn: (
      paymentId: string,
      params: { chain: string; txHash: string },
    ): Promise<{ recorded: boolean; status: string }> =>
      this.#request("POST", `/api/public/payments/${paymentId}/cross-chain`, {
        body: { chain: params.chain, tx_hash: params.txHash },
      }),
  };

  readonly webhookEndpoints = {
    create: (url: string): Promise<{ id: string; url: string; secret: string }> =>
      this.#request("POST", "/api/v1/webhook_endpoints", { body: { url } }),

    list: (): Promise<{ data: Array<{ id: string; url: string; enabled: boolean }> }> =>
      this.#request("GET", "/api/v1/webhook_endpoints"),

    remove: (id: string): Promise<void> =>
      this.#request("DELETE", `/api/v1/webhook_endpoints/${id}`),
  };

  async #request<T>(
    method: string,
    path: string,
    options: { body?: unknown; idempotencyKey?: string } = {},
  ): Promise<T> {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), this.#timeoutMs);

    try {
      const response = await fetch(`${this.#baseUrl}${path}`, {
        method,
        headers: {
          authorization: `Bearer ${this.#apiKey}`,
          ...(options.body === undefined ? {} : { "content-type": "application/json" }),
          ...(options.idempotencyKey === undefined
            ? {}
            : { "idempotency-key": options.idempotencyKey }),
        },
        ...(options.body === undefined ? {} : { body: JSON.stringify(options.body) }),
        signal: controller.signal,
      });

      if (response.status === 204) return undefined as T;

      const text = await response.text();
      const parsed = text ? (JSON.parse(text) as unknown) : undefined;

      if (!response.ok) {
        const message =
          (parsed as { error?: string } | undefined)?.error ??
          `Request failed with status ${response.status}`;
        throw new SpecieError(message, response.status);
      }

      return parsed as T;
    } catch (err) {
      if (err instanceof SpecieError) throw err;
      if (err instanceof Error && err.name === "AbortError") {
        throw new SpecieError(`Request timed out after ${this.#timeoutMs}ms`, 408);
      }
      throw new SpecieError(
        err instanceof Error ? err.message : "Request failed",
        0,
      );
    } finally {
      clearTimeout(timer);
    }
  }
}
