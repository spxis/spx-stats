/** Run before `next build` (package.json). On a Mac a build with no SPX_REST_URL would read production for every page, so it stops. */
const darwin = process.platform === "darwin";
const rest = (process.env.SPX_REST_URL ?? "").trim();
const allowed = process.env.SPX_ALLOW_PROD_BUILD === "1";

if (darwin && !rest && !allowed) {
  console.error(
    [
      "pnpm build here would read production (Supabase egress is billed). Point it at the read-only DS1 preview instead:",
      "  SPX_AUTH_CONFIGURED=1 SPX_REST_URL=http://127.0.0.1:7750/ pnpm build",
      "(bash scripts/mac/ds1-preview.sh --status shows whether it is up). For the rare build that must read production: SPX_ALLOW_PROD_BUILD=1.",
    ].join("\n"),
  );
  process.exit(1);
}
