/**
 * How a request reaches a page that can be kept (next.config.ts builds its rewrites from this; no Next imports, so a node script can test it).
 *
 * The public pages are static, kept a day (live) or 30 days (historical) and refreshed on demand after each release (POST /api/revalidate), so a visit costs no server render. Two things used to force a render
 * per request, and both are now part of the route instead:
 *
 *   the language   app/[locale]/...   One copy of each page per language, at one address per language: /about is English and
 *                                     /fr/about, /de/about, /ja/about are the others (lib/locale.ts). Nothing but the address decides it.
 *   the query      app/[locale]/s/    Served when the address has none of the QUERY_KEYS below (the page reads no query).
 *                  app/[locale]/q/    Served when it has one of them: drawn per request, as every page was before.
 *
 * A page that reads `searchParams` lives in q/ and has a thin twin in s/ (see lib/noQuery.ts). A page that reads none lives in
 * s/ and has a thin twin in q/. Keep QUERY_KEYS complete: a key missing from it is ignored on a static page (scripts/routing.test.ts
 * checks the source for keys that are not listed).
 */
import { LEAGUE_CODES } from "./leagues.ts";
import { LOCALES, DEFAULT_LOCALE, RESERVED_ROOTS, splitLocale, type Locale } from "./locale.ts";

export { RESERVED_ROOTS };

/** Every query parameter some public page reads on the server (sort_* are the tables' own sort parameters). */
export const QUERY_KEYS = [
  "sort", "sort_alignment", "sort_awards", "sort_clubs", "sort_coach", "sort_coachawards", "sort_games", "sort_meet", "sort_members", "sort_men", "sort_names", "sort_past", "sort_players", "sort_post", "sort_roster", "sort_scorers", "sort_seasons", "sort_series", "sort_staff", "sort_teams", "sort_venues", "sort_women",
  "phase", "team", "teams", "month", "day", "week", "date", "all", "season", "view", "loc", "result", "conf", "div", "group", "full",
  "map", "mapteam", "stat", "pos", "nat", "list", "active",
  "sort_allstar", "sort_countries", "sort_firsts", "sort_leagues", "sort_rank", "sort_stack",
  "sort_cup", "sort_leaders_passing", "sort_leaders_rushing", "sort_leaders_receiving", "sort_leaders_offence", "sort_nhl", "sort_nha", "sort_pcha", "sort_wchl", "sort_wha", "sort_nfl", "sort_afl", "sort_aafc",
  "sort_mlb", "sort_na", "sort_aa", "sort_ua", "sort_pl", "sort_fl",
  "q", "league", "status", "page", "from", "to", "after", "offset", "letter", "letter_by", "vs",
] as const;

/** Query keys a player page reads in the browser (components/PlayerBoard.tsx: the seasons shown, the phase and the clubs; components/PlayerCompare.tsx: the player compared with), so on a player page they
    do not ask for a copy drawn per request: the one static page serves them all. Everywhere else they are read on the server as before. */
export const PLAYER_CLIENT_KEYS = ["from", "to", "phase", "teams", "season", "vs"] as const;

/** The keys of PLAYER_CLIENT_KEYS a city page also reads in the browser (components/CityBoard.tsx: the years its clubs, timeline and titles count); the city page's other keys still ask the server. */
export const CITY_CLIENT_KEYS = ["from", "to"] as const;

/** Pages that read no query at all, even on the server: always the static copy, whatever the address carries (the home page and
    the league pages keep their year range and the like in the browser; so does /teams, whose keys are TEAMS_CLIENT_KEYS in lib/teamBoard.ts). */
export const ALWAYS_STATIC = ["about", "cities", "teams", "logos", "privacy", "quality", "sources", "help-wikipedia", "releases", "terms", "venues", "countries", "trophies", "soccer", "worldcup", "mls", "more-hockey", "football", ...LEAGUE_CODES] as const;

