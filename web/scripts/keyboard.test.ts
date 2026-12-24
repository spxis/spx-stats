import assert from "node:assert/strict";
import { test } from "node:test";
import type { Browser, Page } from "playwright-core";

/**
 * Run in web/: pnpm test:keyboard
 * Menus and map dialogs by keyboard and pointer. Needs a running site at SPX_BASE_URL (default http://localhost:7701) with data, and
 * Chromium for playwright-core; skipped, with the reason, when either is missing. The account menu also needs the dev sign-in
 * (docs/local-preview.md: SPXN_DEV_LOGIN=1) and is skipped without it.
 */

const BASE = (process.env.SPX_BASE_URL ?? "http://localhost:7701").replace(/\/$/, "");

async function open(): Promise<Browser | string> {
  try {
    await fetch(BASE, { signal: AbortSignal.timeout(120_000) });
    const { chromium } = await import("playwright-core");
    return await chromium.launch();
  } catch (e) {
    return `no site at ${BASE} or no browser: ${(e as Error).message.split("\n")[0]}`;
  }
}

/** Goes to the page and waits until React has taken over the control, so a key press is not lost. */
async function visit(page: Page, path: string, control: string) {
  await page.goto(BASE + path, { waitUntil: "load", timeout: 180_000 });
  await page.waitForFunction(
    (s) => { const el = document.querySelector(s); return !!el && Object.keys(el).some((k) => k.startsWith("__react")); },
    control,
    { timeout: 120_000 },
  );
}

const focused = (page: Page, selector: string) => page.evaluate((s) => !!document.activeElement?.matches(s), selector);
const count = (page: Page, selector: string) => page.locator(selector).count();

/** Presses Tab until the focus is no longer inside `root` (at most `limit` times). */
async function tabOut(page: Page, root: string, limit = 60) {
  for (let i = 0; i < limit; i++) {
    await page.keyboard.press("Tab");
    if (!(await page.evaluate((s) => !!document.activeElement?.closest(s), root))) return;
  }
  assert.fail(`still inside ${root} after ${limit} Tabs`);
}

const DIALOGS: [name: string, path: string, opener: string | null][] = [
  ["CityMap", "/city/toronto", ".citymap .mapbtn"],
  ["TeamsMap", "/nhl/2024-25", ".teamsmap .mapbtn"],
  ["TeamMap", "/nhl/team/toronto-maple-leafs", "button.mapbtn"],
  ["SeasonMap", "/nhl/2024/team/toronto-maple-leafs?map=open", null],
  ["CountryMapDialog", "/players", ".cmapthumb > button"],
  ["TournamentMap", "/worldcup/2022", ".wcmapbtn"],
  ["BirthMap", "/mlb/player/anthony-volpe-307", ".pmap .mapbtn"],
  ["PlayerCompareDialog", "/mlb/player/anthony-volpe-307", ".pcmpbtn"],
];

