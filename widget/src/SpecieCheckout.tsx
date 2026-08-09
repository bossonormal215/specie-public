"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";

import { ShadowRoot } from "./ShadowRoot.tsx";
import { widgetCss } from "./styles.ts";

/** Append the payment id so the merchant can verify server-side after the return. */
function returnUrlWithId(successUrl: string, paymentId: string): string {
  try {
    const url = new URL(successUrl);
    url.searchParams.set("payment_id", paymentId);
    return url.toString();
  } catch {
    return successUrl;
  }
}

export type PaymentStatus =
  | "pending"
  | "settling"
  | "confirmed"
  | "underpaid"
  | "overpaid"
  | "expired"
  | "failed";

export interface LineItem {
  description: string;
  unit_amount: string;
  quantity: number;
  total: string;
}

export interface PaymentSnapshot {
  id: string;
  status: PaymentStatus;
  amount: string;
  amount_received: string | null;
  description: string | null;
  deposit_address: string;
  merchant_address: string;
  tx_hash: string | null;
  expires_at: string | null;
  reference: string | null;
  invoice_number: string | null;
  customer_name: string | null;
  customer_email: string | null;
  success_url: string | null;
  line_items: LineItem[] | null;
  merchant: {
    name: string | null;
    logo_url: string | null;
    support_email: string | null;
    website_url: string | null;
  };
}

export interface SpecieCheckoutProps {
  /**
   * From `payments.create` on your server.
   *
   * There is no `amount` prop: creating a payment needs the secret key, so a
   * widget that accepted an amount would mean shipping that key to the browser.
   */
  paymentId: string;
  baseUrl?: string;
  pollIntervalMs?: number;
  onStatusChange?: (payment: PaymentSnapshot) => void;
  onSuccess?: (payment: PaymentSnapshot) => void;
}

const TERMINAL: readonly PaymentStatus[] = ["confirmed", "overpaid"];

/** MAINNET: keep in step with the source chains the API accepts. */
const CHAIN_LIST = "Arc, Base, Ethereum, Arbitrum, Avalanche and Monad";