/** The first path segments that start pages with more in their address: anything else is not a page (a typo, a scanner) and is answered, unkept, with the 404. */
export const PAGE_ROOTS = [...LEAGUE_CODES, "players", "teams", "city", "venue", "worldcup", "mls", "soccer", "country", "releases", "countries"] as const;

type Cond = { type: "query"; key: string };

const internal = new RegExp(`^/(?:${LOCALES.join("|")})/(?:s|q)(?:/|$)`);
/** True for an address inside the language tree, which the rewrites below must not wrap a second time. */
export const isInternalPath = (path: string) => internal.test(path);

const RESERVED_FIRST = new Set<string>(RESERVED_ROOTS);

/** Query keys from QUERY_KEYS that this request actually carries (presence, including an empty value). */
export function presentQueryKeys(query: URLSearchParams | Record<string, string | undefined>): string[] {
  const has = (key: string) => (query instanceof URLSearchParams ? query.has(key) : Object.prototype.hasOwnProperty.call(query, key) && query[key] !== undefined);
  return QUERY_KEYS.filter(has);
}

/**
 * Whether this address with these query keys is drawn from q/ (per request) rather than s/ (kept).
 * Player pages keep PLAYER_CLIENT_KEYS in the browser; city pages keep from/to. /teams never reaches
 * here: it is ALWAYS_STATIC. /players with from/to does: the list is filtered on the server.
 */
function drawsPerRequest(segs: string[], present: readonly string[]): boolean {
  if (!present.length) return false;
  const first = segs[0] ?? "";
  const onlyPlayerClient = present.every((k) => (PLAYER_CLIENT_KEYS as readonly string[]).includes(k));
  const onlyCityClient = present.every((k) => (CITY_CLIENT_KEYS as readonly string[]).includes(k));
  if ((LEAGUE_CODES as readonly string[]).includes(first) && segs[1] === "player" && onlyPlayerClient) return false;
  if (first === "city" && segs.length >= 2 && onlyCityClient) return false;
  return true;
}

/**
 * Where a public address is served from under app/[locale]/{s,q}. Null means leave the request
 * alone (an internal language path, or a first segment in RESERVED_ROOTS). Same destinations as
 * pageRewrites(); src/proxy.ts applies this on every request (including client RSC navigations),
 * because next.config afterFiles rewrites are skipped in Vercel's minimal mode and Next 16's
 * client router assumes a pathname's rewrite does not change with the query string.
 */
export function resolvePageDestination(path: string, query: URLSearchParams | Record<string, string | undefined> = {}): string | null {
  const address = (path.split("?")[0] || "/").replace(/\/+$/, "") || "/";
  if (isInternalPath(address)) return null;
  const { locale, path: pathname } = splitLocale(address);
  const segs = pathname === "/" ? [] : pathname.split("/").filter(Boolean);
  const first = segs[0] ?? "";
  if (first && (RESERVED_FIRST.has(first) || (LOCALES as readonly string[]).includes(first))) return null;
  const present = presentQueryKeys(query);
  const tail = segs.length > 1 ? `/${segs.slice(1).join("/")}` : "";
  if (segs.length === 0) return `/${locale}/s`;
  if (segs.length === 1 && (ALWAYS_STATIC as readonly string[]).includes(first)) return `/${locale}/s/${first}`;
  if (drawsPerRequest(segs, present)) return `/${locale}/q/${first}${tail}`;
  if ((PAGE_ROOTS as readonly string[]).includes(first)) return `/${locale}/s/${first}${tail}`;
  return `/${locale}/q/${first}${tail}`;
}

const escaped = (roots: readonly string[]) => roots.map((r) => r.replace(/\./g, "\\."));
/** The first path segment of an address that is not a language or one of RESERVED_ROOTS (a lookahead, so a rewrite's own result is never rewritten again). */
const NOT_A_LOCALE = `(?!(?:${[...LOCALES, ...escaped(RESERVED_ROOTS)].join("|")})(?:/|$))[^/]+`;
/** The same after a language prefix, where "s" and "q" are the language tree itself. */
const NOT_THE_TREE = `(?!(?:${["s", "q", ...escaped(RESERVED_ROOTS)].join("|")})(?:/|$))[^/]+`;

