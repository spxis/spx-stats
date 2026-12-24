import assert from "node:assert/strict";
import { beforeEach, mock, test } from "node:test";

/** Run in web/: pnpm test:urlquery */

/** Safari's rule: more than this many changes in ten seconds throws. */
const LIMIT = 100;
const page = { pathname: "/teams", search: "", hash: "" };
let writes: { at: number; url: string; state: unknown }[] = [];
let refusing = false;

function go(address: string): void {
  const u = new URL(address, "https://example.test");
  Object.assign(page, { pathname: u.pathname, search: u.search, hash: u.hash });
}

Object.assign(globalThis, {
  location: page,
  history: {
    state: { own: 1 },
    replaceState(state: unknown, _: string, url: string) {
      const at = Date.now();
      if (refusing || writes.filter((w) => at - w.at < 10_000).length >= LIMIT) throw new Error("SecurityError");
      writes.push({ at, url, state });
      go(url);
    },
  },
});
mock.timers.enable({ apis: ["setTimeout", "Date"], now: 1_000_000 });
const { currentSearch, hrefWith, putSearch, replaceQuery } = await import("../src/lib/urlQuery.ts");

beforeEach(() => {
  refusing = false;
  mock.timers.tick(20_000);
  writes = [];
  go("/teams");
});

test("one change is written at once", () => {
  replaceQuery({ from: "1990" });
  assert.equal(page.search, "?from=1990");
});

test("a change on every frame for twenty seconds stays under Safari's limit and ends on the last one", () => {
  for (let i = 0; i < 1200; i++) { replaceQuery({ from: String(i) }); mock.timers.tick(16); }
  mock.timers.tick(200);
  assert.equal(page.search, "?from=1199");
  for (const w of writes) assert.ok(writes.filter((x) => x.at >= w.at && x.at < w.at + 10_000).length < LIMIT);
});

test("a change still waiting is what a reader and the next change see", () => {
  replaceQuery({ from: "1990" });
  replaceQuery({ to: "2000" });
  assert.equal(page.search, "?from=1990");
  assert.equal(currentSearch(), "?from=1990&to=2000");
  assert.equal(hrefWith({ sort: "name.asc" }), "/teams?from=1990&to=2000&sort=name.asc");
  replaceQuery({ from: null });
  mock.timers.tick(200);
  assert.equal(page.search, "?to=2000");
});

test("a refused change does not throw and is tried again", () => {
  refusing = true;
  replaceQuery({ from: "1990" });
  assert.equal(page.search, "");
  assert.equal(currentSearch(), "?from=1990");
  refusing = false;
  mock.timers.tick(2000);
  assert.equal(page.search, "?from=1990");
});

test("the hash stays, one that changes meanwhile too", () => {
  go("/teams?a=1#east");
  replaceQuery({ a: "2" });
  assert.equal(page.hash, "#east");
  replaceQuery({ a: "3" });
  page.hash = "#west";
  mock.timers.tick(200);
  assert.equal(page.search + page.hash, "?a=3#west");
});

test("a change waiting when the reader goes to another page is dropped", () => {
  replaceQuery({ from: "1990" });
  replaceQuery({ from: "1991" });
  go("/players?nat=CA");
  assert.equal(currentSearch(), "?nat=CA");
  mock.timers.tick(200);
  assert.equal(page.pathname + page.search, "/players?nat=CA");
  replaceQuery({ nat: null });
  mock.timers.tick(200);
  assert.equal(page.pathname + page.search, "/players");
});

test("the same query is not written again, and an empty one leaves the address plain", () => {
  go("/teams?a=1");
  replaceQuery({ a: "1" });
  assert.equal(writes.length, 0);
  mock.timers.tick(200);
  putSearch("?");
  assert.equal(page.search, "");
});

test("the entry's state is asked for when the change is written", () => {
  replaceQuery({ a: "1" });
  assert.equal(writes[0].state, null);
  mock.timers.tick(200);
  putSearch("?a=2", () => history.state);
  assert.deepEqual(writes[1].state, { own: 1 });
});
