import { createHmac, timingSafeEqual } from "node:crypto";

/**
 * Signature verification is duplicated here rather than imported from the
 * server packages: this is the one module merchants run, and it must not drag
 * a database driver or chain client into their application.
 */
const SCHEME_VERSION = "v1";

export const DEFAULT_TOLERANCE_SECONDS = 300;

export class WebhookSignatureError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "WebhookSignatureError";
  }
}

export interface ArcWebhookEvent<T = PaymentEventData> {
  event: string;
  created: number;
  data: T;
}

export interface PaymentEventData {
  id: string;
  status: string;
  amount: string;
  amount_received: string | null;
  currency: string;
  description: string | null;
  metadata: Record<string, unknown> | null;
  deposit_address: string;
  merchant_address: string;
  tx_hash: string | null;
  payer_address: string | null;
  path: string | null;
  settled_at: string | null;
}

/**
 * Verify a webhook and return its parsed body.
 *
 * `payload` must be the **raw** request body. Re-serialising the parsed JSON
 * changes the bytes and the signature will not match — this is the single most
 * common integration mistake.
 *
 * Throws rather than returning false so an unverified payload cannot be used by
 * accident.
 */
export function constructEvent(params: {
  payload: string | Buffer;
  signature: string | null | undefined;
  secret: string;
  toleranceSeconds?: number;
  now?: number;
}): ArcWebhookEvent {
  const payload =
    typeof params.payload === "string" ? params.payload : params.payload.toString("utf8");
  const tolerance = params.toleranceSeconds ?? DEFAULT_TOLERANCE_SECONDS;
  const now = params.now ?? Math.floor(Date.now() / 1000);

  if (!params.signature) {
    throw new WebhookSignatureError("Missing X-Specie-Signature header");
  }

  let timestamp: number | undefined;
  const provided: string[] = [];

  for (const part of params.signature.split(",")) {
    const [key, value] = part.trim().split("=");
    if (!key || !value) continue;
    if (key === "t") {
      const parsed = Number(value);
      if (Number.isInteger(parsed)) timestamp = parsed;
    } else if (key === SCHEME_VERSION) {
      provided.push(value);
    }
  }

  if (timestamp === undefined || provided.length === 0) {
    throw new WebhookSignatureError("Malformed X-Specie-Signature header");
  }

  if (Math.abs(now - timestamp) > tolerance) {
    throw new WebhookSignatureError(
      `Timestamp outside the ${tolerance}s tolerance — possible replay`,
    );
  }

  const expected = Buffer.from(
    createHmac("sha256", params.secret).update(`${timestamp}.${payload}`).digest("hex"),
    "hex",
  );

  const matched = provided.some((candidate) => {
    let actual: Buffer;
    try {
      actual = Buffer.from(candidate, "hex");
    } catch {
      return false;
    }
    return actual.length === expected.length && timingSafeEqual(actual, expected);
  });

  if (!matched) throw new WebhookSignatureError("Signature does not match");

  return JSON.parse(payload) as ArcWebhookEvent;
}
