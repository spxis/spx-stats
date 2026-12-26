import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { createServer, type IncomingMessage } from "node:http";
import { registerHooks } from "node:module";
import { after, beforeEach, test } from "node:test";
import { fileURLToPath } from "node:url";
import reactDom from "react-dom/server";
import ts from "typescript";
import { boardActor, boardFilters, boardHref, inTab, matches, tabTickets } from "../src/lib/board/tickets.ts";
import { SITE_RELEASES } from "../src/lib/siteReleases.ts";

/**
 * Run in web/: pnpm test:board. The pages and actions run as written; only Next, the session and the language lookup are stood in
 * for, and the board is a small service of this file's own on port 7705 with a made-up key. Nothing here reaches the real board.
 */
type World = { session: unknown; headers: Record<string, string> };
const world: World = { session: null, headers: {} };
(globalThis as { __board?: World }).__board = world;

const { renderToStaticMarkup } = reactDom;
const STUBS: Record<string, string> = {
  "server-only": "",
  "next/headers": "export const headers = async () => new Headers(globalThis.__board.headers);",
  "next/navigation": `export const notFound = () => { throw new Error("NOT_FOUND"); };
    export const redirect = (to) => { throw new Error("REDIRECT " + to); };
    export const useRouter = () => ({ refresh() {}, push() {} });`,
  "@/i18n/navigation": `export { default as Link } from "next/link"; export const useRouter = () => ({ refresh() {}, push() {} });`,
  "next/cache": "export const revalidatePath = () => {};",
  "next/link": `import { createElement } from "react"; export default ({ prefetch, ...p }) => createElement("a", p);`,
  "next/dynamic": "export default () => () => null;",
  "next-auth": "export const getServerSession = async () => globalThis.__board.session;",
  "@/lib/auth/config": "export const authEnabled = () => true; export const authOptions = {};",
  "@/components/i18n/LocaleProvider": `import { speaker } from "@/lib/i18n/speaker"; export const useSpeaker = () => speaker("en");`,
  "@/lib/i18n/actionSpeaker": `import { speaker } from "@/lib/i18n/speaker"; export const actionSpeaker = async () => speaker("en");`,
  "@/lib/i18n/currentLocale": `import { speaker } from "@/lib/i18n/speaker"; export const currentSpeaker = async () => speaker("en");`,
};
const src = new URL("../src/", import.meta.url);
const stubbed = (name: string) => ({ url: `stub:${name}`, shortCircuit: true });
registerHooks({
  resolve(specifier, context, next) {
    if (specifier in STUBS) return stubbed(specifier);
    if (specifier.endsWith("i18n/LocaleProvider")) return stubbed("@/components/i18n/LocaleProvider");
    if (specifier === "@/components/Link" || specifier === "./Link") return stubbed("next/link");
    if (specifier === "./config" && context.parentURL?.endsWith("/lib/auth/user.ts")) return stubbed("@/lib/auth/config");
    if (specifier.endsWith(".css")) return stubbed("css");
    const local = specifier.startsWith("@/") ? new URL(specifier.slice(2), src) : specifier.startsWith(".") && context.parentURL?.startsWith(src.href) ? new URL(specifier, context.parentURL) : null;
    if (local) {
      for (const end of ["", ".ts", ".tsx"]) {
        const url = new URL(local.href + end);
        if (/\.\w+$/.test(url.pathname) && existsSync(url)) return { url: url.href, shortCircuit: true };
      }
    }
    // a package imported by a stub has no file to resolve from
    return next(specifier, context.parentURL?.startsWith("stub:") ? { ...context, parentURL: import.meta.url } : context);
  },
  load(url, context, next) {
    if (url.startsWith("stub:")) return { format: "module", source: STUBS[url.slice(5)] ?? "", shortCircuit: true };
    if (!url.endsWith(".tsx")) return next(url, context);
    const source = ts.transpileModule(readFileSync(fileURLToPath(url), "utf8"), { compilerOptions: { jsx: ts.JsxEmit.ReactJSX, module: ts.ModuleKind.ESNext, target: ts.ScriptTarget.ES2022 } }).outputText;
    return { format: "module", source, shortCircuit: true };
  },
});

