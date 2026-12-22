import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { test } from "node:test";
import { CHAMPIONSHIP_CODE, codeOfSlug, trophyPath } from "../src/lib/awardTrophy.ts";
import { tagsFor } from "../src/lib/api/tags.ts";
import { cupSvg } from "../src/lib/cups.ts";
import { ALL_LEAGUES, isMoreHockey, LEAGUE_CODES, LEAGUES, LG, MORE_HOCKEY_LEVEL, PARENT, playoffCup, seasonSeg } from "../src/lib/leagues.ts";
import { moreHockeyGroups, unreleased } from "../src/lib/moreHockey.ts";
import { ALWAYS_STATIC, PAGE_ROOTS, RESERVED_ROOTS, resolvePageDestination } from "../src/lib/routing.ts";
import { finalName } from "../src/lib/series.ts";
import { readFilters } from "../src/lib/teamBoard.ts";

/** The minor and junior leagues added after the AHL and the ECHL (run in web/: pnpm test:morehockey). */
const NEW = ["ihl", "ihl2", "ohl", "whl", "qmjhl", "ushl", "sphl", "nahl", "fphl", "bchl", "ajhl", "sjhl", "mjhl", "ojhl", "cchl", "mhl"] as const;
const read = (path: string) => readFileSync(new URL(`../src/${path}`, import.meta.url), "utf8");
const row = (league: string, over: Partial<{ games: number; champion: string | null; teams: number }> = {}) => ({
  league, year: 2000, label: "2000-01", games: 0, teams: 0, champion: "Club" as string | null, champion_franchise: 1, ...over,
});

test("every new league is on the More hockey page, never in the menu, with two-year seasons, a colour, a cup and a championship trophy", () => {
  const css = read("app/globals.css");
  for (const lg of NEW) {
    assert.ok(isMoreHockey(lg) && !(lg in PARENT) && !LEAGUES.some((l) => l.code === lg), lg);
    assert.equal(seasonSeg(lg, 1999), "1999-00", lg);
    assert.equal(LG[lg], ALL_LEAGUES.find((l) => l.code === lg)!.short, lg);
    assert.ok(css.includes(`--${lg}: var(--nhl);`) && css.includes(`:root:has([data-sport="${lg}"]) { --mk-r: var(--${lg}); }`), lg);
    const code = CHAMPIONSHIP_CODE[lg];
    assert.equal(codeOfSlug(lg, trophyPath(code).split("/").pop()!), code, lg);
    assert.notEqual(cupSvg(lg), cupSvg("nhl"), `${lg} must not be titled the Stanley Cup`);
  }
  assert.deepEqual(NEW.filter((l) => MORE_HOCKEY_LEVEL[l] === "minor"), ["sphl", "fphl"]);
  assert.deepEqual(NEW.filter((l) => MORE_HOCKEY_LEVEL[l] === "defunct"), ["ihl", "ihl2"]);
  assert.ok(tagsFor("awards", "league=eq.ihl2").includes("api:awards:ihl2"));
});

test("no league code is another league's, a page's, a reserved root's or a language's", () => {
  assert.equal(new Set(LEAGUE_CODES).size, LEAGUE_CODES.length);
  assert.equal(new Set(ALL_LEAGUES.map((l) => l.short)).size, ALL_LEAGUES.length, "two leagues under one short name cannot be told apart");
  const notLeague = (r: string) => !(LEAGUE_CODES as readonly string[]).includes(r);   // both lists hold the league codes too
  const taken = new Set<string>([...RESERVED_ROOTS, ...ALWAYS_STATIC.filter(notLeague), ...PAGE_ROOTS.filter(notLeague), "en", "fr", "ja"]);
  for (const lg of LEAGUE_CODES) {
    assert.ok(!taken.has(lg) && !existsSync(new URL(`../public/${lg}`, import.meta.url)), lg);
    assert.equal(resolvePageDestination(`/${lg}`, {}, null, null), `/en/s/${lg}`, lg);
  }
});