test("menus, pickers and dialogs by keyboard and pointer", async (t) => {
  const browser = await open();
  if (typeof browser === "string") return t.skip(browser);
  t.after(() => browser.close());
  const page = await browser.newPage({ viewport: { width: 1280, height: 900 } });
  page.setDefaultTimeout(60_000);

  await t.test("CompareMenu: a named dialog, Escape returns, Tab out closes, a press inside keeps it", async () => {
    await visit(page, "/nhl/team/toronto-maple-leafs", ".cmpbtn");
    const btn = page.locator(".cmpbtn");
    assert.equal(await btn.getAttribute("aria-haspopup"), "dialog");
    await btn.focus();
    await page.keyboard.press("Enter");
    await page.waitForSelector(".cmppop li a");
    await page.waitForFunction(() => document.activeElement?.matches(".cmppop input"));
    const panel = page.getByRole("dialog", { name: /Toronto Maple Leafs/ });
    assert.equal(await panel.count(), 1);
    assert.equal(await btn.getAttribute("aria-controls"), await panel.getAttribute("id"));
    await page.locator(".cmpwith").click();
    assert.equal(await count(page, ".cmppop"), 1, "a press on the panel's own text keeps it open");
    await btn.click();
    await page.locator(".cmppop").waitFor({ state: "detached" });
    await btn.focus();
    await page.keyboard.press("Enter");
    await page.waitForFunction(() => document.activeElement?.matches(".cmppop input"));
    await page.keyboard.press("Escape");
    assert.ok(await focused(page, ".cmpbtn"));
    await page.keyboard.press("Enter");
    await page.waitForFunction(() => document.activeElement?.matches(".cmppop input"));
    await tabOut(page, ".cmpctl", 80);
    assert.equal(await count(page, ".cmppop"), 0);
  });

  await t.test("H2hPicker: the buttons say they open a dialog, and there is one", async () => {
    await visit(page, "/nhl/head-to-head/montreal-canadiens-vs-toronto-maple-leafs", ".h2hpick .pickbtn");
    const btn = page.locator(".h2hpick .pickbtn").first();
    assert.equal(await btn.getAttribute("aria-haspopup"), "dialog");
    await btn.focus();
    await page.keyboard.press("Enter");
    assert.equal(await page.getByRole("dialog").count(), 1);
    await page.waitForFunction(() => document.activeElement?.matches(".pickpop input"));
    await page.keyboard.press("Escape");
    assert.ok(await focused(page, ".h2hpick .pickbtn"));
  });

  await t.test("ThemeToggle: the name starts with the words shown and the state is said once", async () => {
    await visit(page, "/city/toronto", "#theme");
    for (let i = 0; i < 2; i++) {
      const btn = page.locator("#theme");
      const shown = (await btn.textContent())!.trim();
      const name = (await btn.getAttribute("aria-label")) ?? shown;
      assert.ok(name.startsWith(shown), `"${name}" does not start with "${shown}"`);
      assert.equal(await btn.getAttribute("aria-pressed"), null);
      await btn.click();
    }
  });

  for (const [name, path, opener] of DIALOGS) {
    await t.test(`${name}: a drag from inside to the backdrop keeps it open; a press on the backdrop closes it`, async () => {
      if (opener) {
        await visit(page, path, opener);
        await page.locator(opener).first().click();
      } else {
        await page.goto(BASE + path, { waitUntil: "load", timeout: 180_000 });
      }
      await page.waitForSelector("dialog[open]");
      const head = (await page.locator("dialog[open] .dlghead h2").boundingBox())!;
      await page.mouse.move(head.x + 5, head.y + head.height / 2);
      await page.mouse.down();
      await page.mouse.move(3, 3, { steps: 5 });
      await page.mouse.up();
      await page.waitForTimeout(300);
      assert.equal(await count(page, "dialog[open]"), 1, "the drag closed it");
      await page.mouse.click(3, 3);
      await page.waitForFunction(() => !document.querySelector("dialog[open]"));
    });
  }

  await t.test("UserMenu", async (menu) => {
    await page.goto(`${BASE}/login`, { waitUntil: "load", timeout: 180_000 });
    const dev = page.getByRole("button", { name: /this Mac/ });
    if (!(await dev.count())) return menu.skip("no dev sign-in on this site");
    await page.waitForTimeout(1500);
    await dev.click();
    await page.waitForSelector("header .usermenu-btn", { timeout: 120_000 });
    await visit(page, "/city/toronto", ".usermenu-btn");
    const btn = page.locator(".usermenu-btn");
    menu.beforeEach(() => page.keyboard.press("Escape"));

    await menu.test("a named panel, not a menu, that the button controls", async () => {
      await btn.focus();
      await page.keyboard.press("Enter");
      const pop = page.locator(".usermenu-pop");
      await pop.waitFor();
      assert.equal(await count(page, '.usermenu [role="menu"], .usermenu [role="menuitem"]'), 0);
      assert.equal(await btn.getAttribute("aria-haspopup"), null);
      assert.equal(await pop.getAttribute("role"), "group");
      assert.ok(await page.getByRole("group", { name: (await page.locator(".usermenu-name").textContent())!.trim() }).count());
      assert.equal(await btn.getAttribute("aria-controls"), await pop.getAttribute("id"));
      await page.keyboard.press("Escape");
    });
    await menu.test("Escape gives the focus back to the button", async () => {
      await btn.focus();
      await page.keyboard.press("Enter");
      await page.keyboard.press("Tab");
      await page.keyboard.press("Tab");
      await page.keyboard.press("Escape");
      assert.equal(await count(page, ".usermenu-pop"), 0);
      assert.ok(await focused(page, ".usermenu-btn"));
    });
    await menu.test("Tab out closes it, in both directions", async () => {
      await btn.focus();
      await page.keyboard.press("Enter");
      await tabOut(page, ".usermenu");
      assert.equal(await count(page, ".usermenu-pop"), 0);
      await btn.focus();
      await page.keyboard.press("Enter");
      await page.keyboard.press("Shift+Tab");
      assert.equal(await count(page, ".usermenu-pop"), 0);
    });
    await menu.test("a press on its own text keeps it open", async () => {
      await btn.click();
      await page.locator(".usermenu-who").click();
      await page.locator(".usermenu-pop .note").click();
      assert.equal(await count(page, ".usermenu-pop"), 1);
    });
  });
});