const { fileTicket, addNote, moveTicket } = await import("../src/app/(dyn)/admin/board/actions.ts");
const BoardPage = (await import("../src/app/(dyn)/admin/board/page.tsx")).default;
const ReleasesPage = (await import("../src/app/(dyn)/admin/releases/page.tsx")).default;

const KEY = "made-up-key";
const ticket = (n: number, fields: Record<string, unknown> = {}) => ({
  id: `cm${n}`, shortId: `SPX-${n}`, title: `Stand-in ticket number ${n}`, detail: null as string | null, kind: "fix", status: "open", priority: null as string | null,
  effort: null, askedBy: "machine1", claimedBy: null as string | null, claimedAt: null as string | null, releasedIn: null,
  createdAt: "2026-12-01T18:00:00.000Z", movedAt: "2026-12-01T18:00:00.000Z", ...fields,
});
const stand = { tickets: [ticket(1)], calls: [] as { method: string; path: string; actor?: string; body: Record<string, unknown> }[], silent: false, refuse: "" };

async function sent(request: IncomingMessage) {
  let text = "";
  for await (const chunk of request) text += chunk;
  return text ? JSON.parse(text) : {};
}
const server = createServer(async (request, response) => {
  const url = new URL(request.url ?? "/", "http://stand-in");
  const body = await sent(request);
  const method = request.method ?? "GET";
  stand.calls.push({ method, path: url.pathname, actor: request.headers["x-board-actor"] as string | undefined, body });
  if (stand.silent) return;
  const answer = (status: number, out: object) => void response.writeHead(status, { "content-type": "application/json" }).end(JSON.stringify(out));
  if (request.headers.authorization !== `Bearer ${KEY}`) return answer(401, {});
  const [, id, part] = url.pathname.match(/\/tickets(?:\/([^/]+)(?:\/(\w+))?)?$/) ?? [];
  if (method !== "GET" && stand.refuse) return answer(409, { error: stand.refuse, heldBy: "machine2", ticket: ticket(1, { status: "inProgress" }) });
  if (!id) return method === "GET" ? answer(200, { tickets: stand.tickets }) : answer(201, { ticket: ticket(90, body) });
  const found = stand.tickets.find((t) => t.id === id || t.shortId === id);
  if (!found) return answer(404, { error: "missing" });
  if (part === "notes") return method === "GET" ? answer(200, { notes: [{ id: "n1", body: "a note <b>bold</b>", by: "John Morris", createdAt: found.createdAt }] }) : answer(201, { note: {} });
  return answer(200, { ticket: found });
});
await new Promise<void>((resolve, reject) => server.once("error", reject).listen(7705, "127.0.0.1", resolve));
after(() => { server.closeAllConnections(); server.close(); });

const signedIn = (email: string, name = "John Morris") => ({ user: { email, name, emailVerified: true } });
beforeEach(() => {
  process.env.ADMIN_EMAILS = "admin@example.com";
  process.env.SUMILABU_BOARD_TOKEN = KEY;
  process.env.SUMILABU_BOARD_URL = "http://127.0.0.1:7705";
  delete process.env.SUMILABU_BOARD_PROJECT;
  world.session = signedIn("admin@example.com");
  world.headers = { origin: "http://localhost:7704", host: "localhost:7704" };
  Object.assign(stand, { tickets: [ticket(1)], calls: [], silent: false, refuse: "" });
  console.error = () => {};
});

const form = (fields: Record<string, string>) => {
  const data = new FormData();
  for (const [k, v] of Object.entries({ confirmed: "yes", ...fields })) data.set(k, v);
  return data;
};
const page = async (query: Record<string, string> = {}) => renderToStaticMarkup(await BoardPage({ searchParams: Promise.resolve(query) }));
const ACTIONS = [
  ["file", () => fileTicket(null, form({ kind: "fix", title: "A long enough title", detail: "" }))],
  ["note", () => addNote(null, form({ id: "SPX-1", body: "hello" }))],
  ["done", () => moveTicket(null, form({ id: "SPX-1", to: "done", version: "1.2.3" }))],
  ["drop", () => moveTicket(null, form({ id: "SPX-1", to: "dropped" }))],
  ["put back", () => moveTicket(null, form({ id: "SPX-1", to: "open" }))],
] as const;