test("a league with no season in the database is hidden: no row on More hockey, no chip in the teams list", () => {
  for (const lg of ["ahl", "echl", ...NEW]) {
    assert.ok(unreleased(lg, []), lg);
    assert.ok(unreleased(lg, [row("nhl"), row(lg, { champion: null })]), `${lg}: a season it did not play is no data`);
    assert.equal(readFilters(`?league=${lg}`, [], {}).league, "", lg);
  }
  assert.ok(!unreleased("nhl", []) && !unreleased("na", []), "only the More hockey leagues are held back");
  assert.deepEqual(moreHockeyGroups([row("nhl")]), []);
});

test("a league shows by itself once the database holds a season of it", () => {
  for (const lg of NEW) {
    assert.ok(!unreleased(lg, [row(lg)]) && !unreleased(lg, [row(lg, { champion: null, teams: 8 })]), lg);
  }
  const groups = moreHockeyGroups([row("ohl"), row("sphl"), row("ihl")]);
  assert.deepEqual(groups.map((g) => [g.level, g.leagues.map((l) => l.code)]), [["minor", ["sphl"]], ["junior", ["ohl"]], ["defunct", ["ihl"]]]);
  const team = { lg: "ohl", first: 2000, last: 2001 } as never;
  assert.equal(readFilters("?league=ohl", [team], {}).league, "ohl");
});

test("the pages, the menus, the lists and the sitemap ask whether the league is released", () => {
  for (const side of ["s", "q"]) {
    assert.match(read(`app/[locale]/${side}/[league]/layout.tsx`), /if \(summary && unreleased\(league, summary\.seasons\)\) notFound\(\);/, `${side}/[league] answers 404`);
  }
  assert.match(read("components/FamilyNav.tsx"), /!unreleased\(m, seasons\)/);
  assert.match(read("components/TeamsBoard.tsx"), /isMoreHockey\(l\.code\) && teams\.some\(/);
  assert.match(read("app/sitemap.ts"), /ALL_LEAGUES\.filter\(\(l\) => !unreleased\(l\.code, all\)\)/);
  assert.match(read("app/[locale]/q/players/page.tsx"), /unreleased\(picked, /);
  assert.match(read("app/globals.css"), /:root:not\(:has\(\[data-sport\]\)\) \.mh-only \{ display: none; \}/);
});

test("a final carries the name the trophy had that season", () => {
  const say = ((k: string, v?: { cup: string }) => (k === "final.cup" ? `${v!.cup} Final` : k)) as never;
  const names: [string, number, string][] = [
    ["ihl", 1945, "Turner Cup Final"], ["ihl2", 2009, "Turner Cup Final"], ["ohl", 2025, "J. Ross Robertson Cup Final"],
    ["whl", 2006, "President's Cup Final"], ["whl", 2007, "Ed Chynoweth Cup Final"], ["qmjhl", 2021, "President's Cup Final"], ["qmjhl", 2022, "Gilles-Courteau Trophy Final"],
    ["ushl", 1978, "USHL Senior Championship"], ["ushl", 1979, "Clark Cup Final"], ["sphl", 2025, "President's Cup Final"], ["nahl", 1975, "Robertson Cup Final"],
    ["fphl", 2020, "Ignite Cup Final"], ["fphl", 2021, "Commissioner's Cup Final"], ["bchl", 2024, "Fred Page Cup Final"], ["bchl", 2025, "Rogers BCHL Cup Final"],
    ["ajhl", 2025, "Inter Pipeline Cup Final"], ["sjhl", 1997, "Hanbidge Cup Final"], ["mjhl", 1918, "Winnipeg & District League Championship"], ["mjhl", 1919, "Turnbull Cup Final"],
    ["ojhl", 2000, "Frank L. Buckland Trophy Final"], ["cchl", 2000, "Bogart Cup Final"], ["mhl", 2025, "Metalfab MHL Cup Final"],
  ];
  for (const [lg, year, name] of names) assert.equal(finalName(lg, year, say), name, `${lg} ${year}`);
  for (const lg of NEW) assert.ok(playoffCup(lg, 2025), lg);
});
