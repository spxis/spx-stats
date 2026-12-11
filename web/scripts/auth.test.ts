import assert from "node:assert/strict";
import { test } from "node:test";
import { readFileSync } from "node:fs";
import { signJWT } from "better-auth/crypto";
import { NextRequest } from "next/server.js";
import { createAuth } from "../src/lib/auth/config.ts";
import { sessionOfRequest } from "../src/lib/invite/session.ts";
import { adminEmails, isAdmin } from "../src/lib/auth/admin.ts";
import { authConfigured } from "../src/lib/auth/enabled.ts";
import { sameOrigin } from "../src/lib/auth/origin.ts";
import { safeDestination } from "../src/lib/auth/redirect.ts";

/** Run in web/: pnpm test:auth */
const env = { ADMIN_EMAILS: "John@Spxis.com, other@example.com", ADMIN_GOOGLE_ALLOWED_EMAILS: "third@example.com" };

test("the admin list reads both variable names, trimmed and lower-cased", () => {
  assert.deepEqual(adminEmails(env), ["john@spxis.com", "other@example.com", "third@example.com"]);
  assert.deepEqual(adminEmails({}), []);
});

test("admin needs a listed address and a verified Google email", () => {
  assert.equal(isAdmin("JOHN@spxis.com", true, env), true);
  assert.equal(isAdmin("john@spxis.com", false, env), false);
  assert.equal(isAdmin("john@spxis.com", undefined, env), false);
  assert.equal(isAdmin("stranger@example.com", true, env), false);
  assert.equal(isAdmin(null, true, env), false);
  assert.equal(isAdmin("john@spxis.com", true, {}), false);
});

test("only same-site paths survive as a sign-in destination", () => {
  assert.equal(safeDestination("/admin/tickets?status=done"), "/admin/tickets?status=done");
  for (const bad of [null, "", "https://evil.test", "//evil.test", "/\\evil.test", "javascript:alert(1)", "evil", "/a\nb", "/" + "a".repeat(600)]) {
    assert.equal(safeDestination(bad), "/", String(bad));
  }
});

test("a POST is same-origin only when Origin names the host it was sent to", () => {
  const headers = (h: Record<string, string>) => ({ get: (n: string) => h[n] ?? null });
  assert.equal(sameOrigin(headers({ origin: "https://spxn.com", host: "spxn.com" })), true);
  assert.equal(sameOrigin(headers({ origin: "https://spxn.com", host: "internal", "x-forwarded-host": "spxn.com" })), true);
  assert.equal(sameOrigin(headers({ origin: "https://evil.test", host: "spxn.com" })), false);
  assert.equal(sameOrigin(headers({ host: "spxn.com" })), false);
  assert.equal(sameOrigin(headers({ origin: "null", host: "spxn.com" })), false);
});

test("sign-in is on when the three variables are set, or when a prebuilt build says so", () => {
  const all = { AUTH_GOOGLE_ID: "a", AUTH_GOOGLE_SECRET: "b", AUTH_SECRET: "c" };
  assert.equal(authConfigured(all), true);
  assert.equal(authConfigured({ GOOGLE_CLIENT_ID: "a", GOOGLE_CLIENT_SECRET: "b", NEXTAUTH_SECRET: "c" }), true);
  assert.equal(authConfigured({}), false);
  assert.equal(authConfigured({ ...all, AUTH_SECRET: "  " }), false);
  // `vercel pull` brings secrets down empty, so the prebuilt build cannot see them: the script's flag stands in for them
  assert.equal(authConfigured({ AUTH_GOOGLE_ID: "", AUTH_GOOGLE_SECRET: "", AUTH_SECRET: "", SPX_AUTH_CONFIGURED: "1" }), true);
  assert.equal(authConfigured({ SPX_AUTH_CONFIGURED: "0" }), false);
});