test("without the permission both pages and every action are not found, and the board is never asked", async () => {
  for (const session of [null, signedIn("stranger@example.com"), { user: { email: "admin@example.com", emailVerified: false } }]) {
    world.session = session;
    await assert.rejects(page({ ticket: "SPX-1" }), /NOT_FOUND/);
    await assert.rejects(ReleasesPage({ searchParams: Promise.resolve({}) }), /NOT_FOUND/);
    for (const [name, run] of ACTIONS) await assert.rejects(run(), /NOT_FOUND/, name);
  }
  assert.equal(stand.calls.length, 0);
});

test("a request from another site, or one not confirmed, writes nothing", async () => {
  world.headers = { origin: "https://evil.example", host: "localhost:7704" };
  for (const [name, run] of ACTIONS) assert.match((await run())!.message, /did not come from this site/, name);
  world.headers = { origin: "http://localhost:7704", host: "localhost:7704" };
  assert.match((await moveTicket(null, form({ confirmed: "no", id: "SPX-1", to: "dropped" })))!.message, /not confirmed/);
  assert.equal(stand.calls.length, 0);
});

test("not connected is said as such, never as an empty board", async () => {
  delete process.env.SUMILABU_BOARD_TOKEN;
  const html = await page();
  assert.match(html, /not connected on this server/);
  assert.doesNotMatch(html, /Nothing here|could not be read/);
  for (const [name, run] of ACTIONS) assert.match((await run())!.message, /not connected/, name);
  assert.equal(stand.calls.length, 0);
});

test("a wrong key is a board that could not be read, without the service's address", async () => {
  process.env.SUMILABU_BOARD_TOKEN = "another-made-up-key";
  const html = await page({ ticket: "SPX-1" });
  assert.match(html, /could not be read just now \(status 401\)/);
  assert.doesNotMatch(html, /Nothing here|not connected|127\.0\.0\.1|made-up-key/);
  for (const [name, run] of ACTIONS) assert.match((await run())!.message, /could not be written just now \(status 401\)/, name);
});

test("a silent board is given up on after ten seconds", async () => {
  stand.silent = true;
  const start = Date.now();
  const html = await page();
  assert.match(html, /could not be read just now \(no answer\)/);
  assert.doesNotMatch(html, /Nothing here/);
  assert.ok(Date.now() - start >= 9_000 && Date.now() - start < 15_000, String(Date.now() - start));
});

test("a move the board refuses is said in its words", async () => {
  stand.refuse = "held";
  assert.match((await moveTicket(null, form({ id: "SPX-1", to: "dropped" })))!.message, /held by machine2/);
  stand.refuse = "illegal";
  assert.match((await moveTicket(null, form({ id: "SPX-1", to: "open" })))!.message, /does not allow that/);
});

test("bad words are refused before the board is asked", async () => {
  for (const run of [
    () => fileTicket(null, form({ kind: "fix", title: "short" })),
    () => fileTicket(null, form({ kind: "nonsense", title: "A long enough title" })),
    () => addNote(null, form({ id: "SPX-1", body: "  " })),
    () => addNote(null, form({ id: "../x", body: "hello" })),
    () => moveTicket(null, form({ id: "SPX-1", to: "done", version: "" })),
    () => moveTicket(null, form({ id: "SPX-1", to: "done", version: "x".repeat(41) })),
    () => moveTicket(null, form({ id: "SPX-1", to: "inProgress" })),
  ]) assert.equal((await run())!.ok, false);
  assert.equal(stand.calls.length, 0);
});