export function SpecieCheckout({
  paymentId,
  baseUrl = "http://localhost:3000",
  pollIntervalMs = 4000,
  onStatusChange,
  onSuccess,
}: SpecieCheckoutProps) {
  const origin = baseUrl.replace(/\/+$/, "");
  const [payment, setPayment] = useState<PaymentSnapshot | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [method, setMethod] = useState<"address" | "wallet">("address");
  const [copied, setCopied] = useState<string | null>(null);
  const [checking, setChecking] = useState(false);
  const lastStatus = useRef<PaymentStatus | null>(null);

  const load = useCallback(async () => {
    const res = await fetch(`${origin}/api/public/payments/${paymentId}`, { cache: "no-store" });
    if (!res.ok) throw new Error(res.status === 404 ? "Payment not found" : "Unavailable");
    const next = (await res.json()) as PaymentSnapshot;
    setPayment(next);
    setError(null);
    if (next.status !== lastStatus.current) {
      lastStatus.current = next.status;
      onStatusChange?.(next);
      if (TERMINAL.includes(next.status)) onSuccess?.(next);
    }
    return next;
  }, [origin, paymentId, onStatusChange, onSuccess]);

  useEffect(() => {
    let cancelled = false;
    const poll = () =>
      load().catch((err) => {
        if (!cancelled) setError(err instanceof Error ? err.message : "Unavailable");
      });

    void poll();
    const timer = setInterval(() => {
      if (lastStatus.current && TERMINAL.includes(lastStatus.current)) return;
      void poll();
    }, pollIntervalMs);

    return () => {
      cancelled = true;
      clearInterval(timer);
    };
  }, [load, pollIntervalMs]);

  const copy = useCallback(async (label: string, value: string) => {
    await navigator.clipboard.writeText(value);
    setCopied(label);
    setTimeout(() => setCopied(null), 2000);
  }, []);

  async function claimSent() {
    setChecking(true);
    try {
      // No txHash: the server settles on demand — redeem and sweep — so a paid
      // checkout confirms without waiting for the worker's poll.
      await fetch(`${origin}/api/public/payments/${paymentId}/sync`, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: "{}",
      }).catch(() => {});
      await load();
    } catch {
      /* the poll keeps trying */
    } finally {
      setChecking(false);
    }
  }

  if (error && !payment) {
    return (
      <ShadowRoot css={widgetCss}>
        <div className="root">
          <div className="panel">
            <div className="body">
              <p className="error">{error}</p>
            </div>
          </div>
        </div>
      </ShadowRoot>
    );
  }

  if (!payment) {
    return (
      <ShadowRoot css={widgetCss}>
        <div className="root">
          <div className="panel">
            <div className="body">
              <div className="status">
                <span className="dot pulse" />
                <span>Loading…</span>
              </div>
            </div>
          </div>
        </div>
      </ShadowRoot>
    );
  }

  const settled = TERMINAL.includes(payment.status);
  const merchantName = payment.merchant.name ?? "this merchant";

  return (
    <ShadowRoot css={widgetCss}>
      <div className="root">
        {!settled && (
          <nav className="methods">
            <div className="methodsLabel">Pay with</div>
            <button
              type="button"
              className={`method ${method === "address" ? "methodActive" : ""}`}
              onClick={() => setMethod("address")}
            >
              Send USDC
            </button>
            <button
              type="button"
              className={`method ${method === "wallet" ? "methodActive" : ""}`}
              onClick={() => setMethod("wallet")}
            >
              Wallet
            </button>
          </nav>
        )}

        <div className="panel" style={settled ? { gridColumn: "1 / -1" } : undefined}>
          <header className="header">
            <div className="merchant">
              {payment.merchant.logo_url ? (
                <img className="logo" src={payment.merchant.logo_url} alt="" />
              ) : (
                <div className="logoFallback">{merchantName.slice(0, 1).toUpperCase()}</div>
              )}
              <div style={{ minWidth: 0 }}>
                <div className="merchantName">{merchantName}</div>
                {(payment.customer_email || payment.customer_name) && (
                  <div className="payer">{payment.customer_email ?? payment.customer_name}</div>
                )}
              </div>
            </div>
            <div className="amount">
              {payment.amount}
              <span className="currency">USDC</span>
            </div>
          </header>

          {!settled && <Summary payment={payment} />}

          {settled ? (
            <div className="body">
              <div className="status statusOk">
                <span className="dot" />
                <span>
                  {payment.status === "overpaid" ? "Paid (overpaid)" : "Payment received"}
                </span>
              </div>
              {payment.success_url && (
                <a className="button" href={returnUrlWithId(payment.success_url, payment.id)}>
                  Return to {merchantName}
                </a>
              )}
            </div>
          ) : method === "address" ? (
            <div className="body">
              <StatusLine payment={payment} />
              <div>
                <p className="sectionTitle">Send {payment.amount} USDC to this address</p>
                <p className="hint">
                  From any wallet or exchange. Works on {CHAIN_LIST}. USDC only — other tokens sent
                  here cannot be recovered automatically.
                </p>
              </div>
              <div className="qr">
                <QrCode origin={origin} paymentId={paymentId} />
              </div>
              <div>
                <div className="fieldLabel">Address</div>
                <div className="copyRow">
                  <code className="copyValue">{payment.deposit_address}</code>
                  <button
                    className="button buttonSecondary"
                    onClick={() => copy("address", payment.deposit_address)}
                    type="button"
                  >
                    {copied === "address" ? "Copied" : "Copy"}
                  </button>
                </div>
              </div>
              <div>
                <div className="fieldLabel">Amount</div>
                <div className="copyRow">
                  <code className="copyValue">{payment.amount}</code>
                  <button
                    className="button buttonSecondary"
                    onClick={() => copy("amount", payment.amount)}
                    type="button"
                  >
                    {copied === "amount" ? "Copied" : "Copy"}
                  </button>
                </div>
              </div>
              <button
                className="button buttonGhost"
                onClick={claimSent}
                disabled={checking}
                type="button"
              >
                {checking ? "Checking…" : "I've paid"}
              </button>
              <Countdown expiresAt={payment.expires_at} />
            </div>
          ) : (
            <WalletPanel
              origin={origin}
              paymentId={paymentId}
              amount={payment.amount}
              expiresAt={payment.expires_at}
            />
          )}
        </div>

        <div className="footer">
          <span>Arc · USDC</span>
          {payment.merchant.support_email ? (
            <a href={`mailto:${payment.merchant.support_email}`}>
              {payment.merchant.support_email}
            </a>
          ) : (
            <span>Secured by Specie · Built on Arc</span>
          )}
        </div>
      </div>
    </ShadowRoot>
  );
}

