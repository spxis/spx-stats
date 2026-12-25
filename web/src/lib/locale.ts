/**
 * The languages the site speaks, and their addresses. English is the one every string is written in; the others are translations kept
 * beside it (web/messages/<code>/). A public page has one address per language, English without a prefix (/about, /fr/about, /de/about, /ja/about);
 * the signed-in pages have one address and follow the cookie the picker sets, then the browser.
 *
 * Adding a language takes its message files and one entry here.
 */
export const LANGUAGES = [
  { code: "en", label: "EN", tag: "en-CA", og: "en_CA" },
  { code: "fr", label: "FR", tag: "fr-CA", og: "fr_CA" },
  { code: "de", label: "DE", tag: "de-DE", og: "de_DE" },
  { code: "ja", label: "日本語", tag: "ja-JP", og: "ja_JP" },
] as const;

export type Locale = (typeof LANGUAGES)[number]["code"];
export const LOCALES: readonly Locale[] = LANGUAGES.map((l) => l.code);

export const DEFAULT_LOCALE: Locale = "en";
export const LOCALE_COOKIE_NAME = "spxn-locale";
export const LOCALE_COOKIE_MAX_AGE_SECONDS = 60 * 60 * 24 * 365;

export function isLocale(value: string | null | undefined): value is Locale {
  return typeof value === "string" && (LOCALES as readonly string[]).includes(value);
}

const byCode = (field: "label" | "tag" | "og") => Object.fromEntries(LANGUAGES.map((l) => [l.code, l[field]])) as Record<Locale, string>;
/** How each language names itself in the picker. */
export const LOCALE_DISPLAY = byCode("label");
/** The BCP 47 tag that Intl formats by, and the one Open Graph names. */
export const LOCALE_TAG = byCode("tag");
export const LOCALE_OG = byCode("og");

/** First path segments that belong to something other than the public pages: the API (app/api; its auth route is a catch-all, [...nextauth]), the build's own
    files, the playing-surface drawings (app/surface/[file]) and the signed-in pages (app/(dyn)). None of them takes a language prefix. Next matches a route with a
    dynamic segment AFTER the rewrites, so the last rewrite of lib/routing.ts must leave these alone, or it wraps them in the language tree and answers the 404
    page (sign-in broke that way). scripts/routing.test.ts reads app/ and fails when a first segment found there is missing from this list. */
export const RESERVED_ROOTS = ["api", "_next", "surface", "admin", "me", "login", "invite-only", "tickets", "sitemap.xml", "robots.txt", "venues.csv", "venues.geojson", "soccer-flags.svg", "soccer-flags-round.svg", "trophy-sprite.svg", "soccer-flag", "flag", "soccer-road", "bracket-svg", "field-plays", "jersey-banner", "title-banner", "brand", "mascot", "team-logos", "favicon.ico", "manifest.webmanifest"] as const;

/** True for the address of a public page on this site, without its language: the addresses that take a prefix. */
export function isPagePath(href: string): boolean {
  if (!href.startsWith("/") || href.startsWith("//") || href.startsWith("/\\")) return false;
  const first = href.slice(1).split(/[/?#]/)[0] as string;
  return !(RESERVED_ROOTS as readonly string[]).includes(first);
}

/** The language an address names, and the address without it. An address with no prefix is English. */
export function splitLocale(pathname: string): { locale: Locale; path: string } {
  const [, first = "", rest = ""] = /^\/([^/]*)(.*)$/.exec(pathname) ?? [];
  return isLocale(first) && first !== DEFAULT_LOCALE ? { locale: first, path: rest || "/" } : { locale: DEFAULT_LOCALE, path: pathname };
}

/** A public page's address in one language, for a plain link, a form's action or a fetch. Anything else is returned as it came. */
export function localePath(locale: string, href: string): string {
  if (!isLocale(locale) || locale === DEFAULT_LOCALE || !isPagePath(href)) return href;
  return `/${locale}${/^\/(?=$|[?#])/.test(href) ? href.slice(1) : href}`;
}

/** The first language of an Accept-Language header that the site speaks, best-weighted first; English otherwise. */
export function pickLocale(accept: string | null | undefined): Locale {
  if (!accept) return DEFAULT_LOCALE;
  const ranked = accept
    .split(",")
    .map((part, order) => {
      const [tag = "", ...params] = part.trim().split(";");
      const q = params.map((p) => p.trim()).find((p) => p.startsWith("q="));
      const weight = q ? Number(q.slice(2)) : 1;
      return { tag: tag.trim().toLowerCase(), weight: Number.isFinite(weight) ? weight : 0, order };
    })
    .filter((x) => x.tag && x.weight > 0)
    .sort((a, b) => b.weight - a.weight || a.order - b.order);
  for (const { tag } of ranked) {
    const primary = tag.split("-")[0];
    if (isLocale(primary)) return primary;
  }
  return DEFAULT_LOCALE;
}

/** A remembered choice first, then the browser's own, then English. */
export function effectiveLocale(stored: string | null | undefined, accept: string | null | undefined): Locale {
  return isLocale(stored) ? stored : pickLocale(accept);
}