test("writes carry the signed-in name, never an email address and never one from the form", async () => {
  await assert.rejects(fileTicket(null, form({ kind: "fix", title: "A long enough title", detail: "a\r\nb", askedBy: "somebody", actor: "somebody" })), /REDIRECT \/admin\/board\?ticket=SPX-90#ticket/);
  assert.equal(stand.calls[0].actor, "John Morris");
  assert.deepEqual(stand.calls[0].body, { title: "A long enough title", detail: "a\nb", kind: "fix", askedBy: "John Morris" });
  world.session = signedIn("admin@example.com", "admin@example.com");
  assert.equal((await addNote(null, form({ id: "SPX-1", body: "hello" })))!.ok, true);
  assert.equal(stand.calls.at(-1)!.actor, "SPXN admin");
  assert.equal(boardActor(null), "SPXN admin");
});

test("done records what it shipped in; drop and put back move the status", async () => {
  for (const [, run] of ACTIONS.slice(2)) assert.equal((await run())!.ok, true);
  const [done, drop, back] = stand.calls;
  assert.match(done.path, /SPX-1\/ship$/);
  assert.equal(done.body.version, "1.2.3");
  assert.deepEqual([drop.method, drop.body.status, back.body.status], ["PATCH", "dropped", "open"]);
});

test("the open ticket is plain text with safe links", async () => {
  stand.tickets = [ticket(1, { detail: "<script>x</script>\nsee https://example.com/a." })];
  const html = await page({ ticket: "SPX-1" });
  assert.doesNotMatch(html, /<script>|<b>bold/);
  assert.match(html, /href="https:\/\/example\.com\/a" rel="noreferrer noopener"/);
  assert.match(html, /Notes \(1\)/);
});

test("fifty tickets to a page, with a count on every tab", async () => {
  stand.tickets = Array.from({ length: 60 }, (_, i) => ticket(i + 1, i < 55 ? {} : { status: "done" }));
  const first = await page();
  assert.equal(first.match(/class="bd-name"/g)?.length, 50);
  for (const [label, count] of [["Waiting", 55], ["In progress", 0], ["Done", 5], ["All", 60]]) assert.match(first, new RegExp(`>${label}<span>${count}</span>`));
  assert.equal((await page({ page: "2" })).match(/class="bd-name"/g)?.length, 5);
});

test("tabs, the lapsed hold, the order, the search and the address", () => {
  const now = new Date().toISOString();
  const held = ticket(2, { status: "inProgress", claimedBy: "machine2", claimedAt: now }) as never;
  const stale = ticket(3, { status: "inProgress", claimedBy: "machine2", claimedAt: "2026-01-01T00:00:00Z" }) as never;
  assert.deepEqual([inTab(held, "in-progress"), inTab(held, "waiting"), inTab(stale, "waiting"), inTab(stale, "in-progress")], [true, false, true, false]);
  const rows = [ticket(1), ticket(4, { priority: "high" }), ticket(5, { status: "dropped" })] as never[];
  assert.deepEqual(tabTickets(rows, "waiting").map((t) => t.shortId), ["SPX-4", "SPX-1"]);
  assert.equal(tabTickets(rows, "all").length, 3);
  for (const q of ["spx-2", "number 2", "machine1", "machine2", "cm2"]) assert.ok(matches(held, boardFilters({ q })), q);
  assert.ok(!matches(held, boardFilters({ kind: "feature" })) && matches(held, boardFilters({ priority: "none" })));
  assert.equal(boardHref(boardFilters({ tab: "done", q: "x", page: "3" }), "SPX-2"), "/admin/board?tab=done&q=x&page=3&ticket=SPX-2#ticket");
  assert.equal(boardHref(boardFilters({ tab: "nonsense", page: "-1" })), "/admin/board");
});

test("Releases lists the site's own records, fifty to a page", async () => {
  const html = renderToStaticMarkup(await ReleasesPage({ searchParams: Promise.resolve({}) }));
  assert.equal(html.match(/class="rel"/g)?.length, 50);
  assert.ok(html.includes(`id="v${SITE_RELEASES[0].version}"`));
  const second = renderToStaticMarkup(await ReleasesPage({ searchParams: Promise.resolve({ page: "2" }) }));
  assert.ok(second.includes(`id="v${SITE_RELEASES[50].version}"`));
});
