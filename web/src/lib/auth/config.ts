import "server-only";
import { betterAuth } from "better-auth/minimal";
import { APIError, createAuthEndpoint, createAuthMiddleware } from "better-auth/api";
import { setSessionCookie } from "better-auth/cookies";
import { nextCookies } from "better-auth/next-js";
import { AUTH_CLIENT_SECRET, AUTH_ID, authConfigured, authSecret, firstEnv, secureAuthCookies } from "./enabled.ts";
import { HINT_SECONDS } from "./hint.ts";
import { sameOrigin } from "./origin.ts";
import { previewSignInEnabled, previewUser } from "./preview.ts";
import { isInvited, recordSignIn } from "../invite/store.ts";
import { isEnvAdmin, siteClosed } from "../invite/rules.ts";

type Env = Record<string, string | undefined>;

type SignInServices = { isInvited: typeof isInvited; recordSignIn: typeof recordSignIn };

/** Google proof is checked before Better Auth creates the session or sends its cookies. */
export async function admitGoogleSignIn(
  user: { email?: string; emailVerified?: boolean },
  env: Env,
  services: SignInServices = { isInvited, recordSignIn },
): Promise<boolean> {
  if (!user.email) return false;
  if (!siteClosed(env)) return true;
  if (user.emailVerified !== true) return false;
  if (!isEnvAdmin(user.email, env) && (await services.isInvited(user.email, { fresh: true })) !== true) return false;
  await services.recordSignIn(user.email);
  return true;
}

/** Deployment checks use the provider list even while the rest of the site is invite only. */
function providerList(env: Env, google: boolean) {
  return {
    id: "spxn-providers",
    endpoints: {
      providers: createAuthEndpoint("/providers", { method: "GET", requireHeaders: true }, (ctx) => {
        const base = ctx.context.baseURL;
        ctx.setHeader("cache-control", "no-store");
        return ctx.json({
          ...(google && { google: { id: "google", name: "Google", type: "oauth", signinUrl: `${base}/sign-in/social`, callbackUrl: `${base}/callback/google` } }),
          ...(previewUser(env, ctx.headers) && { preview: { id: "preview", name: "This Mac", type: "credentials", signinUrl: `${base}/sign-in/preview` } }),
        });
      }),
    },
  };
}

function previewSignIn(env: Env) {
  return {
    id: "spxn-preview",
    endpoints: {
      signInPreview: createAuthEndpoint("/sign-in/preview", { method: "POST", requireHeaders: true }, async (ctx) => {
        const preview = previewUser(env, ctx.headers);
        if (!preview) throw new APIError("NOT_FOUND");
        if (!sameOrigin(ctx.headers)) throw new APIError("FORBIDDEN");
        const now = new Date();
        const session = await ctx.context.internalAdapter.createSession(preview.id, false, { preview: true }, true);
        if (!session) throw new APIError("INTERNAL_SERVER_ERROR");
        const user = { ...preview, emailVerified: true, createdAt: now, updatedAt: now, invited: true };
        await setSessionCookie(ctx, { session, user });
        return ctx.json({ ok: true });
      }),
    },
  };
}

export function createAuth(env: Env, services?: SignInServices) {
  const clientId = firstEnv(env, AUTH_ID);
  const clientSecret = firstEnv(env, AUTH_CLIENT_SECRET);
  const google = Boolean(clientId && clientSecret);
  const preview = previewSignInEnabled(env);
  const secret = authSecret(env);
  if (!secret || (!google && !preview)) return null;
  const closed = siteClosed(env);
  const secure = secureAuthCookies(env);

  return betterAuth({
    secret,
    baseURL: {
      allowedHosts: ["spxn.com", "stats.spxn.com", ...(secure ? [] : ["localhost:*", "127.0.0.1:*", "[::1]:*"])],
      fallback: "https://spxn.com",
      protocol: secure ? "https" : "auto",
    },
    advanced: { useSecureCookies: secure },
    socialProviders: clientId && clientSecret ? {
      google: {
        clientId,
        clientSecret,
        prompt: "select_account",
        disableIdTokenSignIn: true,
        mapProfileToUser: (profile) => ({ emailVerified: profile.email_verified === true, invited: closed }),
      },
    } : {},
    user: {
      additionalFields: { invited: { type: "boolean", required: false } },
      async validateUserInfo({ user, source }) {
        if (source.oauth?.providerId !== "google" || !await admitGoogleSignIn(user, env, services)) return { error: "denied" };
      },
    },
    session: {
      expiresIn: HINT_SECONDS,
      cookieCache: { enabled: true, strategy: "jwe", maxAge: HINT_SECONDS, refreshCache: true },
      additionalFields: { preview: { type: "boolean", required: false, input: false } },
    },
    account: { storeStateStrategy: "cookie", storeAccountCookie: false, accountLinking: { enabled: false } },
    hooks: {
      before: createAuthMiddleware(async (ctx) => {
        if (ctx.path !== "/sign-in/social") return;
        const origin = new URL(ctx.context.baseURL).origin;
        const { callbackURL, errorCallbackURL, newUserCallbackURL } = ctx.body;
        if ([callbackURL, errorCallbackURL, newUserCallbackURL].some((url) => url && URL.parse(url, origin)?.origin !== origin)) {
          throw new APIError("FORBIDDEN");
        }
      }),
    },
    onAPIError: { errorURL: closed ? "/invite-only" : "/login" },
    telemetry: { enabled: false },
    plugins: [providerList(env, google), ...(preview ? [previewSignIn(env)] : []), nextCookies()],
  });
}

export const auth = createAuth(process.env);

/** Static pages use the build flag, while auth routes need the actual runtime settings. */
export function authEnabled(): boolean {
  return authConfigured(process.env);
}

export function googleConfigured(): boolean {
  return Boolean(firstEnv(process.env, AUTH_ID) && firstEnv(process.env, AUTH_CLIENT_SECRET));
}
