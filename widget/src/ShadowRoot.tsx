"use client";

import { useEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";

/**
 * Renders children inside a shadow root with an isolated stylesheet.
 *
 * The widget is embedded in sites we do not control. Without isolation a
 * merchant's `button { display: none }` or a global CSS reset can silently
 * break a checkout, and our styles can equally wreck their page. Shadow DOM
 * stops both directions.
 */
export function ShadowRoot({
  css,
  children,
}: {
  css: string;
  children: React.ReactNode;
}) {
  const hostRef = useRef<HTMLDivElement | null>(null);
  const [root, setRoot] = useState<ShadowRoot | null>(null);

  useEffect(() => {
    const host = hostRef.current;
    if (!host || root) return;

    // `open` so merchants can inspect and debug the checkout in devtools;
    // `closed` would buy no real security since the page controls the host.
    const shadow = host.attachShadow({ mode: "open" });
    const style = document.createElement("style");
    style.textContent = css;
    shadow.appendChild(style);
    setRoot(shadow);
  }, [css, root]);

  return (
    <div ref={hostRef} data-specie="">
      {root ? createPortal(children, root as unknown as Element) : null}
    </div>
  );
}
