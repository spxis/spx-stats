import assert from "node:assert/strict";
import { test } from "node:test";
import { isAdmin } from "../src/lib/auth/admin.ts";
import { createAuth } from "../src/lib/auth/config.ts";
import { authConfigured } from "../src/lib/auth/enabled.ts";
import { DEV_ADMIN, devLogin, devPageAllowed, loopbackRequest, previewAdminEmail, previewMode, previewSignInEnabled, previewUser } from "../src/lib/auth/preview.ts";

/** The preview-only sign-in ("Sign in (this Mac)", lib/auth/preview.ts). Run in web/: pnpm test:auth (it needs --conditions=react-server for config.ts). */
const hdr = (h: Record<string, string>) => ({ get: (n: string) => h[n] ?? null });
const preview = { NODE_ENV: "production", SPX_PREVIEW: "1", AUTH_SECRET: "test-fixture-approval-session-a7ba0230" };
const google = { AUTH_GOOGLE_ID: "a", AUTH_GOOGLE_SECRET: "b", AUTH_SECRET: "test-fixture-google-session-670adb8" };
const PREVIEW_ORIGIN = "http://localhost:7731";
const ids = async (env: Record<string, string | undefined>) => {
  const auth = createAuth(env);
  if (!auth) return [];
  const host = env.VERCEL ? "https://spxn.com" : PREVIEW_ORIGIN;
  const response = await auth.handler(new Request(`${host}/api/auth/providers`, { headers: { host: new URL(host).host } }));
  assert.equal(response.status, 200);
  return Object.keys(await response.json());
};

test("the preview provider is absent unless SPX_PREVIEW=1 (production, Vercel, a shell with a stray secret)", async () => {
  assert.deepEqual(await ids({}), []);
  assert.deepEqual(await ids(google), ["google"]);
  assert.deepEqual(await ids({ AUTH_SECRET: "s" }), []);
  assert.deepEqual(await ids({ ...google, SPX_PREVIEW: "0" }), ["google"]);
  assert.deepEqual(await ids({ ...google, SPX_PREVIEW: "true" }), ["google"]);
  assert.deepEqual(await ids({ ...google, SPX_PREVIEW: "" }), ["google"]);
  assert.equal(previewMode({}), false);
  assert.equal(previewSignInEnabled({ AUTH_SECRET: "s" }), false);
});

test("the preview provider exists only with SPX_PREVIEW=1, a signing secret and no VERCEL", async () => {
  assert.deepEqual(await ids(preview), ["preview"]);
  assert.deepEqual(await ids({ ...preview, ...google }), ["google", "preview"]);
  assert.deepEqual(await ids({ SPX_PREVIEW: "1" }), [], "no signing secret, no session");
  assert.deepEqual(await ids({ ...preview, VERCEL: "1" }), [], "never on Vercel, whatever else is set");
  assert.equal(authConfigured({ SPX_PREVIEW: "1" }), true);
  assert.equal(authConfigured({ SPX_PREVIEW: "1", VERCEL: "1" }), false);
  assert.equal(authConfigured({ SPX_PREVIEW: "0" }), false);
});

test("a request counts as this Mac only when it names a loopback host and no forwarding header says otherwise", () => {
  for (const host of ["localhost:7700", "127.0.0.1:7702", "localhost", "[::1]:7700", "LOCALHOST:7700"]) assert.equal(loopbackRequest(hdr({ host })), true, host);
  for (const host of ["spxn.com", "192.0.2.5:7700", "localhost.evil.example", "evil.example:7700", "127.0.0.1.evil.example", "localhost@evil.example", ""]) {
    assert.equal(loopbackRequest(hdr({ host })), false, host);
  }
  assert.equal(loopbackRequest(hdr({})), false);
  assert.equal(loopbackRequest(hdr({ host: "localhost:7700", "x-forwarded-host": "spxn.com" })), false);
  assert.equal(loopbackRequest(hdr({ host: "localhost:7700", "x-forwarded-for": "203.0.113.9" })), false);
  assert.equal(loopbackRequest(hdr({ host: "localhost:7700", "x-forwarded-for": "127.0.0.1" })), true);
});