/** Vercel refuses a route whose has or missing list holds more than this many items. */
export const MAX_CONDITIONS = 16;

export interface Rewrite { source: string; destination: string; has?: Cond[] }

/** The rewrites, in order (first match wins). Page requests only: no rule matches /api, /_next, /surface or the signed-in pages (RESERVED_ROOTS), whether Next matches them before or after the rewrites. */
export function pageRewrites(): Rewrite[] {
  const out: Rewrite[] = [];
  const each = (add: (locale: Locale, prefix: string) => void) => LOCALES.forEach((l) => add(l, l === DEFAULT_LOCALE ? "" : `/${l}`));
  // 1. The home page and the pages that read no query (a bare address, nothing after it): always the static copy.
  each((l, p) => out.push({ source: p || "/", destination: `/${l}/s` }));
  each((l, p) => out.push({ source: `${p}/:first(${ALWAYS_STATIC.join("|")})`, destination: `/${l}/s/:first` }));
  // 2. A query key on the address: the copy drawn for this request. One rule per key.
  //    The keys a player page reads in the browser (PLAYER_CLIENT_KEYS) skip the player pages (/nhl/player/...) and keep the rest.
  const notPlayer = `/:first(${LEAGUE_CODES.join("|")})/:second((?!player(?:/|$))[^/]+)/:rest*`, others = `/:first(players|teams|city)/:rest*`, notCity = `/:first(players|teams)/:rest*`;
  each((l, p) => {
    for (const key of QUERY_KEYS) {
      const has: Cond[] = [{ type: "query", key }];
      if ((PLAYER_CLIENT_KEYS as readonly string[]).includes(key)) {
        out.push({ source: p + ((CITY_CLIENT_KEYS as readonly string[]).includes(key) ? notCity : others), destination: `/${l}/q/:first/:rest*`, has });
        out.push({ source: p + notPlayer, destination: `/${l}/q/:first/:second/:rest*`, has });
      } else out.push({ source: `${p}/:first(${PAGE_ROOTS.join("|")})/:rest*`, destination: `/${l}/q/:first/:rest*`, has });
    }
  });
  // 3. No rule above matched, so the address has none of the keys: the static copy.
  each((l, p) => out.push({ source: `${p}/:first(${PAGE_ROOTS.join("|")})/:rest*`, destination: `/${l}/s/:first/:rest*` }));
  // 4. Everything else is no page: the 404, drawn for this request and never kept, so addresses made up by a scanner leave nothing behind.
  each((l, p) => out.push({ source: `${p}/:first(${p ? NOT_THE_TREE : NOT_A_LOCALE})/:rest*`, destination: `/${l}/q/:first/:rest*` }));
  return out;
}

const OTHERS = LOCALES.filter((l) => l !== DEFAULT_LOCALE).join("|");
/** The pages behind sign-in have one address in every language. */
const SIGNED_IN = "admin|me|login|invite-only|tickets";

/**
 * Addresses that are not for readers. The language tree is internal, English has no prefix, and a signed-in page has no language in its
 * address. Every destination starts with a segment of this site, so none can leave it (Next first folds repeated slashes).
 */
export const addressRedirects = [
  // The home page is written out: a pattern whose rest is empty answers an empty Location.
  { source: `/${DEFAULT_LOCALE}/:mode(s|q)?`, destination: "/", permanent: false },
  { source: `/${DEFAULT_LOCALE}/:mode(s|q)/:rest*`, destination: "/:rest*", permanent: false },
  { source: `/${DEFAULT_LOCALE}/:rest*`, destination: "/:rest*", permanent: false },
  { source: `/:locale(${OTHERS})/:mode(s|q)/:rest*`, destination: "/:locale/:rest*", permanent: false },
  { source: `/:locale(${OTHERS})/:root(${SIGNED_IN})/:rest*`, destination: "/:root/:rest*", permanent: false },
];
