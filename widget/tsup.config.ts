import { defineConfig } from "tsup";

export default defineConfig({
  entry: ["src/index.ts"],
  format: ["esm", "cjs"],
  dts: true,
  clean: true,
  // React is a peer; never bundle it.
  external: ["react", "react-dom"],
  // Preserve the client-component boundary for Next.js App Router consumers.
  banner: { js: '"use client";' },
});
