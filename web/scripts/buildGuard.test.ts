import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { test } from "node:test";

/** Run in web/: pnpm test:buildguard. The guard that runs before `next build`: a Mac build must name a local PostgREST or say it means to read production. */
function guard(platform: string, env: Record<string, string>) {
  const clean = { ...process.env, ...env };
  for (const k of ["SPX_REST_URL", "SPX_ALLOW_PROD_BUILD"]) if (!(k in env)) delete clean[k];
  const code = `Object.defineProperty(process, "platform", { value: ${JSON.stringify(platform)} }); await import("./scripts/buildGuard.ts");`;
  return spawnSync(process.execPath, ["--input-type=module", "-e", code], { env: clean, encoding: "utf8" });
}

test("a Mac build with no SPX_REST_URL stops and names the preview", () => {
  const r = guard("darwin", {});
  assert.equal(r.status, 1);
  assert.match(r.stderr, /127\.0\.0\.1:7750/);
});

test("a Mac build with SPX_REST_URL, or with SPX_ALLOW_PROD_BUILD=1, goes on", () => {
  assert.equal(guard("darwin", { SPX_REST_URL: "http://127.0.0.1:7750/" }).status, 0);
  assert.equal(guard("darwin", { SPX_ALLOW_PROD_BUILD: "1" }).status, 0);
});

test("a blank SPX_REST_URL or another value of SPX_ALLOW_PROD_BUILD does not count", () => {
  assert.equal(guard("darwin", { SPX_REST_URL: "  " }).status, 1);
  assert.equal(guard("darwin", { SPX_ALLOW_PROD_BUILD: "yes" }).status, 1);
});

test("Linux (Vercel, the cloud session) is never stopped", () => {
  assert.equal(guard("linux", {}).status, 0);
});