interface ChainOption {
  key: string;
  name: string;
}

interface CrossChainQuote {
  burn_amount: string;
  bridge_fee: string;
  receives: string;
}

/**
 * Pick a chain, then hand off to the hosted checkout to sign.
 *
 * Connecting a wallet needs a wallet library, which would defeat a
 * dependency-free widget, so the signing itself happens on the hosted page.
 * Quoting needs no wallet, so a payer choosing another chain still sees what it
 * costs before they leave.
 */
function WalletPanel({
  origin,
  paymentId,
  amount,
  expiresAt,
}: {
  origin: string;
  paymentId: string;
  amount: string;
  expiresAt: string | null;
}) {
  const [chains, setChains] = useState<ChainOption[]>([]);
  const [selected, setSelected] = useState<string>("arc");
  const [quote, setQuote] = useState<CrossChainQuote | null>(null);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    let cancelled = false;
    fetch(`${origin}/api/public/payments/${paymentId}/cross-chain`)
      .then((r) => (r.ok ? r.json() : Promise.reject(new Error("Unavailable"))))
      .then((d: { chains: ChainOption[] }) => {
        if (!cancelled) setChains(d.chains);
      })
      .catch(() => {
        if (!cancelled) setError("Could not load chains");
      });
    return () => {
      cancelled = true;
    };
  }, [origin, paymentId]);

  useEffect(() => {
    if (selected === "arc") {
      setQuote(null);
      setError(null);
      return;
    }
    let cancelled = false;
    setQuote(null);
    setError(null);

    fetch(`${origin}/api/public/payments/${paymentId}/cross-chain?chain=${selected}`)
      .then((r) => (r.ok ? r.json() : Promise.reject(new Error("Could not price this route"))))
      .then((q: CrossChainQuote) => {
        if (!cancelled) setQuote(q);
      })
      .catch((e) => {
        if (!cancelled) setError(e instanceof Error ? e.message : "Could not price this route");
      });

    return () => {
      cancelled = true;
    };
  }, [selected, origin, paymentId]);

  return (
    <div className="body">
      <div>
        <p className="sectionTitle">Pay from a wallet</p>
        <p className="hint">
          {selected === "arc"
            ? "One transaction on Arc, on the secure checkout."
            : `Bridged to Arc automatically. You cover the bridge fee so ${amount} USDC arrives in full.`}
        </p>
      </div>

      <div>
        <div className="fieldLabel">Pay from</div>
        <div className="chainGrid">
          <button
            type="button"
            className={`chainOption ${selected === "arc" ? "chainOptionActive" : ""}`}
            onClick={() => setSelected("arc")}
          >
            Arc
          </button>
          {chains.map((c) => (
            <button
              key={c.key}
              type="button"
              className={`chainOption ${selected === c.key ? "chainOptionActive" : ""}`}
              onClick={() => setSelected(c.key)}
            >
              {c.name}
            </button>
          ))}
        </div>
      </div>

      {selected !== "arc" && !quote && !error && <p className="hint">Pricing route…</p>}

      {quote && (
        <dl className="quote">
          <div className="quoteRow">
            <dt>You send</dt>
            <dd className="quoteStrong">{quote.burn_amount} USDC</dd>
          </div>
          <div className="quoteRow">
            <dt>Bridge fee</dt>
            <dd>{quote.bridge_fee} USDC</dd>
          </div>
          <div className="quoteRow">
            <dt>Merchant receives</dt>
            <dd>{quote.receives} USDC</dd>
          </div>
        </dl>
      )}

      <a
        className="button"
        href={`${origin}/pay/${paymentId}`}
        target="_blank"
        rel="noreferrer"
      >
        Open secure checkout
      </a>

      {error && <p className="error">{error}</p>}

      <Countdown expiresAt={expiresAt} />
    </div>
  );
}

