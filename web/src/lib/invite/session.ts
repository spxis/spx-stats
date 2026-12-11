import { getCookieCache, parseCookies } from "better-auth/cookies";
import { constantTimeEqual, makeSignature } from "better-auth/crypto";
import type { NextRequest } from "next/server";
import { authSecret, secureAuthCookies } from "../auth/enabled.ts";
import { SECURE_COOKIE_PREFIX, SESSION_TOKEN_COOKIE } from "../auth/hint.ts";
import { loopbackRequest, previewSignInEnabled } from "../auth/preview.ts";
import type { GateSession } from "./rules.ts";

/** Reads a Better Auth session from its encrypted cookie cache, without calling the auth route or a database. */
export async function sessionOfRequest(request: NextRequest, env: Record<string, string | undefined>): Promise<GateSession | null> {
  const secret = authSecret(env);
  const cookies = request.headers.get("cookie");
  if (!secret || !cookies) return null;
  const isSecure = secureAuthCookies(env);
  const tokenName = isSecure ? `${SECURE_COOKIE_PREFIX}${SESSION_TOKEN_COOKIE}` : SESSION_TOKEN_COOKIE;
  const signedToken = parseCookies(cookies).get(tokenName);
  if (!signedToken) return null;
  const cache = await getCookieCache(request, { secret, strategy: "jwe", isSecure });
  if (!cache?.user.email) return null;
  const { token } = cache.session;
  if (typeof token !== "string" || !constantTimeEqual(signedToken, `${token}.${await makeSignature(token, secret)}`)) return null;
  if (cache.session.preview === true && !(previewSignInEnabled(env) && loopbackRequest(request.headers))) return null;
  return { email: cache.user.email, emailVerified: cache.user.emailVerified === true, invitedClaim: cache.user.invited === true };
}
