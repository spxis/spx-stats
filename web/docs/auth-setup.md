# Sign-in setup (Google)

SPXN uses Better Auth with seven-day encrypted cookie sessions. Sign-in needs the three Google and session
settings below. The build can show the sign-in control using `SPX_AUTH_CONFIGURED=1` when deployment secrets
are unavailable during prerendering. The auth routes still need the runtime settings, which belong in
the project’s deployment environment.

| Name | Needed | What |
|---|---|---|
| `AUTH_GOOGLE_ID` | yes | Google OAuth client ID (fallback `GOOGLE_CLIENT_ID`) |
| `AUTH_GOOGLE_SECRET` | yes | Google OAuth client secret (fallback `GOOGLE_CLIENT_SECRET`) |
| `AUTH_SECRET` | yes | Random signing and encryption secret, at least 32 characters (fallback `NEXTAUTH_SECRET`) |
| `ADMIN_EMAILS` | for admins | Comma-separated verified Google addresses (also reads `ADMIN_GOOGLE_ALLOWED_EMAILS`) |
| `SUMILABU_BOARD_URL`, `SUMILABU_BOARD_TOKEN` | for the ticket pages | Same settings as `pnpm task`. Read on the server only |
| `SITE_ACCESS` | optional | `invite` or `open`. Defaults to invite-only on Vercel and open locally |
| `TURSO_DATABASE_URL`, `TURSO_AUTH_TOKEN`, `TURSO_RUNLOG_TOKEN` | for the invite list and sign-in log | The existing invite-list store. Better Auth sessions live in cookies |

The existing Google client settings and signing secret can be reused. Anyone signed in before the migration
will need to sign in again once. The browser holds `better-auth.session_token` and `better-auth.session_data`
(with a `__Secure-` prefix on HTTPS and numbered chunks for large session data). `better-auth.oauth_state`
lasts only during the Google handshake and uses the same HTTPS prefix. The `spxn-in` cookie tells kept pages to
ask `/api/me` whether the browser is signed in.

## Authorized redirect URIs

```text
https://spxn.com/api/auth/callback/google
https://stats.spxn.com/api/auth/callback/google
http://localhost:7700/api/auth/callback/google
```

If the OAuth client needs authorized JavaScript origins, use `https://spxn.com`, `https://stats.spxn.com`,
and `http://localhost:7700`.

The always-on DS1 preview uses the registered loopback port. For Google sign-in there and for local preview
and dev sign-in on other ports, see [Previewing with DS1 data and signing in locally](../../docs/local-preview.md).