test("a signed-out visit without the hint cookie never fetches /api/me", () => {
  const src = readFileSync(new URL("../src/components/auth/Account.tsx", import.meta.url), "utf8");
  assert.match(src, /const hinted = useSyncExternalStore\(noSubscribe, hasHint, \(\) => false\);/);
  assert.match(src, /const ask = enabled && initial === undefined && hinted;/);
  assert.match(src, /enabled: ask,/);
  assert.doesNotMatch(src, /wasProbed/);
  assert.match(src, /fetch\("\/api\/me"/);
});

const oauthEnv = {
  NODE_ENV: "production", VERCEL: "1", SITE_ACCESS: "invite", ADMIN_EMAILS: "boss@example.com",
  AUTH_GOOGLE_ID: "fixture-client-id", AUTH_GOOGLE_SECRET: "fixture-client-value",
  AUTH_SECRET: "fixture-session-signing-9b1ca8d695",
};
const cookieHeader = (response: Response) => response.headers.getSetCookie().map((c) => c.split(";", 1)[0]).join("; ");

async function startGoogle(auth: NonNullable<ReturnType<typeof createAuth>>, origin: string, extra = {}) {
  return auth.handler(new Request(`${origin}/api/auth/sign-in/social`, {
    method: "POST",
    headers: { host: new URL(origin).host, origin, "content-type": "application/json" },
    body: JSON.stringify({ provider: "google", callbackURL: "/me/profile", ...extra }),
  }));
}

test("the live guard sees Google, and Google starts with state, PKCE and the registered callback", async () => {
  const auth = createAuth(oauthEnv)!;
  const list = await auth.handler(new Request("https://spxn.com/api/auth/providers"));
  assert.equal(list.status, 200);
  assert.deepEqual(Object.keys(await list.json()), ["google"]);
  assert.equal(list.headers.get("cache-control"), "no-store");
  assert.equal(createAuth({ SPX_AUTH_CONFIGURED: "1" }), null, "the build flag alone cannot enable auth routes");
  const preview = createAuth({ ...oauthEnv, VERCEL: undefined, SPX_PREVIEW: "1" })!;
  for (const [service, origin] of [[auth, "https://spxn.com"], [auth, "https://stats.spxn.com"], [preview, "http://localhost:7700"]] as const) {
    const response = await startGoogle(service, origin);
    assert.equal(response.status, 200);
    const json = await response.json();
    const url = new URL(json.url);
    assert.equal(json.redirect, true);
    assert.equal(url.origin, "https://accounts.google.com");
    assert.equal(url.searchParams.get("redirect_uri"), `${origin}/api/auth/callback/google`);
    assert.equal(url.searchParams.get("prompt"), "select_account");
    assert.ok(url.searchParams.get("state"));
    assert.ok(url.searchParams.get("code_challenge"));
    assert.equal(url.searchParams.get("code_challenge_method"), "S256");
  }
  for (const redirect of [{ callbackURL: "https://elsewhere.example/" }, { errorCallbackURL: "https://stats.spxn.com/" }]) {
    const offsite = await startGoogle(auth, "https://spxn.com", redirect);
    assert.equal(offsite.status, 403);
    assert.equal(offsite.headers.getSetCookie().length, 0);
  }
});

test("a mocked Google callback only issues a session after the verified address passes the fresh invite check", async (t) => {
  const origin = "https://spxn.com";
  const cases = [
    { email: "boss@example.com", verified: true, listed: null, allowed: true, inviteRead: false, closed: true },
    { email: "boss@example.com", verified: false, listed: true, allowed: false, inviteRead: false, closed: true },
    { email: "friend@example.com", verified: true, listed: true, allowed: true, inviteRead: true, closed: true },
    { email: "friend@example.com", verified: true, listed: false, allowed: false, inviteRead: true, closed: true },
    { email: "friend@example.com", verified: true, listed: null, allowed: false, inviteRead: true, closed: true },
    { email: "reader@example.com", verified: false, listed: null, allowed: true, inviteRead: false, closed: false },
  ];
  let googleProfile = { email: "", email_verified: false };
  const mockFetch = t.mock.method(globalThis, "fetch", async (input: string | URL | Request, init?: RequestInit) => {
    const url = input instanceof Request ? input.url : String(input);
    assert.equal(url, "https://oauth2.googleapis.com/token");
    const form = new URLSearchParams(String(init?.body));
    assert.equal(form.get("redirect_uri"), `${origin}/api/auth/callback/google`);
    assert.ok(form.get("code_verifier"));
    const id_token = await signJWT({ sub: "fixture-google-user", name: "Example Reader", ...googleProfile }, "mock-provider-signing-fixture");
    return Response.json({ access_token: "fixture-access-value", token_type: "Bearer", expires_in: 3600, id_token });
  });

  for (const { email, verified, listed, allowed, inviteRead, closed } of cases) {
    googleProfile = { email, email_verified: verified };
    const env = { ...oauthEnv, SITE_ACCESS: closed ? "invite" : "open" };
    const reads: string[] = [];
    const recorded: string[] = [];
    const services = {
      async isInvited(address: string, options?: { fresh?: boolean }) {
        assert.equal(options?.fresh, true);
        reads.push(address);
        return listed;
      },
      async recordSignIn(address: string) { recorded.push(address); },
    };
    const start = await startGoogle(createAuth(env)!, origin);
    assert.equal(start.status, 200);
    const state = new URL((await start.json()).url).searchParams.get("state");
    assert.ok(state);
    const callbackUrl = `${origin}/api/auth/callback/google?${new URLSearchParams({ state, code: "fixture-code" })}`;
    const callback = await createAuth(env, services)!.handler(new Request(callbackUrl, { headers: { cookie: cookieHeader(start) } }));
    assert.equal(callback.status, 302);
    assert.deepEqual(reads, inviteRead ? [email] : []);
    assert.deepEqual(recorded, allowed && closed ? [email] : []);
    const location = new URL(callback.headers.get("location")!, origin);
    const cookies = cookieHeader(callback);
    if (!allowed) {
      assert.equal(location.pathname, "/invite-only");
      assert.equal(location.searchParams.get("error"), "denied");
      assert.doesNotMatch(cookies, /better-auth\.session_(?:data|token)=/);
      continue;
    }
    assert.equal(location.pathname, "/me/profile");
    assert.doesNotMatch(cookies, /better-auth\.account_data=/);
    assert.match(cookies, /__Secure-better-auth\.session_data=/);
    assert.match(cookies, /__Secure-better-auth\.session_token=/);
    const request = new NextRequest(`${origin}/me/profile`, { headers: { cookie: cookies } });
    assert.deepEqual(await sessionOfRequest(request, env), { email, emailVerified: verified, invitedClaim: closed });
    const session = await createAuth(env)!.api.getSession({ headers: request.headers });
    assert.equal(session?.user.email, email);
    assert.equal(isAdmin(session?.user.email, session?.user.emailVerified, env), email === "boss@example.com" && verified);
  }
  assert.equal(mockFetch.mock.callCount(), cases.length);
});


test("the public header loads the Better Auth client only after a sign-out click", () => {
  const src = readFileSync(new URL("../src/components/auth/UserMenu.tsx", import.meta.url), "utf8");
  assert.match(src, /onClick=\{\(\) => void import\("@\/lib\/auth\/client"\)/);
  assert.doesNotMatch(src, /from "[^"\n]*(?:better-auth|auth\/client)[^"\n]*"/);
});