test("the preview endpoint issues a readable, verified session only on a same-origin loopback request", async () => {
  const auth = createAuth(preview)!;
  const post = (host: string, headers: Record<string, string> = {}) => auth.handler(new Request(`${PREVIEW_ORIGIN}/api/auth/sign-in/preview`, {
    method: "POST", headers: { host, origin: PREVIEW_ORIGIN, ...headers },
  }));
  const host = new URL(PREVIEW_ORIGIN).host;
  const response = await post(host);
  assert.equal(response.status, 200);
  const setCookies = response.headers.getSetCookie();
  assert.equal(setCookies.length, 2);
  assert.ok(setCookies.some((c) => /^better-auth\.session_token=.*Max-Age=604800.*HttpOnly/.test(c)));
  assert.ok(setCookies.some((c) => /^better-auth\.session_data=.*Max-Age=604800.*HttpOnly/.test(c)));
  const cookie = setCookies.map((c) => c.split(";", 1)[0]).join("; ");
  const session = await createAuth(preview)!.api.getSession({ headers: new Headers({ host, cookie }) });
  assert.equal(session?.user.email, "john@spxis.com");
  assert.equal(session?.user.emailVerified, true);
  assert.equal(session?.user.invited, true);
  assert.equal(session?.session.preview, true);
  assert.equal(await auth.api.getSession({ headers: new Headers({ host }) }), null);
  for (const rejected of [await post("spxn.com"), await post(host, { "x-forwarded-host": "spxn.com" }), await post(host, { origin: "http://localhost:7730" })]) {
    assert.ok([403, 404].includes(rejected.status));
    assert.equal(rejected.headers.getSetCookie().length, 0);
  }
  const publicAuth = createAuth({ ...google, VERCEL: "1" })!;
  const unavailable = await publicAuth.handler(new Request("https://spxn.com/api/auth/sign-in/preview", { method: "POST" }));
  assert.equal(unavailable.status, 404);
});

test("which address the preview signs in as, and that it counts as an admin only in the preview", () => {
  assert.equal(previewAdminEmail({}), "john@spxis.com");
  assert.equal(previewAdminEmail({ ADMIN_EMAILS: "First@Example.com, second@example.com" }), "first@example.com");
  assert.equal(previewAdminEmail({ ADMIN_EMAILS: "first@example.com", SPX_PREVIEW_ADMIN: "Me@Example.com" }), "me@example.com");
  assert.equal(isAdmin("john@spxis.com", true, preview), true);
  assert.equal(isAdmin("someone@example.com", true, { ...preview, ADMIN_EMAILS: "someone@example.com" }), true, "the first listed address is the preview admin");
  assert.equal(isAdmin("john@spxis.com", true, { AUTH_SECRET: "s" }), false, "outside the preview nobody is an admin without the list");
  assert.equal(isAdmin("john@spxis.com", true, { ...preview, VERCEL: "1" }), false);
});

test("the dev sign-in needs next dev, SPXN_DEV_LOGIN=1 and no VERCEL; a production build has neither the provider nor the /dev page", async () => {
  const dev = { NODE_ENV: "development", SPXN_DEV_LOGIN: "1" };
  assert.equal(devLogin(dev), true);
  for (const env of [{}, { SPXN_DEV_LOGIN: "1" }, { NODE_ENV: "development" }, { NODE_ENV: "production", SPXN_DEV_LOGIN: "1" }, { NODE_ENV: "test", SPXN_DEV_LOGIN: "1" }, { ...dev, SPXN_DEV_LOGIN: "true" }, { ...dev, VERCEL: "1" }]) {
    assert.equal(devLogin(env), false, JSON.stringify(env));
    assert.deepEqual(await ids(env), []);
    assert.equal(authConfigured(env), false);
    assert.equal(devPageAllowed(env, hdr({ host: "localhost:7702" })), false);
  }
  assert.deepEqual(await ids(dev), ["preview"], "no signing secret is needed");
  assert.equal(authConfigured(dev), true);
  assert.equal(previewAdminEmail(dev), DEV_ADMIN);
  assert.equal(isAdmin(DEV_ADMIN, true, dev), true);
  assert.equal(isAdmin(DEV_ADMIN, true, { NODE_ENV: "production", SPXN_DEV_LOGIN: "1", ADMIN_EMAILS: "a@example.com" }), false);
  assert.equal(devPageAllowed(dev, hdr({ host: "localhost:7702" })), true);
  assert.equal(devPageAllowed(dev, hdr({ host: "spxn.com" })), false);
  assert.equal(devPageAllowed(dev, hdr({ host: "localhost:7702", "x-forwarded-host": "spxn.com" })), false);
  assert.equal(previewUser(dev, hdr({ host: "192.0.2.5:7702" })), null);
});
