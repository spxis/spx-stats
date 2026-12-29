import assert from "node:assert/strict";
import { test } from "node:test";
import type { Browser, Page } from "playwright-core";

/**
 * Run in web/: pnpm test:keyboard
 * Menus and map dialogs by keyboard and pointer. Needs a running site at SPX_BASE_URL (default http://localhost:7701) with data, and
 * Chromium for playwright-core; skipped, with the reason, when either is missing. The account menu also needs the dev sign-in
 * (docs/local-preview.md: SPXN_DEV_LOGIN=1) and is skipped without it. ConfirmAction also needs the ticket board's two variables set to
 * made-up values (SUMILABU_BOARD_URL=http://127.0.0.1:9): the form is drawn although the board cannot be read, and nothing is sent.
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

/** A drag from the open dialog's `heading` to the backdrop must leave it open; a press on the backdrop then closes it. */
async function dragThenPress(page: Page, heading = ".dlghead h2") {
  await page.waitForSelector("dialog[open]");
  const head = (await page.locator(`dialog[open] ${heading}`).boundingBox())!;
  await page.mouse.move(head.x + 5, head.y + head.height / 2);
  await page.mouse.down();
  await page.mouse.move(3, 3, { steps: 5 });
  await page.mouse.up();
  await page.waitForTimeout(300);
  assert.equal(await count(page, "dialog[open]"), 1, "the drag closed it");
  await page.mouse.click(3, 3);
  await page.waitForFunction(() => !document.querySelector("dialog[open]"));
}

/** A page as a signed-in admin sees it, without signing in: the browser's own question (/api/me) is answered here. Nothing is sent. */
async function asAdmin(browser: Browser, name: string, locale = "en") {
  const ctx = await browser.newContext({ viewport: { width: 1280, height: 900 } });
  await ctx.addCookies([{ name: "spxn-in", value: "1", url: BASE }, { name: "spxn-locale", value: locale, url: BASE }]);
  const user = { name, email: `${name.toLowerCase().replace(/[^a-z]+/g, ".")}@example.invalid`, image: null, admin: true };
  await ctx.route("**/api/me", (route) => route.fulfill({ json: { user, bar: null } }));
  const page = await ctx.newPage();
  page.setDefaultTimeout(60_000);
  return page;
}

const NAMES = ["Jo", "Alexandria Montgomery-Vanderbilt of the Long Name"];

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

test("the team games list opens at the current month and the picker focuses today without choosing it", async (t) => {
  const browser = await open();
  if (typeof browser === "string") return t.skip(browser);
  t.after(() => browser.close());
  const page = await browser.newPage({ viewport: { width: 1280, height: 900 }, timezoneId: "America/Toronto" });
  const path = "/nhl/2024-25/team/toronto-maple-leafs";
  const picker = ".filters .dp-btn";
  const box = ".filters ~ .tablebox";
  for (const today of ["2025-04-10", "2025-02-15"]) {
    await page.clock.setFixedTime(new Date(`${today}T15:00:00Z`));
    await visit(page, path, picker);
    await page.waitForFunction((s) => (document.querySelector(s)?.scrollTop ?? 0) > 0, box);
    const position = await page.locator(box).evaluate((el, month) => {
      const first = el.querySelector(`tbody tr:has(a[href*="month=${month}"])`);
      const header = el.querySelector("thead th");
      return { page: scrollY, gap: first && header ? first.getBoundingClientRect().top - header.getBoundingClientRect().bottom : null };
    }, today.slice(0, 7));
    assert.equal(position.page, 0, "only the list scrolls");
    assert.ok(position.gap != null && Math.abs(position.gap) <= 2, `the first game of ${today.slice(0, 7)} is just below the header`);
    assert.equal(new URL(page.url()).searchParams.has("month"), false);
  }
  await page.locator(picker).click();
  await page.waitForFunction(() => document.activeElement?.matches('.filters [data-day="2025-02-15"]'));
  assert.equal(await count(page, '.filters [aria-selected="true"]'), 0, "opening does not pick a day");
  await page.keyboard.press("Escape");

  for (const query of ["?day=2024-10-09", "?month=2024-10&day=2024-10-09"]) {
    await visit(page, path + query, picker);
    await page.waitForFunction(() => new URL(location.href).searchParams.get("month") === "2024-10");
    assert.equal(await page.locator(box).evaluate((el) => el.scrollTop), 0);
    await page.locator(picker).click();
    await page.waitForFunction(() => document.activeElement?.matches('.filters [data-day="2024-10-09"]'));
    assert.equal(await count(page, '.filters [aria-selected="true"] [data-day="2024-10-09"]'), 1);
  }
});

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
    await page.keyboard.press("Escape");
    await page.locator(".cmppop").waitFor({ state: "detached", timeout: 5000 });
    assert.ok(await focused(page, ".cmpbtn"));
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
      await dragThenPress(page);
    });
  }

  await t.test("account menu: inside the screen and just under its button, wherever the header puts the button", async () => {
    for (const name of NAMES) {
      // 690 and 700 are where French, unlike English, still has the account controls on their own line.
      for (const [locale, widths] of [["en", [320, 393, 691, 692, 768, 1280]], ["fr", [320, 393, 700, 768]], ["de", [320, 393, 700, 768]], ["ja", [320, 393, 768]]] as const) {
        const own = await asAdmin(browser, name, locale);
        await visit(own, "/city/toronto", ".usermenu-btn");
        await own.locator(".usermenu-btn").click();
        for (const width of widths) {
          await own.setViewportSize({ width, height: 900 });
          await own.waitForTimeout(100);
          const pop = (await own.locator(".usermenu-pop").boundingBox())!;
          const btn = (await own.locator(".usermenu-btn").boundingBox())!;
          const at = `${locale} ${width}px "${name}"`;
          assert.ok(pop.x >= 0 && pop.x + pop.width <= width, `${at}: the panel runs from ${pop.x} to ${pop.x + pop.width}`);
          assert.ok(Math.abs(pop.y - (btn.y + btn.height) - 6) <= 1, `${at}: ${pop.y - btn.y - btn.height}px under the button`);
        }
        await own.context().close();
      }
    }
  });

  await t.test("LiveRefreshDialog: a drag from inside to the backdrop keeps it open", async () => {
    const own = await asAdmin(browser, "Jo");
    await visit(own, "/nhl/scores", ".page");
    await own.getByRole("button", { name: "Refresh main five" }).click();
    await dragThenPress(own, "h2");
    await own.context().close();
  });

  await t.test("ConfirmAction: a drag from inside to the backdrop keeps it open", async (confirm) => {
    confirm.after(() => page.context().clearCookies());
    await page.goto(`${BASE}/login`, { waitUntil: "load", timeout: 180_000 });
    const dev = page.getByRole("button", { name: /this Mac/ });
    if (!(await dev.count())) return confirm.skip("no dev sign-in on this site");
    await page.waitForTimeout(1500);
    await dev.click();
    await page.waitForSelector("header .usermenu-btn", { timeout: 120_000 });
    await page.goto(`${BASE}/admin/board?ticket=new`, { waitUntil: "load", timeout: 180_000 });
    if (!(await count(page, "form.ticketform"))) return confirm.skip("no board on this site (SUMILABU_BOARD_URL and _TOKEN, made up)");
    await visit(page, "/admin/board?ticket=new", 'form.ticketform button[type="submit"]');
    await page.locator('form.ticketform input[name="title"]').fill("A ticket that is never sent");
    await page.getByRole("button", { name: "Add ticket" }).click();
    await dragThenPress(page, "h2");
  });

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
