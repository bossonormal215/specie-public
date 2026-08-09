import assert from "node:assert/strict";
import { createHmac } from "node:crypto";
import { describe, it } from "node:test";

import { WebhookSignatureError, constructEvent } from "./webhooks.ts";

const secret = "whsec_test";
const body = JSON.stringify({
  event: "payment.confirmed",
  created: 1_720_000_000,
  data: { id: "0xabc", amount: "25.00" },
});

function sign(payload: string, timestamp: number, withSecret = secret) {
  const sig = createHmac("sha256", withSecret).update(`${timestamp}.${payload}`).digest("hex");
  return `t=${timestamp},v1=${sig}`;
}

describe("constructEvent", () => {
  const now = 1_720_000_000;

  it("returns the parsed event for a valid signature", () => {
    const event = constructEvent({
      payload: body,
      signature: sign(body, now),
      secret,
      now,
    });
    assert.equal(event.event, "payment.confirmed");
    assert.equal((event.data as { id: string }).id, "0xabc");
  });

  it("accepts a Buffer payload, as frameworks hand it over", () => {
    const event = constructEvent({
      payload: Buffer.from(body, "utf8"),
      signature: sign(body, now),
      secret,
      now,
    });
    assert.equal(event.event, "payment.confirmed");
  });

  it("throws on a tampered payload", () => {
    const tampered = body.replace("25.00", "0.01");
    assert.throws(
      () => constructEvent({ payload: tampered, signature: sign(body, now), secret, now }),
      WebhookSignatureError,
    );
  });

  it("throws on the wrong secret", () => {
    assert.throws(
      () =>
        constructEvent({
          payload: body,
          signature: sign(body, now, "whsec_other"),
          secret,
          now,
        }),
      WebhookSignatureError,
    );
  });

  it("throws when the timestamp is outside tolerance", () => {
    assert.throws(
      () => constructEvent({ payload: body, signature: sign(body, now), secret, now: now + 301 }),
      /replay/,
    );
  });

  it("throws when the signature header is missing or malformed", () => {
    for (const signature of [null, undefined, "", "garbage", "t=1", "v1=abc"]) {
      assert.throws(
        () => constructEvent({ payload: body, signature, secret, now }),
        WebhookSignatureError,
        `accepted ${String(signature)}`,
      );
    }
  });

  it("rejects a re-serialised payload", () => {
    // The classic integration mistake: JSON.stringify(JSON.parse(raw)) changes
    // the bytes, so the signature no longer matches. Worth failing loudly.
    const reserialised = JSON.stringify(JSON.parse(body));
    const withSpaces = JSON.stringify(JSON.parse(body), null, 2);
    assert.doesNotThrow(() =>
      constructEvent({ payload: reserialised, signature: sign(reserialised, now), secret, now }),
    );
    assert.throws(
      () => constructEvent({ payload: withSpaces, signature: sign(body, now), secret, now }),
      WebhookSignatureError,
    );
  });
});
