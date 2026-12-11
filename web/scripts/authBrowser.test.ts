import assert from "node:assert/strict";
import { test } from "node:test";
import { chromium } from "playwright-core";

/** Run against next dev with SPXN_DEV_LOGIN=1 and fixture Google settings. The browser never visits Google. */
test("Google kickoff, preview sign-in and sign-out through the site's controls", async (t) => {
  const base = process.env.PAGES_URL;
  if (!base) return t.skip("set PAGES_URL to the local dev site with preview sign-in");
  const url = new URL(base);
  assert.ok(url.protocol === "http:" && ["localhost", "127.0.0.1", "[::1]"].includes(url.hostname) && url.port, "use a loopback URL with an explicit port");

  let browser;
  try {
    browser = await chromium.launch();
  } catch (error) {
    return t.skip(`Chromium unavailable: ${(error as Error).message.split("\n")[0]}`);
  }
  try {
    const page = await browser.newPage();
    await page.route("https://accounts.google.com/**", (route) => route.abort());
    await page.route("**/api/auth/sign-in/social", (route) => route.fulfill({ json: { redirect: true, url: `${url.origin}/admin/dev` } }));

    await page.goto(`${url.origin}/`);
    await page.locator(".signin-link").click();
    const started = page.waitForRequest((request) => request.url().endsWith("/api/auth/sign-in/social") && request.method() === "POST");
    await page.getByRole("button", { name: "Continue with Google" }).click();
    assert.deepEqual((await started).postDataJSON(), { provider: "google", callbackURL: "/" });
    await page.waitForURL(`${url.origin}/admin/dev`);

    await page.goto(`${url.origin}/login?next=/admin/dev`);
    await page.getByRole("button", { name: "Sign in (this Mac)" }).click();
    await page.waitForURL(`${url.origin}/admin/dev`);
    await page.getByText("Signed in as dev-admin@example.invalid", { exact: false }).waitFor();
    await page.locator(".usermenu-btn").waitFor();
    await page.locator(".usermenu-btn").click();
    await page.getByRole("menuitem", { name: "Sign out" }).click();
    await page.waitForURL(`${url.origin}/`);
    await page.locator(".signin-link").waitFor();
    const who = await page.request.get(`${url.origin}/api/me`);
    assert.equal((await who.json()).user, null);
    const admin = await page.request.get(`${url.origin}/admin`);
    assert.equal(admin.status(), 404);
  } finally {
    await browser.close();
  }
});