function Summary({ payment }: { payment: PaymentSnapshot }) {
  const meta = [
    payment.reference && `Ref ${payment.reference}`,
    payment.invoice_number && `Invoice ${payment.invoice_number}`,
  ].filter(Boolean) as string[];

  if (!payment.description && !payment.line_items && meta.length === 0) return null;

  return (
    <section className="summary">
      {payment.description && <div className="description">{payment.description}</div>}
      {payment.line_items && (
        <table className="items">
          <tbody>
            {payment.line_items.map((item, i) => (
              <tr key={`${item.description}-${i}`}>
                <td>{item.description}</td>
                <td className="itemQty">
                  {item.quantity} × {item.unit_amount}
                </td>
                <td className="itemTotal">{item.total}</td>
              </tr>
            ))}
          </tbody>
        </table>
      )}
      {meta.length > 0 && (
        <div className="meta">
          {meta.map((m) => (
            <span key={m}>{m}</span>
          ))}
        </div>
      )}
    </section>
  );
}

function StatusLine({ payment }: { payment: PaymentSnapshot }) {
  const { status, amount_received: received } = payment;

  if (status === "underpaid") {
    return (
      <div className="status statusWarn">
        <span className="dot" />
        <span>Received {received} USDC — send the remainder to complete.</span>
      </div>
    );
  }
  if (status === "expired") {
    return (
      <div className="status statusWarn">
        <span className="dot" />
        <span>This payment expired, but funds sent now still arrive.</span>
      </div>
    );
  }
  if (status === "failed") {
    return (
      <div className="status statusWarn">
        <span className="dot" />
        <span>Settlement failed. Funds are safe and will be retried.</span>
      </div>
    );
  }
  return (
    <div className="status">
      <span className="dot pulse" />
      <span>{status === "settling" ? "Payment detected, settling…" : "Waiting for payment"}</span>
    </div>
  );
}

function Countdown({ expiresAt }: { expiresAt: string | null }) {
  const target = useMemo(() => (expiresAt ? new Date(expiresAt).getTime() : null), [expiresAt]);
  const [remaining, setRemaining] = useState<number | null>(null);

  useEffect(() => {
    if (target === null) return;
    const tick = () => setRemaining(Math.max(0, target - Date.now()));
    tick();
    const timer = setInterval(tick, 1000);
    return () => clearInterval(timer);
  }, [target]);

  if (target === null || remaining === null) return null;
  if (remaining <= 0) return <p className="hint">This payment window has closed.</p>;

  const minutes = Math.floor(remaining / 60_000);
  const seconds = Math.floor((remaining % 60_000) / 1000);

  return (
    <p className="hint">
      This address is for this payment only and expires in{" "}
      <span className={`countdown ${remaining < 120_000 ? "countdownUrgent" : ""}`}>
        {minutes}:{String(seconds).padStart(2, "0")}
      </span>
    </p>
  );
}

/** Fetched as markup so the widget carries no QR encoder. */
function QrCode({ origin, paymentId }: { origin: string; paymentId: string }) {
  const [svg, setSvg] = useState<string | null>(null);

  useEffect(() => {
    let cancelled = false;
    fetch(`${origin}/api/public/payments/${paymentId}/qr`)
      .then((res) => (res.ok ? res.text() : null))
      .then((text) => {
        if (!cancelled) setSvg(text);
      })
      .catch(() => {});
    return () => {
      cancelled = true;
    };
  }, [origin, paymentId]);

  if (!svg) return <div style={{ width: 150, height: 150 }} />;

  // Our own endpoint, encoding an address already validated as hex.
  return <span dangerouslySetInnerHTML={{ __html: svg }} />;
}
