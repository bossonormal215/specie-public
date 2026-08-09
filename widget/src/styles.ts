/**
 * Plain CSS injected into the shadow root — no bundler plugin, no build step,
 * and nothing inherited from the host page.
 */
export const widgetCss = `
:host { all: initial; }

* { box-sizing: border-box; margin: 0; padding: 0; }

.root {
  --arc-bg: #ffffff;
  --arc-surface: #f7f8fa;
  --arc-border: #e3e6ea;
  --arc-text: #12161c;
  --arc-muted: #5b6470;
  --arc-subtle: #858e9a;
  --arc-accent: #1f6feb;
  --arc-accent-hover: #1a5fd0;
  --arc-success: #1a7f4b;
  --arc-success-bg: #e6f4ec;
  --arc-warning: #9a6700;
  --arc-warning-bg: #fff4e0;
  --arc-danger: #c02b2b;

  font-family: ui-sans-serif, system-ui, -apple-system, "Segoe UI", Roboto, sans-serif;
  font-size: 16px;
  line-height: 1.5;
  color: var(--arc-text);
  background: var(--arc-bg);
  border: 1px solid var(--arc-border);
  border-radius: 12px;
  overflow: hidden;
  max-width: 34rem;
  width: 100%;
  display: grid;
  grid-template-columns: 10rem 1fr;
  text-align: left;
}

@media (max-width: 34rem) {
  .root { grid-template-columns: 1fr; }
}

@media (prefers-color-scheme: dark) {
  .root {
    --arc-bg: #0d1117;
    --arc-surface: #151b23;
    --arc-border: #2a323d;
    --arc-text: #e8ecf1;
    --arc-muted: #9aa4b1;
    --arc-subtle: #6e7885;
    --arc-accent: #4a8bf5;
    --arc-accent-hover: #6ba0f7;
    --arc-success: #3fb950;
    --arc-success-bg: #12261a;
    --arc-warning: #d29922;
    --arc-warning-bg: #2a2010;
    --arc-danger: #f85149;
  }
}

.methods {
  background: var(--arc-surface);
  border-right: 1px solid var(--arc-border);
  padding: 16px 0;
}

@media (max-width: 34rem) {
  .methods {
    border-right: none;
    border-bottom: 1px solid var(--arc-border);
    display: flex;
    padding: 0;
  }
}

.methodsLabel {
  font-size: 11px;
  text-transform: uppercase;
  letter-spacing: .08em;
  color: var(--arc-subtle);
  padding: 0 16px 10px;
}

@media (max-width: 34rem) { .methodsLabel { display: none; } }

.method {
  font: inherit;
  display: block;
  width: 100%;
  padding: 10px 16px;
  background: transparent;
  border: none;
  border-left: 2px solid transparent;
  color: var(--arc-muted);
  font-size: 14px;
  text-align: left;
  cursor: pointer;
}

.method:hover { color: var(--arc-text); }

.methodActive {
  color: var(--arc-text);
  font-weight: 500;
  border-left-color: var(--arc-accent);
  background: var(--arc-bg);
}

@media (max-width: 34rem) {
  .method { text-align: center; border-left: none; border-bottom: 2px solid transparent; }
  .methodActive { border-left: none; border-bottom-color: var(--arc-accent); }
}

.panel { display: flex; flex-direction: column; min-width: 0; }

.header {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 16px;
  padding: 14px 18px;
  border-bottom: 1px solid var(--arc-border);
}

.merchant { display: flex; align-items: center; gap: 10px; min-width: 0; }

.logo { width: 36px; height: 36px; border-radius: 8px; object-fit: cover; flex: none; }

.logoFallback {
  width: 36px; height: 36px; border-radius: 8px; flex: none;
  background: rgba(31,111,235,.12); color: var(--arc-accent);
  display: grid; place-items: center; font-weight: 600;
}

.merchantName { font-weight: 600; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.payer { font-size: 11px; color: var(--arc-subtle); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; max-width: 12rem; }

.amount {
  font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
  font-variant-numeric: tabular-nums;
  font-size: 22px; font-weight: 600; letter-spacing: -.02em; white-space: nowrap;
}

.currency { font-size: 13px; color: var(--arc-muted); margin-left: 3px; }

.summary {
  padding: 14px 18px;
  border-bottom: 1px solid var(--arc-border);
  display: flex; flex-direction: column; gap: 10px;
}

.description { font-size: 14px; }

.items { width: 100%; border-collapse: collapse; font-size: 13px; }
.items td { padding: 6px 0; border-bottom: 1px solid var(--arc-border); vertical-align: top; }
.items tr:last-child td { border-bottom: none; }
.itemQty { color: var(--arc-subtle); white-space: nowrap; padding-left: 12px; }
.itemTotal {
  font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
  font-variant-numeric: tabular-nums;
  text-align: right; white-space: nowrap; padding-left: 12px;
}

.meta { display: flex; flex-wrap: wrap; gap: 6px 14px; font-size: 11px; color: var(--arc-subtle); }

.body { padding: 18px; display: flex; flex-direction: column; gap: 14px; flex: 1; }

.status {
  display: flex; align-items: center; gap: 8px;
  padding: 10px 14px; border-radius: 8px;
  font-size: 14px; font-weight: 500;
  background: var(--arc-surface); color: var(--arc-muted);
}

.statusOk { background: var(--arc-success-bg); color: var(--arc-success); }
.statusWarn { background: var(--arc-warning-bg); color: var(--arc-warning); }

.dot { width: 8px; height: 8px; border-radius: 999px; background: currentColor; flex: none; }

@keyframes arcPulse { 0%,100% { opacity: 1 } 50% { opacity: .35 } }
.pulse { animation: arcPulse 1.6s ease-in-out infinite; }
@media (prefers-reduced-motion: reduce) { .pulse { animation: none } }

.sectionTitle { font-size: 14px; font-weight: 600; }
.hint { font-size: 12px; color: var(--arc-subtle); }

.qr {
  display: flex; justify-content: center;
  padding: 12px; background: #ffffff;
  border: 1px solid var(--arc-border); border-radius: 8px;
}

.qr svg { width: 150px; height: 150px; display: block; }

.fieldLabel {
  font-size: 11px; text-transform: uppercase; letter-spacing: .06em;
  color: var(--arc-subtle); margin-bottom: 6px;
}

.copyRow { display: flex; gap: 8px; align-items: stretch; }

.copyValue {
  flex: 1; min-width: 0;
  font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
  font-size: 12px; padding: 10px;
  background: var(--arc-surface);
  border: 1px solid var(--arc-border); border-radius: 8px;
  word-break: break-all; line-height: 1.4;
}

.button {
  font: inherit; cursor: pointer;
  padding: 11px 16px; border-radius: 8px;
  border: 1px solid transparent;
  background: var(--arc-accent); color: #ffffff;
  font-weight: 500; width: 100%;
  text-align: center; text-decoration: none; display: block;
}

.button:hover { background: var(--arc-accent-hover); }
.button:disabled { opacity: .55; cursor: not-allowed; }

.buttonSecondary {
  width: auto; padding: 0 14px;
  background: var(--arc-surface); color: var(--arc-text);
  border-color: var(--arc-border); font-size: 13px; white-space: nowrap;
}

.buttonGhost { background: transparent; color: var(--arc-text); border-color: var(--arc-border); }

.countdown { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-variant-numeric: tabular-nums; }
.countdownUrgent { color: var(--arc-danger); }

.error { color: var(--arc-danger); font-size: 13px; }

.footer {
  grid-column: 1 / -1;
  padding: 10px 18px; border-top: 1px solid var(--arc-border);
  font-size: 11px; color: var(--arc-subtle);
  display: flex; justify-content: space-between; gap: 8px; flex-wrap: wrap;
}

.footer a { color: inherit; }

.chainGrid { display: grid; grid-template-columns: repeat(auto-fit, minmax(88px, 1fr)); gap: 8px; }

.chainOption {
  padding: 10px 8px; border: 1px solid var(--arc-border); border-radius: 8px;
  background: transparent; color: var(--arc-text); font: inherit; font-size: 13px;
  font-weight: 500; cursor: pointer; text-align: center;
}

.chainOption:hover:not(:disabled) { border-color: var(--arc-subtle); }
.chainOptionActive { border-color: var(--arc-accent); color: var(--arc-accent); }

.quote {
  display: flex; flex-direction: column; gap: 8px;
  padding: 12px; border: 1px solid var(--arc-border); border-radius: 8px; font-size: 13px;
}

.quoteRow { display: flex; justify-content: space-between; gap: 12px; }
.quoteRow dt { color: var(--arc-subtle); }
.quoteRow dd { margin: 0; font-variant-numeric: tabular-nums; }
.quoteStrong { font-weight: 600; }

:focus-visible { outline: 2px solid var(--arc-accent); outline-offset: 2px; }
`;
